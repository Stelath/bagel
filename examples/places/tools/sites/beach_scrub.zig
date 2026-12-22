//! What grows on the dune, wind-shaped bushes and two dying trees, and what the last tide left on the sand.

const std = @import("std");
const noise = @import("noise");
const site = @import("../site.zig");
const beach = @import("beach.zig");
const Scene = @import("../world.zig").Scene;

pub fn place(s: *Scene) !void {
    var prng = std.Random.DefaultPrng.init(0x7363727562);
    const rng = prng.random();
    for (0..900) |_| {
        const z = 95 + 110 * rng.float(f32);
        const x = 22 + 75 * rng.float(f32);
        const u = rng.float(f32);
        const t = rng.float(f32) * std.math.tau;
        if (!site.inside(&beach.dune, .{ x, z })) continue;
        const in = site.distance(&beach.boulders, .{ x, z });
        // How far round to the right of the view: the mass stands at the dune's near-left end and is lower beyond.
        const round = x / z;
        if (round < 0.172) continue;
        const mass = 1 - 0.45 * noise.smoothstep(0.285, 0.325, round);
        if (in > 1.5 and in < 26 and u < 0.06 + 0.5 * mass) {
            const tall = 0.5 + 1.2 * mass * noise.smoothstep(1, 9, in);
            // Feathery ones to the sea, broad-leaved ones behind.
            try s.add(if (round < 0.235 and u < 0.4) "scrub_b" else "scrub_a", x, z, .{ .scale = tall * (0.8 + 0.4 * rng.float(f32)), .turn = 0.7 * t - 2.2, .lift = -0.3 });
        } else if (in > 1.2) try s.add("scrub_a", x, z, .{ .scale = 0.28 + 0.34 * rng.float(f32), .turn = t, .lift = -0.35, .lean = 0.8 });
    }
    // At the dune's near end they come down over the boulders to the sand.
    for (0..34) |k| {
        const t = (@as(f32, @floatFromInt(k)) + rng.float(f32)) / 34;
        const out = 2.6 * rng.float(f32) - 0.6;
        const x = 34.3 - 5.2 * t - 0.88 * out;
        const z = 160.6 + 9.8 * t - 0.47 * out;
        const end = @min(t, 1 - t) * 4;
        try s.add(if (k % 3 == 0) "scrub_a" else "scrub_b", x, z, .{ .scale = (0.55 + 0.35 * rng.float(f32)) * @min(1, 0.55 + end), .turn = std.math.tau * rng.float(f32), .lift = -0.25 });
    }
    try s.add("bare_tree_a", 42.0, 150, .{ .scale = 2.7, .turn = 0.3 });
    try s.add("bare_tree_b", 46.2, 141, .{ .scale = 2.3, .turn = 1.2 });

    // Along the last wave's reach, thinning up the beach, and in a faint line where the highest tide stopped.
    for (0..2600) |_| {
        const z = 3 + 130 * std.math.pow(f32, rng.float(f32), 1.7);
        const x = -14 + 50 * rng.float(f32);
        const u = rng.float(f32);
        const v = rng.float(f32);
        if (site.inside(&beach.dune, .{ x, z }) or s.height(x, z) < 0.1) continue;
        const up = site.distance(&beach.dry, .{ x, z });
        const line = @exp(-up / 3.5) + 0.22 * @exp(-up / 14) + 0.5 * noise.smoothstep(6, 3, site.distance(&beach.boulders, .{ x, z }));
        if (u > line) continue;
        const kind = if (v < 0.24) "wrack_stick_a" else if (v < 0.62) "wrack_stick_b" else "wrack_weed";
        const w = rng.float(f32);
        try s.add(kind, x, z, .{ .scale = 0.18 + 0.75 * w * w, .turn = rng.floatNorm(f32) * 0.5, .lean = 1 });
    }
    // Dead reeds lie along the same line, single ones further up, and bits of both all over.
    for (0..6000) |_| {
        const z = 3 + 90 * std.math.pow(f32, rng.float(f32), 1.6);
        const x = -14 + 44 * rng.float(f32);
        const u = rng.float(f32);
        const v = rng.float(f32);
        const t = rng.floatNorm(f32);
        const w = rng.float(f32);
        if (site.inside(&beach.dune, .{ x, z }) or s.height(x, z) < 0.1) continue;
        const up = site.distance(&beach.dry, .{ x, z });
        if (u < 0.45 * @exp(-up / 1.4) + 0.012) {
            try s.add(if (v < 0.6 or up > 4) "wrack_reed_a" else "wrack_reed_b", x, z, .{ .scale = 0.45 + 0.7 * w, .turn = 0.35 * t + @as(f32, if (v < 0.5) std.math.pi else 0), .lean = 1 });
        } else if (u < 0.6 * @exp(-up / 2.5) + 0.075) {
            try s.add(if (v < 0.4 + 0.5 * @exp(-up / 4.0)) "wrack_flecks_a" else "wrack_flecks_b", x, z, .{ .scale = 0.7 + 0.7 * w, .turn = 0.4 * t, .lean = 1 });
        }
    }
    const Piece = struct { []const u8, f32, f32, f32, f32 };
    for ([_]Piece{
        .{ "wrack_weed", 2.3, 10.0, 0.75, 0.1 },    .{ "wrack_weed", 2.0, 10.3, 0.5, 2.8 },     .{ "wrack_stick_a", -3.65, 9.6, 0.85, 0.35 }, .{ "wrack_weed", -4.7, 13.3, 1.0, 0.25 },
        .{ "wrack_stick_a", -4.5, 13.2, 1.3, 0.2 }, .{ "wrack_stick_a", -3.2, 12.6, 0.8, 0.0 }, .{ "wrack_stick_a", -2.0, 16.0, 1.0, 0.3 },   .{ "wrack_log", 4.1, 40.0, 0.44, 0.0 },
        .{ "wrack_log", 5.15, 40.2, 0.18, 0.3 },    .{ "wrack_log", 6.0, 40.4, 0.62, 0.05 },
    }) |p| try s.add(p[0], p[1], p[2], .{ .scale = p[3], .turn = p[4], .lean = 1 });
}
