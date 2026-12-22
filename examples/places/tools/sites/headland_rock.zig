//! The headland's stone: outcrops through the grass of its slope, split blocks heaped at the water's edge, and rocks awash
//! off it. Placed where the photo shows them, on whatever ground is there, and sunk into it.

const site = @import("../site.zig");
const Scene = @import("../world.zig").Scene;

const photo: site.Photo = .{ .eye = 1.7, .pitch = -0.5, .fov = 39 };

/// Where in the photo, scale, turn, and the lift of its middle over the ground, in its own metres.
const outcrops = [_]struct { []const u8, f32, f32, f32, f32, f32 }{
    .{ "rock_slab_a", 0.70, 0.470, 0.60, 0.35, -0.25 },
    .{ "rock_slab_a", 0.79, 0.455, 0.68, 0.40, -0.05 },
    .{ "rock_slab_b", 0.87, 0.430, 0.94, 0.45, -0.10 },
    .{ "rock_slab_a", 0.96, 0.415, 0.75, 0.45, 0.15 },
    .{ "rock_slab_b", 0.67, 0.435, 0.71, 0.25, -0.10 },
    .{ "rock_slab_b", 0.74, 0.405, 0.68, 0.30, -0.40 },
    .{ "rock_slab_b", 0.585, 0.440, 0.60, 0.25, -0.40 },
    .{ "rock_slab_b", 0.545, 0.448, 0.45, 0.30, -0.40 },
    .{ "rock_slab_b", 0.585, 0.395, 0.52, 0.20, -0.70 },
    .{ "rock_slab_b", 0.625, 0.500, 0.32, 0.20, -0.40 },
    .{ "rock_block_a", 0.655, 0.495, 0.90, 0.50, 0.14 },
    .{ "rock_slab_b", 0.440, 0.478, 0.38, 0.30, -0.70 },
    .{ "rock_block_a", 0.395, 0.505, 1.10, 0.50, 0.14 },
    .{ "rock_block_b", 0.365, 0.530, 0.90, 0.90, 0.14 },
    .{ "rock_block_a", 0.415, 0.520, 0.60, 0.20, 0.00 },
};
/// The heap: where, scale, turn, and metres its middle is lifted off the ground.
const heap = [_][5]f32{
    .{ 0.215, 0.622, 0.90, 2.6, 0.18 }, .{ 0.240, 0.620, 1.12, 5.3, 0.30 }, .{ 0.268, 0.625, 1.08, 1.0, 0.24 }, .{ 0.290, 0.630, 0.90, 4.0, 0.18 },
    .{ 0.225, 0.608, 0.77, 0.5, 0.54 }, .{ 0.250, 0.605, 1.04, 2.1, 0.72 }, .{ 0.278, 0.605, 1.04, 4.2, 0.72 }, .{ 0.302, 0.605, 0.84, 0.8, 0.42 },
    .{ 0.262, 0.590, 0.90, 3.0, 1.14 }, .{ 0.285, 0.585, 0.94, 5.7, 1.14 }, .{ 0.305, 0.580, 0.84, 1.4, 0.66 }, .{ 0.255, 0.578, 0.77, 3.8, 1.50 },
    .{ 0.292, 0.565, 0.56, 0.7, 1.20 }, .{ 0.325, 0.550, 0.63, 2.8, 0.30 }, .{ 0.335, 0.540, 0.42, 5.9, 0.30 }, .{ 0.262, 0.650, 0.90, 1.0, 0.06 },
    .{ 0.285, 0.655, 0.84, 3.7, 0.06 }, .{ 0.232, 0.640, 0.63, 5.7, 0.00 }, .{ 0.300, 0.645, 0.63, 1.7, 0.12 }, .{ 0.318, 0.603, 0.80, 1.9, 0.2 },
    .{ 0.330, 0.590, 0.75, 0.3, 0.3 },  .{ 0.345, 0.578, 0.60, 2.6, 0.2 },  .{ 0.312, 0.622, 0.70, 4.4, 0.1 },
};
/// Awash: where on the still sea, and scale.
const awash = [_][3]f32{ .{ 0.136, 0.641, 0.55 }, .{ 0.160, 0.648, 0.60 }, .{ 0.173, 0.649, 0.60 }, .{ 0.168, 0.666, 0.85 }, .{ 0.138, 0.666, 0.35 }, .{ 0.200, 0.619, 0.75 }, .{ 0.212, 0.667, 0.85 }, .{ 0.226, 0.673, 0.70 }, .{ 0.240, 0.660, 1.00 } };

pub fn place(s: *Scene) !void {
    for (outcrops) |o| {
        const at = photo.onto(s, o[1], o[2], false) orelse continue;
        try s.add(o[0], at[0], at[1], .{ .scale = o[3], .turn = o[4], .lean = 0.85, .lift = o[3] * o[5] });
    }
    for (heap, 0..) |h, i| {
        const at = photo.onto(s, h[0], h[1], false) orelse continue;
        try s.add(if (i % 3 == 1) "rock_block_b" else "rock_block_a", at[0], at[1], .{ .scale = h[2], .turn = h[3], .lift = h[4], .lean = 0.7 });
    }
    for (awash, 0..) |a, i| {
        const at = photo.onto(s, a[0], a[1], true) orelse continue;
        try s.add("rock_awash", at[0], at[1], .{ .scale = a[2], .turn = @floatFromInt(i * 2), .level = true, .lift = -0.1 * a[2] });
    }
}
