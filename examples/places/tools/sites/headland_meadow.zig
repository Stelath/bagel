//! What grows on the headland: fireweed in two bands before a slope of long grass, bushes at the rock's foot, a spruce.

const std = @import("std");
const noise = @import("noise");
const site = @import("../site.zig");
const Scene = @import("../world.zig").Scene;

/// The flowers' outer edge, right and ahead of the camera: from the shore round the back of the first band, out along
/// the second, up the slope and home behind the camera.
const flowers = [_][2]f32{ .{ -9.5, -3 }, .{ -8.5, 6 }, .{ -7, 12 }, .{ -3, 13.5 }, .{ 1.5, 14 }, .{ 5, 17 }, .{ 8, 21 }, .{ 7, 25 }, .{ 1, 27.5 }, .{ 2, 32 }, .{ 9, 31.5 }, .{ 15, 28 }, .{ 20, 20 }, .{ 16, 6 }, .{ 10, -3 } };

/// Metres inside the flowers' uneven edge, negative outside it.
pub fn within(x: f32, z: f32) f32 {
    const p = [2]f32{ x, z };
    return site.distance(&flowers, p) * @as(f32, if (site.inside(&flowers, p)) 1 else -1) + 1.6 * noise.fbm(x / 3, z / 3, 31, 3, 0.5);
}

/// Metres between two stands.
const apart = 0.76;

pub fn place(s: *Scene) !void {
    var prng = std.Random.DefaultPrng.init(0x66697265);
    const rng = prng.random();
    const turn = struct {
        fn any(r: std.Random) f32 {
            return r.float(f32) * std.math.tau;
        }
    }.any;
    for (0..48) |j| for (0..41) |i| {
        const x = -10 + apart * (@as(f32, @floatFromInt(i)) + rng.float(f32));
        const z = -3 + apart * (@as(f32, @floatFromInt(j)) + rng.float(f32));
        const pick = rng.float(f32);
        const size = 0.86 + 0.26 * rng.float(f32);
        const t = turn(rng);
        const away = std.math.hypot(x, z);
        if (away < 1.15) continue;
        const edge = within(x, z);
        // Stands thin out over the last metres and a few stragglers grow beyond.
        if (pick > 0.02 + 0.98 * noise.smoothstep(-0.8, 1.2, edge)) continue;
        if (s.height(x, z) < 0.9) continue;
        // Near the path, and in drifts within the field, the stems have not come into flower.
        const open = noise.smoothstep(4.6, 7.4, z - 0.32 * x + 1.5 * noise.fbm(x / 2.2, z / 2.2, 32, 3, 0.5)) * (1 - 0.7 * noise.smoothstep(0.15, 0.45, noise.fbm(x / 4.5, z / 3, 33, 2, 0.5)));
        const k = rng.float(f32);
        const kind = if (k < open) (if (k < 0.45 * open) "fireweed_stand_a" else if (k < 0.85 * open) "fireweed_stand_b" else "fireweed_stand_c") else if (rng.float(f32) < 0.5) "fireweed_green_a" else "fireweed_green_b";
        try s.add(kind, x, z, .{ .scale = size, .turn = t });
        // Single stems in flower or in seed stand out of the leaves.
        if (k >= open and rng.float(f32) < 0.26) {
            const single = ([_][]const u8{ "fireweed_young", "fireweed_late", "fireweed_young", "fireweed_seed", "fireweed_young" })[rng.uintLessThan(usize, 5)];
            try s.add(single, x + 0.3, z, .{ .scale = 0.9 * size, .turn = t });
        }
    };
    // The nearest ones, where the photo has them.
    const Stem = struct { []const u8, f32, f32, f32 };
    for ([_]Stem{ .{ "fireweed_seed", -0.17, 2.3, 1.12 }, .{ "fireweed_tall", 1.02, 1.95, 1.06 }, .{ "fireweed_late", -0.44, 2.1, 0.78 }, .{ "fireweed_late", 0.75, 2.9, 0.86 }, .{ "fireweed_tall", -2.2, 4.3, 0.84 } }) |m|
        try s.add(m[0], m[1], m[2], .{ .scale = m[3], .turn = turn(rng) });
    // Tufts and umbels over the open slope.
    for (0..420) |_| {
        const z = 13 + 30 * rng.float(f32);
        const x = -0.35 * z + 1.05 * z * rng.float(f32);
        const pick = rng.float(f32);
        const size = 0.6 + 0.6 * rng.float(f32);
        const t = turn(rng);
        if (site.inside(&flowers, .{ x, z }) or s.height(x, z) < 1.2) continue;
        const dry = noise.smoothstep(-0.2, 0.3, noise.fbm(x / 6, z / 6, 34, 3, 0.5));
        if (pick < 0.12) try s.add("umbel", x, z, .{ .scale = size, .turn = t }) else try s.add(if (pick < 0.2 + 0.6 * dry) "tuft_straw" else "tuft_green", x, z, .{ .scale = size, .turn = t });
    }
    const Bush = struct { f32, f32, f32 };
    for ([_]Bush{
        .{ 5.0, 34, 1.1 },  .{ 6.4, 35, 1.5 },  .{ 8.0, 35, 1.9 },  .{ 9.4, 34.5, 2.2 }, .{ 10.8, 35, 2.3 }, .{ 12.2, 34, 2.0 }, .{ 13.5, 33.5, 1.6 },
        .{ 15.6, 31, 2.0 }, .{ 17.0, 31, 2.4 }, .{ 18.4, 30, 2.3 }, .{ 6.0, 46, 1.1 },   .{ 9.0, 56, 1.0 },  .{ 17, 60, 1.0 },   .{ 24, 60, 1.2 },
    }) |b| for (0..3) |_| {
        try s.add("bush", b[0] + rng.float(f32) - 0.5, b[1] + rng.float(f32) - 0.5, .{ .scale = 0.42 * b[2] * (0.75 + 0.4 * rng.float(f32)), .turn = turn(rng), .lift = -0.1 });
    };
    try s.add("spruce", 32.4, 61, .{ .turn = 0.4, .lift = -1.0 });
}

test "the flowers stand in two bands with grass between them" {
    try std.testing.expect(site.inside(&flowers, .{ 0, 10 }) and site.inside(&flowers, .{ 5, 29 }));
    try std.testing.expect(!site.inside(&flowers, .{ 2, 22 }) and !site.inside(&flowers, .{ 5, 40 }));
}
