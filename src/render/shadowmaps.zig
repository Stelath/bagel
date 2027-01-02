const std = @import("std");
const gpu = @import("../gpu.zig");
const shared = @import("shared.zig");

pub const cascade_count = 4;
pub const resolution = 2048;

pub const Params = extern struct {
    proj: [cascade_count][4][4]f32 = @splat(@splat(@splat(0))),
    cascade: [cascade_count][4]f32 = @splat(@splat(0)),
    ground: [4]f32 = @splat(0),
    ground_depth: [4]f32 = @splat(0),
    screen: [2]f32 = .{ 1, 1 },
    count: u32 = 0,
    terrain: u32 = 0,
    show: shared.Show = .picture,
    frame: u32 = 0,
    near: u32 = 0,
    soft: f32 = 0,
    contact: u32 = 0,
    folds: u32 = 0,
    baked: f32 = 0,
    veiled: u32 = 0,
    winds: [cascade_count]shared.Wind = @splat(.{}),
    veil: [3][4]f32 = @splat(@splat(0)),
    glow: [4]f32 = @splat(0),
};

pub const bindings = [_]gpu.Binding{ .uniform, .texture, .sampler };

pub const Maps = struct {
    params: gpu.Buffer,
    depth: gpu.Texture,
    compare: gpu.Sampler,
    by_rays: bool = false,

    pub fn init(d: *gpu.Device) !Maps {
        const m: Maps = .{
            .params = try d.createBuffer(.{ .size = @sizeOf(Params), .usage = .{ .uniform = true, .copy_dst = true } }),
            .depth = try d.createTexture(.{ .width = resolution, .height = resolution, .dimension = .@"2d_array", .layers = cascade_count + 2, .format = .depth32_float, .usage = .{ .render_target = true, .sampled = true } }),
            .compare = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge, .compare = .greater_equal }),
        };
        d.writeBuffer(m.params, 0, std.mem.asBytes(&Params{}));
        return m;
    }

    pub fn resources(m: *const Maps) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = m.params }, .{ .texture = m.depth }, .{ .sampler = m.compare } };
    }
};

test "layouts match slangc's reflection" {
    try shared.expectLayouts("resolve", .{.{ Params, "shadow" }});
}
