//! The falls: a curved cliff hung with grass and moss, water dropping from its lip in strands, woods above and behind.

const std = @import("std");
const noise = @import("noise");
const site = @import("../site.zig");
const Scene = @import("../world.zig").Scene;
const Cover = @import("../world.zig").Cover;

pub const frame: site.Frame = .{ .x = 300, .z = 60, .yaw = 3.51 };

/// The cliff's lip, from the right to the far left end and round behind.
pub const lip = [_][2]f32{ .{ 60, 14 }, .{ 30, 22 }, .{ 13, 28 }, .{ 5, 33 }, .{ -3, 41 }, .{ -9, 51 }, .{ -14, 61 }, .{ -19, 72 }, .{ -16, 84 }, .{ 0, 110 } };
const above = lip ++ [_][2]f32{ .{ 90, 110 }, .{ 90, 14 } };
/// The plateau's height over the eye's ground, metres.
pub const rise = 11.8;
const floor = 6;

pub fn share(p: [2]f32) f32 {
    return site.box(p, .{ -45, -20 }, .{ 45, 100 }, 45);
}

pub fn height(p: [2]f32) f32 {
    const d = site.distance(&lip, p);
    const rough = 0.4 * noise.fbm(p[0] / 8, p[1] / 8, 31, 4, 0.5);
    // The step hides inside the cliff's own mesh, two metres behind its lip.
    if (site.inside(&above, p)) return floor + rough - 1.0 + (rise + 1.0) * noise.smoothstep(1.5, 3, d) + 0.05 * d;
    return floor + rough * noise.smoothstep(2, 10, p[1]) - 1.0 * (1 - noise.smoothstep(0, 22, d));
}

pub fn cover(p: [2]f32, _: f32, slope: f32) Cover {
    const rock = noise.smoothstep(0.8, 1.2, slope);
    const moss = (1 - rock) * noise.smoothstep(-0.1, 0.3, noise.fbm(p[0] / 6, p[1] / 6, 32, 3, 0.5));
    return .{ .rock = rock, .moss = moss, .litter = (1 - rock - moss) * 0.5, .meadow = (1 - rock - moss) * 0.5 };
}

pub fn place(s: *Scene) !void {
    _ = s;
}
