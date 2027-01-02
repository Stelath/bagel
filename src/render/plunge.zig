const std = @import("std");
const gpu = @import("../gpu.zig");
const Stage = @import("stage.zig").Stage;
const Sea = @import("sea.zig").Sea;
const breaker = @import("breaker.zig");
const flow = @import("flow.zig");
const lighting = @import("lighting.zig");
const R = gpu.Resource;

pub const Settings = struct {
    at: [2]f32 = .{ 0, 0 },
    direction: f32 = 0,
    height: f32 = 2.5,
    peel: f32 = 7,
    roll: ?f32 = null,
    foam: ?f32 = null,

    pub fn velocity(s: Settings) [2]f32 {
        const roll = s.roll orelse @sqrt(gravity * s.height / standing) * @as(f32, @floatCast(@sqrt(std.math.tanh(shape.depth))));
        const x = @cos(s.direction);
        const z = @sin(s.direction);
        return .{ roll * x + s.peel * z, roll * z - s.peel * x };
    }
};

const gravity = @import("math").gravity;
const shape: breaker.Shape = .{};
const edge = 1.52;
const rolls = 0.04757;
const under = 3.15;
const standing = 0.906;
const cells = [3]u32{ 512, 128, breaker.ages };
const flies = [2]u32{ 56, 96 };
const finer = 10;
const slices = cells[2] + (flies[1] - flies[0]) * (finer - 1);
const low = -0.06;
const top = 1.22;

pub const Uniform = extern struct {
    at: [4]f32 = @splat(0),
    way: [4]f32 = @splat(0),
    goes: [4]f32 = @splat(0),
};

pub const Plunge = struct {
    landed: f32,
    high: f32,
    rows: gpu.Buffer,
    gap: gpu.Texture,
    label: gpu.Texture,
    clamp: gpu.Sampler,
    fill: gpu.ComputePipeline,
    fill_group: gpu.BindGroup,
    filled: bool = false,
    views: [2]gpu.RenderPipeline,
    view: ?gpu.BindGroup = null,
    move: gpu.ComputePipeline,
    move_group: ?gpu.BindGroup = null,
    moves: ?gpu.Texture = null,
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
        const fill = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plungefill")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .storage, .image, .image } });
        var views: [2]gpu.RenderPipeline = undefined;
        inline for (&views, .{ "", "_weather" }) |*p, suffix| p.* = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/plungeview" ++ suffix)),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .none,
            .bindings = &([_]gpu.Binding{ .uniform, .uniform, .uniform, .texture, .texture, .sampler, .texture, .sampler, .texture } ++ lighting.bindings),
        });
        return .{
            .landed = table.landed,
            .high = table.high,
            .rows = rows,
            .gap = gap,
            .label = label,
            .clamp = try d.createSampler(.{ .address_mode = .clamp_to_edge }),
            .fill = fill,
            .fill_group = try d.createBindGroup(fill, &.{ .{ .buffer = rows }, .{ .texture = gap }, .{ .texture = label } }),
            .views = views,
            .move = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plungemoves")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .uniform, .uniform, .texture, .texture, .sampler, .texture, .image } }),
        };
    }

    pub fn deinit(self: *Plunge, d: *gpu.Device, _: std.mem.Allocator) void {
        d.destroyBuffer(self.rows);
        d.destroyTexture(self.gap);
        d.destroyTexture(self.label);
        self.forget(d);
    }

    pub fn forget(self: *Plunge, d: *gpu.Device) void {
        self.view = null;
        self.move_group = null;
        if (self.moves) |t| d.destroyTexture(t);
        self.moves = null;
    }

    pub fn place(self: *Plunge, s: Settings, level: f32, seconds: f64) Uniform {
        const metres = s.height / self.high;
        const go = s.velocity();
        const at = [2]f64{ s.at[0] + go[0] * seconds, s.at[1] + go[1] * seconds };
        const was = self.was orelse at;
        self.was = at;
        const goes: [2]f64 = if (std.math.hypot(at[0] - was[0], at[1] - was[1]) < 2) .{ at[0] - was[0], at[1] - was[1] } else .{ 0, 0 };
        return .{
            .at = .{ @floatCast(at[0]), level, @floatCast(at[1]), metres },
            .goes = .{ @floatCast(goes[0]), @floatCast(goes[1]), if (s.foam) |from| under + from / metres else 0, 0 },
            .way = .{ @cos(s.direction), @sin(s.direction), 1 / (breaker.apart * @sqrt(metres / gravity) * s.peel), self.landed },
        };
    }

    pub fn draw(self: *Plunge, s: *const Stage, sea: *const Sea, light: lighting.Lighting, colour: gpu.Texture, depth: gpu.Texture, scene_depth: gpu.Texture) !void {
        if (!self.filled) flow.run(s.frame, s.passes, "wave", self.fill, self.fill_group, cells[0] * cells[1] * slices / 256);
        self.filled = true;
        if (self.view == null) self.view = try s.device.createBindGroup(self.views[0], &([_]R{ .{ .buffer = s.uniform }, .{ .buffer = sea.medium }, .{ .buffer = sea.uniform }, .{ .texture = self.gap }, .{ .texture = self.label }, .{ .sampler = self.clamp }, .{ .texture = sea.speckle }, .{ .sampler = sea.bands_sampler }, .{ .texture = scene_depth } } ++ light.resources()));
        s.passes.label("wave");
        var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = colour, .load = .load }, .depth = .{ .texture = depth, .load = .load } });
        pass.setPipeline(self.views[@intFromBool(s.weather)]);
        pass.setBindGroup(self.view.?);
        pass.draw(3, 1);
        pass.end();
        const size = s.size;
        if (self.move_group == null) {
            self.moves = try s.device.createTexture(.{ .width = (size[0] + 1) / 2, .height = (size[1] + 1) / 2, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } });
            self.move_group = try s.device.createBindGroup(self.move, &.{ .{ .buffer = s.uniform }, .{ .buffer = sea.uniform }, .{ .texture = self.gap }, .{ .texture = self.label }, .{ .sampler = self.clamp }, .{ .texture = depth }, .{ .texture = self.moves.? } });
        }
        flow.run(s.frame, s.passes, "wave moves", self.move, self.move_group.?, ((size[0] + 1) / 2 * ((size[1] + 1) / 2) + 255) / 256);
    }
};

test "shaders repeat these constants" {
    try @import("shared.zig").expectMirrored("plunge.slang", .{ .{ "CELLS", cells }, .{ "LOW", low }, .{ "TOP", top }, .{ "MARKERS", breaker.count }, .{ "FLIES", flies }, .{ "FINER", finer }, .{ "TOUCH", breaker.Table.touch }, .{ "THROWN_MARK", edge }, .{ "ROLLS", rolls } });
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
    var below = table.points[@round(table.landed)][breaker.count - 1];
    for (table.points[@round(table.landed)]) |p| if (p[2] > 2 and @abs(p[0] - breaker.Table.touch) < @abs(below[0] - breaker.Table.touch)) {
        below = p;
    };
    try std.testing.expectApproxEqAbs(under, below[2], 0.1);
}
