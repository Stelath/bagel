//! White water over breaking waves: millions of parcels that the live water's crests throw forward (shaders/surfparcel.slang),
//! which fly, meet, fill the roll that tumbles before the front and come to foam. They are counted into bricks of small cells that exist only
//! where there are any (shaders/surfbricks.slang), and marched along each sightline (shaders/surfview.slang).
//! A sea asks for them with `parcels`; without, nothing here is made or run.
const std = @import("std");
const gpu = @import("../gpu.zig");
const Renderer = @import("renderer.zig").Renderer;
const sky = @import("sky.zig");
const Sea = @import("sea.zig").Sea;
const Live = @import("live.zig").Live;
const flow = @import("flow.zig");
const R = gpu.Resource;

/// Cells a side of a brick; how many bricks there are to a cell of the live water at most; how they lie in their texture; how
/// many lie upwards. All but `finer` mirrored in shaders/surf.slang.
const brick = 8;
const finer = 2;
const pool = [3]u32{ 128, 32, 32 };
const tall = 48;
/// Bricks a side of a block, which is told of behind the bricks.
const block = 8;
const held = pool[0] * pool[1] * pool[2] * brick * brick * brick;
/// Words of its `tally`, and where each indirect dispatch's three are, in bytes.
const slots = 16;
const at_clears = 16;
const parcel_bytes = 32;

/// Mirrors `Surf` in shaders/surf.slang.
const Uniform = extern struct { corner: [4]f32, clock: [4]f32, eye: [4]f32, drops: [4]f32 };

/// The passes: the tally begun, the roll mapped and the crests listed, the parcels' step; the bricks taken away, those wanted
/// marked and numbered, what there is to clear and fill told; water and push cleared, the parcels counted, the counts of larger
/// cells taken together, the texture filled.
const passes = 12;
/// What the list of times calls them.
const names = [passes][]const u8{ "roll tally", "roll crests", "roll parcels", "roll bricks cleared", "roll marks", "roll numbers", "roll counts", "roll water cleared", "roll push cleared", "roll parcels counted", "roll heaps", "roll bricks filled" };

/// Words that `places` bricks take with their blocks, in fours.
fn withBlocks(places: u32) u32 {
    return std.mem.alignForward(u32, places + places / (block * block * block), 4);
}

pub const Surf = struct {
    count: u32,
    uniform: gpu.Buffer,
    buffers: [8]gpu.Buffer,
    texture: gpu.Texture,
    /// The roll before the waves, for each cell of the live water.
    rolls: gpu.Texture,
    /// How what is seen there goes, metres a second along x and z: the live water's `flow`, and the roll over it.
    moves: gpu.Texture,
    pipelines: [passes]gpu.ComputePipeline,
    /// Those that read the live water, for each of the buffers it is in by turns.
    groups: [2][passes]gpu.BindGroup,
    views: [2]gpu.RenderPipeline,
    clamp: gpu.Sampler,
    /// For the depth it was made with.
    view: ?gpu.BindGroup = null,
    last: f64 = 0,

    pub fn init(d: *gpu.Device, sea: *const Sea, live: *const Live, count: u32) !Surf {
        const places = live.detail.side * live.detail.side * finer * finer * tall;
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        const sizes = [8]u64{ @as(u64, count) * parcel_bytes, withBlocks(places) * 4, held * 4, held / 8 * 16, slots * 4, live.detail.side * live.detail.side / 4 * 16, pool[0] * pool[1] * pool[2] * 4, pool[0] * pool[1] * pool[2] * 8 * 4 };
        var buffers: [8]gpu.Buffer = undefined;
        for (&buffers, sizes) |*b, size| b.* = try d.createBuffer(.{ .size = size, .usage = .{ .storage = true, .indirect = size == slots * 4 } });
        const parcels, const bricks, const water, const push, const tally, const crests, const lie, const heaps = buffers;
        const texture = try d.createTexture(.{ .width = pool[0] * (brick + 2), .height = pool[1] * (brick + 2), .layers = pool[2] * (brick + 2), .dimension = .@"3d", .format = .r32_float, .usage = .{ .sampled = true, .storage = true } });
        const map: gpu.TextureDesc = .{ .width = live.detail.side, .height = live.detail.side, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
        const rolls = try d.createTexture(map);
        const moves = try d.createTexture(map);
        const clamp = try d.createSampler(.{ .address_mode = .clamp_to_edge });
        const all = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .sampler, .texture, .sampler, .texture };
        const codes = [passes][]const u8{
            @embedFile("shaders/surfbricks_reset"),
            @embedFile("shaders/surfparcel_crests"),
            @embedFile("shaders/surfparcel"),
            @embedFile("shaders/cascadeweave_clear"),
            @embedFile("shaders/surfparcel_mark"),
            @embedFile("shaders/surfbricks_number"),
            @embedFile("shaders/surfbricks_args"),
            @embedFile("shaders/cascadeweave_clear"),
            @embedFile("shaders/cascadeweave_clear"),
            @embedFile("shaders/surfparcel_count"),
            @embedFile("shaders/surfbricks_heaps"),
            @embedFile("shaders/surfbricks"),
        };
        const own = [passes][]const gpu.Binding{ &.{.storage}, &.{ .uniform, .uniform, .storage, .texture, .texture, .texture, .texture, .sampler, .storage, .storage, .image, .image }, &all, &.{.storage}, all[0..4], &.{ .storage, .storage, .storage }, &.{.storage}, &.{.storage}, &.{.storage}, &all, &.{ .uniform, .storage, .storage }, &.{ .uniform, .storage, .storage, .storage, .storage, .image } };
        var self: Surf = .{ .count = count, .uniform = uniform, .buffers = buffers, .texture = texture, .rolls = rolls, .moves = moves, .pipelines = undefined, .groups = undefined, .views = undefined, .clamp = clamp };
        const u = R{ .buffer = uniform };
        const l = R{ .buffer = live.uniform };
        for (&self.pipelines, codes, own, 0..) |*p, code, layout, i| {
            p.* = try d.createComputePipeline(.{ .module = try d.createShaderModule(code), .entry = "cs_main", .workgroup_size = if (i == 0 or i == 6) 1 else 256, .bindings = layout });
            for (&self.groups, live.states) |*g, state| {
                const whole = [_]R{ u, l, .{ .buffer = parcels }, .{ .buffer = bricks }, .{ .buffer = water }, .{ .buffer = push }, .{ .buffer = tally }, .{ .buffer = crests }, .{ .buffer = state }, .{ .texture = live.shape }, .{ .texture = live.flow }, .{ .texture = rolls }, .{ .sampler = clamp }, .{ .texture = sea.speckle }, .{ .sampler = sea.bands_sampler }, .{ .texture = live.way } };
                const bound: []const R = switch (i) {
                    0, 6 => &.{.{ .buffer = tally }},
                    1 => &.{ u, l, .{ .buffer = state }, .{ .texture = live.shape }, .{ .texture = live.way }, .{ .texture = live.flow }, .{ .texture = sea.shore_map }, .{ .sampler = clamp }, .{ .buffer = crests }, .{ .buffer = tally }, .{ .texture = rolls }, .{ .texture = moves } },
                    2, 9 => &whole,
                    3 => &.{.{ .buffer = bricks }},
                    4 => whole[0..4],
                    5 => &.{ .{ .buffer = bricks }, .{ .buffer = tally }, .{ .buffer = lie } },
                    7 => &.{.{ .buffer = water }},
                    8 => &.{.{ .buffer = push }},
                    10 => &.{ u, .{ .buffer = push }, .{ .buffer = heaps } },
                    else => &.{ u, .{ .buffer = bricks }, .{ .buffer = lie }, .{ .buffer = water }, .{ .buffer = heaps }, .{ .texture = texture } },
                };
                g[i] = try d.createBindGroup(p.*, bound);
            }
        }
        inline for (&self.views, .{ "", "_weather" }) |*p, suffix| p.* = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/surfview" ++ suffix)),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .cull_mode = .none,
            .blend = .over,
            .bindings = &([_]gpu.Binding{ .uniform, .uniform, .uniform, .uniform, .storage, .texture, .sampler, .texture } ++ sky.bindings),
        });
        return self;
    }

    pub fn deinit(self: *Surf, d: *gpu.Device) void {
        for (self.buffers) |b| d.destroyBuffer(b);
        d.destroyBuffer(self.uniform);
        d.destroyTexture(self.texture);
        d.destroyTexture(self.rolls);
        d.destroyTexture(self.moves);
    }

    /// After the live water's own steps.
    pub fn advance(self: *Surf, r: *Renderer, frame: *gpu.Frame, sea: *const Sea, live: *const Live, eye: @Vector(3, f32), seconds: f64) void {
        // White water stands up to three times as high as the swell: over a high one, bricks twice as wide reach over it, and there
        // are enough of them. shortcut: past 1.5 m of swell its top is cut off; wider ones yet, once a game has such a sea.
        const fine: u32 = if (sea.settings.swell > 0.5) finer / 2 else finer;
        const cell = live.detail.cell() / @as(f32, @floatFromInt(fine * brick));
        const u: Uniform = .{
            .corner = .{ live.detail.cell() * @as(f32, @floatFromInt(live.corner[0])), sea.settings.level - cell * brick * tall / 4, live.detail.cell() * @as(f32, @floatFromInt(live.corner[1])), cell },
            // A higher sea has more white water to fill, and is seen from farther off.
            .clock = .{ @floatCast(@mod(seconds, 4096)), @floatCast(std.math.clamp(seconds - self.last, 0, 1.0 / 20.0)), 8e-9 * @max(1, sea.settings.swell / 0.23), @floatFromInt(self.count) },
            .eye = .{ eye[0], eye[1], eye[2], @floatFromInt(live.detail.side * fine) },
            .drops = .{ 0.0015, 1.5, 0, 0 },
        };
        self.last = seconds;
        r.device.writeBuffer(self.uniform, 0, std.mem.asBytes(&u));
        const cells = live.detail.side * live.detail.side;
        const counts = [passes]?u32{ 1, cells, self.count, withBlocks(cells * fine * fine * tall) / 4, self.count, cells * fine * fine * tall, 1, null, null, self.count, null, null };
        var indirect: u64 = at_clears;
        for (self.pipelines, self.groups[live.current], counts, names, 0..) |pipeline, group, count, name, i| {
            if (count) |n| {
                flow.run(frame, r, name, pipeline, group, if (i == 0 or i == 6) 1 else (n + 255) / 256);
                continue;
            }
            var pass = frame.beginComputePass();
            r.label(name);
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.dispatchIndirect(self.buffers[4], indirect);
            pass.end();
            indirect += 12;
        }
    }

    /// Over `scene`, which the sea is in.
    pub fn draw(self: *Surf, r: *Renderer, frame: *gpu.Frame, scene: gpu.Texture, depth: gpu.Texture, weather: bool) !void {
        const water = &r.water.?;
        if (self.view == null) self.view = try r.device.createBindGroup(self.views[0], &([_]R{ .{ .buffer = r.view_buffer }, .{ .buffer = self.uniform }, .{ .buffer = water.live.uniform }, .{ .buffer = water.sea.?.medium }, .{ .buffer = self.buffers[1] }, .{ .texture = self.texture }, .{ .sampler = self.clamp }, .{ .texture = depth } } ++ r.sky.resources()));
        r.label("roll drawn");
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = scene, .load = .load } });
        pass.setPipeline(self.views[@intFromBool(weather)]);
        pass.setBindGroup(self.view.?);
        pass.draw(3, 1);
        pass.end();
    }
};

test "shaders repeat these constants" {
    try @import("shared.zig").expectMirrored("surf.slang", .{ .{ "BRICK", brick }, .{ "POOL", pool }, .{ "TALL", tall }, .{ "BLOCK", block }, .{ "SLOTS", slots } });
}
