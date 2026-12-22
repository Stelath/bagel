//! The beach: a flat shore curving away ahead, the sea on the left, a dune behind a line of boulders on the right.

const std = @import("std");
const noise = @import("noise");
const site = @import("../site.zig");
const Scene = @import("../world.zig").Scene;
const Cover = @import("../world.zig").Cover;
const plants = @import("beach_scrub.zig");

pub const frame: site.Frame = .{ .x = 60, .z = 330, .yaw = -2.478 };

/// Where the sand stays dry, from the near end to the far.
pub const dry = [_][2]f32{ .{ -9, -140 }, .{ -12, -40 }, .{ -9, 0 }, .{ -7.0, 18.5 }, .{ -6.6, 20.6 }, .{ -6.1, 24.2 }, .{ -4.8, 26.2 }, .{ -3.4, 29.0 }, .{ -1.7, 33.0 }, .{ -0.1, 37.4 }, .{ 1.5, 43.3 }, .{ 2.8, 51.4 }, .{ 3.5, 58.5 }, .{ 3.2, 73.4 }, .{ 1.7, 88.8 }, .{ -1.3, 101.9 }, .{ -4.0, 117.1 }, .{ -5.6, 148.7 }, .{ -3.9, 172.0 }, .{ 9.9, 229.3 }, .{ 31.8, 305.7 }, .{ 120, 420 } };
/// The still water's edge.
const wet = [_][2]f32{ .{ -11, -140 }, .{ -15, -40 }, .{ -12, 0 }, .{ -9.5, 15 }, .{ -8.0, 21.2 }, .{ -6.8, 26.2 }, .{ -5.7, 29.7 }, .{ -4.0, 34.5 }, .{ -2.4, 40.0 }, .{ -0.6, 47.2 }, .{ 0.8, 59.4 }, .{ 1.1, 70.2 }, .{ -0.7, 86.0 }, .{ -5.6, 110.8 }, .{ -8.8, 130.9 }, .{ -7.0, 169.4 }, .{ 6, 235 }, .{ 28, 312 }, .{ 110, 430 } };
/// Metres the strip between them rises.
const edge = 0.29;
/// The foot of the boulders before the dune.
pub const boulders = [_][2]f32{ .{ 62, -120 }, .{ 56, 0 }, .{ 50, 70 }, .{ 44.6, 118.5 }, .{ 38.7, 152.4 }, .{ 25.2, 177.8 }, .{ 34, 215 }, .{ 70, 270 }, .{ 170, 350 } };

const behind = [_][2]f32{ .{ 300, 430 }, .{ 300, -140 } };
const far_out = [_][2]f32{ .{ -300, 430 }, .{ -300, -140 } };
const dry_land = dry ++ [_][2]f32{ .{ 300, 420 }, .{ 300, -140 } };
const land = wet ++ behind;
pub const dune = boulders ++ [_][2]f32{ .{ 300, 350 }, .{ 300, -120 } };

pub fn share(p: [2]f32) f32 {
    // The bay opens on the horizon past the far point.
    return @max(site.box(p, .{ -900, -60 }, .{ 70, 300 }, 60), site.box(p, .{ -900, 300 }, .{ 330, 900 }, 60));
}

/// Metres over the still sea.
pub fn height(p: [2]f32) f32 {
    const to_wet = site.distance(&wet, p);
    if (!site.inside(&land, p)) return @max(-6, -0.36 * (1 - @exp(-to_wet / 1.6)) - 0.012 * to_wet - 0.0004 * to_wet * to_wet); // a step at the edge, on which the waves break
    const to_dry = site.distance(&dry, p);
    // The film of the last wave lies on a strip that hardly rises.
    if (!site.inside(&dry_land, p)) return edge * to_wet / (to_wet + to_dry);
    const swell = 0.05 * noise.fbm(p[0] / 9, p[1] / 9, 11, 3, 0.5) * noise.smoothstep(2, 12, to_dry);
    var h = edge + 1.6 * (1 - @exp(-to_dry / 22)) + swell;
    if (site.inside(&dune, p)) {
        const in = site.distance(&boulders, p);
        h += 1.6 * noise.smoothstep(0, 5, in) + 1.9 * noise.smoothstep(5, 30, in) + 0.8 * noise.fbm(p[0] / 14, p[1] / 14, 12, 3, 0.5) * noise.smoothstep(3, 15, in);
    }
    return h;
}

pub fn cover(p: [2]f32, h: f32, _: f32) Cover {
    const in = if (site.inside(&dune, p)) site.distance(&boulders, p) else 0;
    const scrub = noise.smoothstep(4, 9, in) * noise.smoothstep(1.5, 2.5, h);
    // A dry crust where the wind has been at it longest: near the camera, and in drifts above the tide.
    const drift = noise.fbm(p[0] / 13, p[1] / 5, 14, 4, 0.5);
    const dry_sand = if (site.inside(&dry_land, p)) noise.smoothstep(0.5, 4, site.distance(&dry, p)) else 0;
    const crust = dry_sand * noise.smoothstep(0.1, 0.5, drift + 1.1 * (1 - noise.smoothstep(7, 13, p[1] + 3 * drift)));
    return .{ .sand = (1 - scrub) * (1 - crust), .crust = (1 - scrub) * crust, .straw = scrub * 0.15, .meadow = scrub * 0.45, .litter = scrub * 0.4 };
}

pub fn place(s: *Scene) !void {
    try plants.place(s);
    try @import("beach_rock.zig").place(s);
}
