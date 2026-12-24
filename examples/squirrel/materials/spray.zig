//! A spray of oak leaves on their twig, for the crowns of trees.

const std = @import("std");
const material = @import("material");
const leaf = @import("leaf.zig");
const smooth = material.smooth;
const mix = material.mix;

pub const size = .{ 0.6, 0.6 };

pub fn make(m: material.Maker) !material.Surface {
    var out = try m.surface();
    out.opacity = try m.field();
    @memset(out.height, 0);
    @memset(out.roughness, 0.45);
    @memset(out.color, .{ 0.09, 0.13, 0.022 });
    @memset(out.opacity.?, 0);
    var seed: std.Random.DefaultPrng = .init(8);
    const random = seed.random();
    for (0..21) |k| {
        // Up the twig from the middle of the bottom edge, to either side in turn, the last at its tip.
        const f = 0.10 + 0.72 * @as(f32, @floatFromInt(k)) / 20;
        const sway = 0.03 * @sin(5 * f);
        const reach = 0.24 * @sin(std.math.pi * (0.25 + 0.7 * f)) * random.float(f32);
        const way: f32 = if (k % 2 == 0) 1 else -1;
        const turn = way * (1.15 - 0.75 * f + 0.4 * (random.float(f32) - 0.5));
        const from = [2]f32{ 0.5 + sway + way * reach, f + 0.35 * reach };
        const long = 0.17 + 0.05 * random.float(f32);
        const old = random.float(f32);
        const tone = mix(.{ 0.066, 0.098, 0.014 }, .{ 0.29, 0.21, 0.026 }, smooth(0.35, 1, old));
        const light = 0.8 + 0.4 * random.float(f32);
        for (0..m.side * m.side) |i| {
            const right, const up = m.place(i);
            const px = right - from[0];
            const py = up - from[1];
            const along = (px * @sin(turn) + py * @cos(turn)) / long;
            const across = (px * @cos(turn) - py * @sin(turn)) / (0.5 * long);
            if (along < 0 or along > 1 or @abs(across) > 1) continue;
            const s = leaf.at(along, across);
            if (s.edge < 0) continue;
            out.opacity.?[i] = 1;
            out.color[i] = material.shade(mix(tone, material.shade(tone, 1.4), 0.7 * s.rib + 0.35 * s.veins), light);
            out.height[i] = 0.004 * (@as(f32, @floatFromInt(k % 5))) + 0.004 * across * across + 0.0006 * s.rib;
        }
    }
    // The twig itself.
    for (0..m.side * m.side) |i| {
        const right, const f = m.place(i);
        const px = right - 0.5 - 0.03 * @sin(5 * f);
        if (@abs(px) > 0.007 * (1.1 - f) or f > 0.85) continue;
        out.opacity.?[i] = 1;
        out.color[i] = .{ 0.075, 0.055, 0.035 };
    }
    return out;
}
