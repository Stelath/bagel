const std = @import("std");
const gpu = @import("../gpu.zig");
const shared = @import("shared.zig");
const sky = @import("sky.zig");
const shadowmaps = @import("shadowmaps.zig");
const planet = @import("planet.zig");

const round = @import("build_options").planet;

pub const bindings = sky.bindings ++ shadowmaps.bindings ++ Bounced.bindings ++ (if (round) planet.bindings else [0]gpu.Binding{});

pub const Lighting = struct {
    sky: *const sky.Sky,
    shadows: *const shadowmaps.Maps,
    bounced: *const Bounced,

    pub fn resources(l: Lighting) [bindings.len]gpu.Resource {
        return l.sky.resources() ++ l.shadows.resources() ++ l.bounced.resources() ++ (if (round) l.sky.planet.?.resources() else [0]gpu.Resource{});
    }
};

pub const Bounced = struct {
    uniform: gpu.Buffer,
    texture: gpu.Texture,

    pub const size: [2]u32 = if (@import("build_options").gpu == .vulkan) .{ 5120, 1440 } else .{ 1920, 640 };
    pub const bindings = [_]gpu.Binding{ .uniform, .texture };

    pub fn init(d: *gpu.Device) !Bounced {
        return sized(d, size[0], 2 * size[1]);
    }

    pub fn none(d: *gpu.Device) !Bounced {
        return sized(d, 1, 1);
    }

    fn sized(d: *gpu.Device, width: u32, height: u32) !Bounced {
        const b: Bounced = .{
            .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Gi), .usage = .{ .uniform = true, .copy_dst = true } }),
            .texture = try d.createTexture(.{ .width = width, .height = height, .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } }),
        };
        d.writeBuffer(b.uniform, 0, std.mem.asBytes(&std.mem.zeroes(shared.Gi)));
        return b;
    }

    pub fn resources(b: *const Bounced) [Bounced.bindings.len]gpu.Resource {
        return .{ .{ .buffer = b.uniform }, .{ .texture = b.texture } };
    }
};

pub const Weighed = struct { share: f32 = 0, rooms: bool = false, rays: bool = false };
