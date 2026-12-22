//! The headland: a field of flowers above the sea, a rock and grass hill rising on the right, its foot in the water.

const std = @import("std");
const noise = @import("noise");
const site = @import("../site.zig");
const surface = @import("../surface.zig");
const Scene = @import("../world.zig").Scene;
const Cover = @import("../world.zig").Cover;
const meadow = @import("headland_meadow.zig");

pub const frame: site.Frame = .{ .x = 40, .z = -330, .yaw = -0.12 };

/// Heights over the still sea; the eye is at 5.
const points = [_]surface.Point{
    .{ 0, 0, 3.3 },     .{ -6, 3, 3.0 },    .{ 6, 3, 3.6 },    .{ 0, 12, 1.9 },   .{ -9, 14, 1.2 },  .{ 10, 14, 3.0 },
    .{ 22, 16, 5.0 },   .{ -14, 22, -0.6 }, .{ -4, 26, 1.0 },  .{ 10, 28, 2.0 },  .{ 24, 32, 5.2 },  .{ -11, 44, 0.1 },
    .{ -4, 44, 1.6 },   .{ 8, 46, 3.6 },    .{ 20, 48, 7.6 },  .{ 34, 48, 12 },   .{ -13, 60, 0.0 }, .{ -8, 66, 2.0 },
    .{ -12, 95, 0.4 },  .{ -4.5, 85, 6.2 }, .{ 8, 75, 11.0 },  .{ 20, 68, 13.0 }, .{ 29, 62, 14.4 }, .{ 60, 55, 17 },
    .{ -26, 40, -2.5 }, .{ -28, 90, -4 },   .{ -20, 130, -4 }, .{ 10, 125, 0 },   .{ 60, 120, 8 },   .{ -28, 4, -2 },
    .{ -12, -20, 2 },   .{ 20, -25, 5.5 },  .{ 60, 0, 8 },     .{ 90, 60, 14 },   .{ 0, 6, 2.35 },
};
const ground: surface.Surface(points.len) = blk: {
    @setEvalBranchQuota(4_000_000);
    break :blk .init(points);
};

pub fn share(p: [2]f32) f32 {
    return site.box(p, .{ -30, -15 }, .{ 60, 110 }, 35);
}

pub fn height(p: [2]f32) f32 {
    const h = ground.at(p[0], p[1]);
    return h + 0.35 * noise.fbm(p[0] / 11, p[1] / 11, 21, 4, 0.5) * noise.smoothstep(12, 30, p[1]);
}

pub fn cover(p: [2]f32, h: f32, slope: f32) Cover {
    const bare = noise.smoothstep(0.42, 0.62, slope + 0.25 * noise.fbm(p[0] / 7, p[1] / 7, 22, 3, 0.5));
    const washed = 1 - noise.smoothstep(0.4, 1.4, h);
    const rock = @max(bare, washed);
    // Drier on the open slope than in the lee of the field.
    const dry = noise.smoothstep(-0.25, 0.3, noise.fbm(p[0] / 9, p[1] / 5, 23, 4, 0.55)) * noise.smoothstep(8, 20, p[1]);
    // No grass gets through the flowers' own leaves.
    const shade = noise.smoothstep(0.2, 1.4, meadow.within(p[0], p[1]));
    const grass = (1 - rock) * (1 - shade);
    return .{ .rock = rock, .litter = (1 - rock) * shade, .turf = grass * (1 - dry), .straw = grass * dry };
}

pub fn place(s: *Scene) !void {
    try meadow.place(s);
    try @import("headland_rock.zig").place(s);
}
