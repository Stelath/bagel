//! The falls: a curved cliff hung with grass and moss, water dropping from its lip in strands, woods above and behind.

const std = @import("std");
const noise = @import("noise");
const site = @import("../site.zig");
const Scene = @import("../world.zig").Scene;
const Cover = @import("../world.zig").Cover;
const wood = @import("falls_wood.zig");

pub const frame: site.Frame = .{ .x = 300, .z = 60, .yaw = 3.51 };

/// The cliff's lip, from the right to the far left end and round behind.
pub const lip = [_][2]f32{ .{ 60, 14 }, .{ 30, 22 }, .{ 13, 28 }, .{ 5, 33 }, .{ -3, 41 }, .{ -9, 51 }, .{ -14, 61 }, .{ -19, 72 }, .{ -16, 84 }, .{ 0, 110 } };
const above = lip ++ [_][2]f32{ .{ 90, 110 }, .{ 90, 14 } };
/// The plateau's height over the eye's ground, metres.
pub const rise = 13.2;
const floor = 6;
/// The mossy mound one of the falls lands behind: its middle, right and ahead, then its half axes and its height.
pub const mound = [5]f32{ 4.5, 19, 3.2, 7, 0.9 };

/// The top of the rock `d` metres behind the lip, over the still sea. From the lip to 4.6 m behind it this is the cliff's
/// mesh: the ground's own step stands back there, so what grows on the lip is placed `level` at this height.
pub fn crest(d: f32) f32 {
    return floor + rise + 0.05 * d;
}

/// Whether `p` is on the plateau.
pub fn over(p: [2]f32) bool {
    return site.inside(&above, p);
}

pub fn share(p: [2]f32) f32 {
    return site.box(p, .{ -60, -20 }, .{ 45, 165 }, 35);
}

pub fn height(p: [2]f32) f32 {
    const d = site.distance(&lip, p);
    const rough = 0.4 * noise.fbm(p[0] / 8, p[1] / 8, 31, 4, 0.5);
    // The step hides inside the cliff's own mesh, behind its hollow.
    if (over(p)) return floor - 1.0 + (crest(d) - floor + 1.0) * noise.smoothstep(3.6, 4.6, d) + rough * noise.smoothstep(4, 12, d);
    // The wooded slope behind the left end.
    const slope = 7 * noise.smoothstep(70, 150, p[1]);
    const swell = @max(0, 1 - std.math.pow(f32, std.math.hypot((p[0] - mound[0]) / mound[2], (p[1] - mound[1]) / mound[3]), 2.4));
    return floor + rough * noise.smoothstep(2, 10, p[1]) - 1.0 * (1 - noise.smoothstep(0, 22, d)) + slope + mound[4] * swell * (1 + 0.9 * noise.fbm(p[0] / 1.5, p[1] / 1.5, 33, 2, 0.5));
}

pub fn cover(p: [2]f32, _: f32, slope: f32) Cover {
    const rock = noise.smoothstep(0.8, 1.2, slope);
    const mossy = std.math.hypot((p[0] - mound[0]) / mound[2], (p[1] - mound[1]) / mound[3]) < 1.05;
    const moss = (1 - rock) * if (mossy) 1 else noise.smoothstep(-0.1, 0.3, noise.fbm(p[0] / 6, p[1] / 6, 32, 3, 0.5));
    // Grass over the open ground, moss showing through it; none in the cliff's own shade and spray, on top of it or in
    // the far wood, where nobody sees it.
    const open = noise.smoothstep(4, 10, site.distance(&lip, p)) * noise.smoothstep(60, 45, p[1]) * if (mossy or over(p)) @as(f32, 0) else 1;
    const grass = (1 - rock) * open * (0.62 + 0.3 * noise.smoothstep(-0.3, 0.2, noise.fbm(p[0] / 4, p[1] / 4, 34, 3, 0.5)));
    const sunny = noise.smoothstep(-0.2, 0.3, noise.fbm(p[0] / 9, p[1] / 9, 35, 3, 0.5));
    const rest = 1 - rock - grass;
    return .{ .rock = rock, .turf = grass * 0.16 * sunny, .straw = grass * 0.12 * sunny, .meadow = grass * (1 - 0.28 * sunny), .moss = rest * moss / @max(1 - rock, 0.001), .litter = rest * (1 - moss / @max(1 - rock, 0.001)) };
}

pub fn place(s: *Scene) !void {
    try @import("falls_rock.zig").place(s);
    try wood.place(s);
}
