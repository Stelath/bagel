//! A plunging wave that breaks along its crest, to be seen from inside its tube as well as from outside. The sea's height
//! field cannot turn over; this is a body of its own. As it breaks at an even speed along its crest it looks the same to whoever goes along, so
//! each place along the crest shows one age of a wave that turns over all at once (src/render/breaker.zig, the exact equations
//! of ideal water). Its ages lie one after the other in a texture that holds how far the surface is and which water is there
//! (shaders/plungefill.slang, once), and shaders/plungeview.slang marches the sightlines through it.
//! A sea asks for one with `plunge`; without, nothing here is made or run.
const std = @import("std");
const gpu = @import("../gpu.zig");
const Renderer = @import("renderer.zig").Renderer;
const breaker = @import("breaker.zig");
const flow = @import("flow.zig");
const sky = @import("sky.zig");
const R = gpu.Resource;

pub const Settings = struct {
    /// Where its lip comes down when the clock is at 0, along x and z.
    at: [2]f32 = .{ 0, 0 },
    /// The way it rolls, radians from +x towards +z. Seen along it, it breaks towards the left; `peel` below 0 for the right.
    direction: f32 = 0,
    /// Metres from its foot to its crest.
    height: f32 = 2.5,
    /// Metres a second that the breaking runs along the crest.
    peel: f32 = 7,
    /// Metres a second that it rolls on. Null for what gravity gives a wave of its size over deep water; over a reef it is slower.
    roll: ?f32 = null,
    /// Metres before where its lip comes down that the foam begins which the wave before it has left on the water. Null for clean water.
    foam: ?f32 = null,
    /// Its water, where air and sand that it stirs up make that cloudier than the open sea's. Null for the same.
    medium: ?@import("water.zig").Medium = null,

    /// How fast the whole wave goes, metres a second along x and z: what goes along with it and with the breaking sees it stand still.
    pub fn velocity(s: Settings) [2]f32 {
        const roll = s.roll orelse @sqrt(gravity * s.height / standing) * @as(f32, @floatCast(@sqrt(std.math.tanh(shape.depth))));
        const x = @cos(s.direction);
        const z = @sin(s.direction);
        return .{ roll * x + s.peel * z, roll * z - s.peel * x };
    }
};

const gravity = 9.81;
const shape: breaker.Shape = .{};
/// The mark of the water at its lip's edge. Mirrored likewise.
const edge = 1.52;
/// Units that the wave in the table rolls on from one age to the next. Mirrored likewise.
const rolls = 0.04757;
/// The mark of the water that its lip comes down on.
const under = 3.15;
/// How high the wave of that shape stands in the table, for those who ask before it is made, and how far its lip falls. Mirrored likewise.
const standing = 0.906;
const falls_by = 0.66;
/// Cells along, up and by age. Mirrored in shaders/plunge.slang, as are how far up they start and end.
const cells = [3]u32{ 512, 128, breaker.ages };
/// And of the textures that hold what the inside of its tube glows with, and how much water lies about it. Mirrored likewise.
const glows = [3]u32{ 256, 64, 128 };
/// The ages between which its lip flies, and the slices of the shape for each of those. Mirrored likewise.
/// shortcut: 128 MB for all of the shape, keep only the bricks near its surface before a game ships with it.
const flies = [2]u32{ 56, 96 };
const finer = 10;
const slices = cells[2] + (flies[1] - flies[0]) * (finer - 1);
const low = -0.06;
const top = 1.22;

/// Mirrors `Plunge` in shaders/plunge.slang.
pub const Uniform = extern struct {
    /// Where the lip comes down now: x, still level, z; and metres to a unit.
    at: [4]f32 = @splat(0),
    /// The way it rolls along x and z, the ages a metre along its crest towards where it has broken, and the age at `at`.
    way: [4]f32 = @splat(0),
    /// How far it has gone since last frame, along x and z; and the mark of the water where old foam begins on it, 0 for none.
    goes: [4]f32 = @splat(0),
};

pub const Plunge = struct {
    landed: f32,
    high: f32,
    rows: gpu.Buffer,
    /// Units to the surface, less than 0 in the water, and along it from there to the lip's edge.
    gap: gpu.Texture,
    /// Which water the nearest point of the surface is.
    label: gpu.Texture,
    clamp: gpu.Sampler,
    fill: gpu.ComputePipeline,
    fill_group: gpu.BindGroup,
    filled: bool = false,
    /// What the inside of the tube glows with, for what it mirrors of itself, and for each of `views` what works that out once a frame.
    glow: gpu.Texture,
    light: [2]gpu.ComputePipeline,
    light_group: ?gpu.BindGroup = null,
    /// Metres of water from each place there towards the sun and up, once a frame before that.
    wet: gpu.Texture,
    wets: gpu.ComputePipeline,
    wet_group: ?gpu.BindGroup = null,
    views: [2]gpu.RenderPipeline,
    /// For the scene it was made with.
    view: ?gpu.BindGroup = null,
    move: gpu.ComputePipeline,
    move_group: ?gpu.BindGroup = null,
    /// How far the water that a pixel shows has come since last frame, as src/render/taa.zig takes it from a great waterfall.
    moves: ?gpu.Texture = null,
    /// Where it was last frame.
    was: ?[2]f64 = null,

    pub fn init(d: *gpu.Device) !Plunge {
        const table = std.mem.bytesAsValue(breaker.Table, @embedFile("wave"));
        const rows = try d.createBuffer(.{ .size = @sizeOf(@TypeOf(table.points)), .usage = .{ .storage = true, .copy_dst = true } });
        d.writeBuffer(rows, 0, std.mem.asBytes(&table.points));
        var volume: gpu.TextureDesc = .{ .width = cells[0], .height = cells[1], .layers = cells[2], .dimension = .@"3d", .format = .r32_float, .usage = .{ .sampled = true, .storage = true } };
        const label = try d.createTexture(volume);
        volume.layers = slices;
        volume.format = .rg16_float;
        const gap = try d.createTexture(volume);
        const table_of: gpu.TextureDesc = .{ .width = glows[0], .height = glows[1], .layers = glows[2], .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
        const glow = try d.createTexture(table_of);
        const wet = try d.createTexture(table_of);
        const fill = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plungefill")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .storage, .image, .image } });
        const sees = [_]gpu.Binding{ .uniform, .uniform, .uniform, .texture, .texture, .sampler, .texture, .sampler, .texture, .uniform };
        var views: [2]gpu.RenderPipeline = undefined;
        var light: [2]gpu.ComputePipeline = undefined;
        inline for (&views, &light, .{ "", "_weather" }) |*p, *l, suffix| {
            l.* = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plungeview" ++ suffix ++ "_glow")), .entry = "cs_glow", .workgroup_size = 256, .bindings = &(sees ++ [_]gpu.Binding{ .image, .texture } ++ sky.bindings) });
            p.* = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/plungeview" ++ suffix)),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                .depth = .{ .compare = .greater, .write = true },
                .cull_mode = .none,
                .bindings = &(sees ++ [_]gpu.Binding{ .texture, .texture } ++ sky.bindings),
            });
        }
        return .{
            .landed = table.landed,
            .high = table.high,
            .rows = rows,
            .gap = gap,
            .label = label,
            .glow = glow,
            .light = light,
            .wet = wet,
            .wets = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plungeview_wet")), .entry = "cs_wet", .workgroup_size = 256, .bindings = &(sees ++ [_]gpu.Binding{ .texture, .image } ++ sky.bindings) }),
            .clamp = try d.createSampler(.{ .address_mode = .clamp_to_edge }),
            .fill = fill,
            .fill_group = try d.createBindGroup(fill, &.{ .{ .buffer = rows }, .{ .texture = gap }, .{ .texture = label } }),
            .views = views,
            .move = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plungemoves")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .uniform, .uniform, .texture, .texture, .sampler, .texture, .image } }),
        };
    }

    pub fn deinit(self: *Plunge, d: *gpu.Device) void {
        d.destroyBuffer(self.rows);
        d.destroyTexture(self.gap);
        d.destroyTexture(self.label);
        d.destroyTexture(self.glow);
        d.destroyTexture(self.wet);
        self.forget(d);
    }

    /// Before the scene is made anew.
    pub fn forget(self: *Plunge, d: *gpu.Device) void {
        self.view = null;
        self.light_group = null;
        self.wet_group = null;
        self.move_group = null;
        if (self.moves) |t| d.destroyTexture(t);
        self.moves = null;
    }

    /// Where the wave of `s` is after `seconds`, on a sea `level` metres high.
    pub fn place(self: *Plunge, s: Settings, level: f32, seconds: f64) Uniform {
        const metres = s.height / self.high;
        const go = s.velocity();
        const at = [2]f64{ s.at[0] + go[0] * seconds, s.at[1] + go[1] * seconds };
        const was = self.was orelse at;
        self.was = at;
        // Another wave, or another time, is none that has moved.
        const goes: [2]f64 = if (std.math.hypot(at[0] - was[0], at[1] - was[1]) < 2) .{ at[0] - was[0], at[1] - was[1] } else .{ 0, 0 };
        return .{
            .at = .{ @floatCast(at[0]), level, @floatCast(at[1]), metres },
            .goes = .{ @floatCast(goes[0]), @floatCast(goes[1]), if (s.foam) |from| under + from / metres else 0, 0 },
            .way = .{ @cos(s.direction), @sin(s.direction), 1 / (breaker.apart * @sqrt(metres / gravity) * s.peel), self.landed },
        };
    }

    /// Over `colour` and `depth`, which the sea is in, before what `scene_depth` has, the scene without any water.
    pub fn draw(self: *Plunge, r: *Renderer, frame: *gpu.Frame, colour: gpu.Texture, depth: gpu.Texture, scene_depth: gpu.Texture, weather: bool) !void {
        const sea = &r.water.?.sea.?;
        if (!self.filled) flow.run(frame, r, "wave", self.fill, self.fill_group, cells[0] * cells[1] * slices / 256);
        self.filled = true;
        if (self.view == null) {
            const sees = [_]R{ .{ .buffer = r.view_buffer }, .{ .buffer = sea.wave_medium }, .{ .buffer = sea.uniform }, .{ .texture = self.gap }, .{ .texture = self.label }, .{ .sampler = self.clamp }, .{ .texture = sea.speckle }, .{ .sampler = sea.bands_sampler }, .{ .texture = scene_depth }, .{ .buffer = sea.medium }, .{ .texture = self.glow }, .{ .texture = self.wet } } ++ r.sky.resources();
            self.view = try r.device.createBindGroup(self.views[0], &sees);
            self.light_group = try r.device.createBindGroup(self.light[0], &sees);
            self.wet_group = try r.device.createBindGroup(self.wets, &sees);
        }
        const groups = glows[0] * glows[1] * glows[2] / 256;
        flow.run(frame, r, "wave light", self.wets, self.wet_group.?, groups);
        flow.run(frame, r, "wave light", self.light[@intFromBool(weather)], self.light_group.?, groups);
        r.label("wave");
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = colour, .load = .load }, .depth = .{ .texture = depth, .load = .load } });
        pass.setPipeline(self.views[@intFromBool(weather)]);
        pass.setBindGroup(self.view.?);
        pass.draw(3, 1);
        pass.end();
        const size = r.targets.?.size;
        if (self.move_group == null) {
            self.moves = try r.device.createTexture(.{ .width = (size[0] + 1) / 2, .height = (size[1] + 1) / 2, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } });
            self.move_group = try r.device.createBindGroup(self.move, &.{ .{ .buffer = r.view_buffer }, .{ .buffer = sea.uniform }, .{ .texture = self.gap }, .{ .texture = self.label }, .{ .sampler = self.clamp }, .{ .texture = depth }, .{ .texture = self.moves.? } });
        }
        flow.run(frame, r, "wave moves", self.move, self.move_group.?, ((size[0] + 1) / 2 * ((size[1] + 1) / 2) + 255) / 256);
    }
};

test "shaders repeat these constants" {
    try @import("shared.zig").expectMirrored("plunge.slang", .{ .{ "CELLS", cells }, .{ "GLOWS", glows }, .{ "LOW", low }, .{ "TOP", top }, .{ "MARKERS", breaker.count }, .{ "FLIES", flies }, .{ "FINER", finer }, .{ "TOUCH", breaker.Table.touch }, .{ "THROWN_MARK", edge }, .{ "ROLLS", rolls }, .{ "STANDS_HIGH", standing }, .{ "FALLS_BY", falls_by }, .{ "APART", breaker.apart } });
}

test "the wave is as high, and its lip of the water, that is said before it is made" {
    const table = std.mem.bytesToValue(breaker.Table, @embedFile("wave"));
    try std.testing.expectApproxEqRel(standing, table.high, 0.02);
    try std.testing.expectApproxEqRel(rolls, breaker.apart * @sqrt(std.math.tanh(shape.depth)), 1e-3);
    var tip = table.points[@round(table.landed)][0];
    for (table.points[@round(table.landed)]) |p| if (@abs(p[0] - breaker.Table.touch) + @abs(p[1]) < @abs(tip[0] - breaker.Table.touch) + @abs(tip[1])) {
        tip = p;
    };
    try std.testing.expectApproxEqAbs(edge, tip[2], 0.1);
    var highest: f32 = 0;
    for (table.points[flies[0]..flies[1]]) |points| for (points[0 .. breaker.count - 1], points[1..]) |a, b| if (a[2] <= edge and b[2] > edge) {
        highest = @max(highest, a[1]);
    };
    try std.testing.expectApproxEqAbs(falls_by, highest, 0.03);
    // The level water nearest to there, clear of the lip.
    var below = table.points[@round(table.landed)][breaker.count - 1];
    for (table.points[@round(table.landed)]) |p| if (p[2] > 2 and @abs(p[0] - breaker.Table.touch) < @abs(below[0] - breaker.Table.touch)) {
        below = p;
    };
    try std.testing.expectApproxEqAbs(under, below[2], 0.1);
}
