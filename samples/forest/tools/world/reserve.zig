//! The kilometre study area includes a 500 m clearing around a bend in the main
//! channel. All distances below are metres in the centred coordinates of the game.
const std = @import("std");
const noise = @import("noise.zig");

pub const study = [2]f32{ -2950, -2500 };
pub fn mask(x: f32, z: f32) f32 {
    return 1 - noise.smoothstep(450, 500, @max(@abs(x - study[0]), @abs(z - study[1])));
}

// A short runout from a weathered face, stopping on gentle slopes
// and outside the strip that the channel carve owns.
fn deposit(h: []f32, original: []const f32, bank: []const f32, n: usize, start: usize, spacing: f32, load: f32) void {
    var i = start;
    var remaining = load;
    for (0..10) |_| {
        if (i < n or i >= h.len - n or i % n == 0 or i % n == n - 1) break;
        var next = i;
        for ([_]usize{ i - 1, i + 1, i - n, i + n }) |j| {
            if (original[j] < original[next]) next = j;
        }
        if (next == i or bank[next] < 16) break;
        const grade = (original[i] - original[next]) / spacing;
        const amount = @min(remaining * (1 - 0.90 * noise.smoothstep(0.15, 0.85, grade)), @max(0, 0.48 - (h[next] - original[next])));
        h[next] += amount;
        remaining -= amount;
        i = next;
        if (remaining < 0.001) break;
    }
}

// Short downhill samples stretch the incision along drainage rather than across it.
pub fn weather(h: []f32, bank: []const f32, n: usize, spacing: f32, original: []const f32) void {
    const half_extent = @as(f32, @floatFromInt(n)) * spacing * 0.5;
    const x0: usize = @intFromFloat((study[0] + half_extent - 500) / spacing);
    const z0: usize = @intFromFloat((study[1] + half_extent - 500) / spacing);
    const span: usize = @intFromFloat(1000 / spacing);
    for (z0..z0 + span) |iz| for (x0..x0 + span) |ix| {
        const i = iz * n + ix;
        if (bank[i] < 16) continue;
        const dx = (original[i + 3] - original[i - 3]) / (6 * spacing);
        const dz = (original[i + 3 * n] - original[i - 3 * n]) / (6 * spacing);
        const grade = @sqrt(dx * dx + dz * dz);
        if (grade < 0.40) continue;
        const x = @as(f32, @floatFromInt(ix)) * spacing - half_extent;
        const z = @as(f32, @floatFromInt(iz)) * spacing - half_extent;
        const amount = mask(x, z) * noise.smoothstep(16, 52, bank[i]) * noise.smoothstep(0.4, 1.02, grade);
        const strata = original[i] - (0.065 * x - 0.035 * z + 1.7 * @sin(x * 0.044 + z * 0.016));
        var cut: f32 = 0;
        for ([_]f32{ -8, -4, 0, 4, 8 }) |t| {
            const u = x + dx / grade * t;
            const v = z + dz / grade * t;
            const r = noise.gradient(u / 22, v / 22, 782) + 0.35 * noise.gradient(u / 9, v / 9, 214);
            cut += noise.smoothstep(0.19, 0.01, @abs(r));
        }
        const eroded = amount * 0.47 * cut;
        h[i] += amount * 0.86 * @sin(strata * std.math.tau / 6) - eroded;
        if (eroded > 0.01) deposit(h, original, bank, n, i, spacing, 0.35 * eroded);
    };
}

pub const centre = [2]f32{ -2830, -2510 };
pub const half = 250;

pub fn weight(x: f32, z: f32) f32 {
    return 1 - noise.smoothstep(half - 40, half, @max(@abs(x - centre[0]), @abs(z - centre[1])));
}

fn hill(x: f32, z: f32, rx: f32, rz: f32) f32 {
    const u = x / rx;
    const v = z / rz;
    const w = @max(0, 1 - u * u - v * v);
    return w * w;
}

/// Raise a shoulder to the east of the path and fold the opposite bank into
/// a wooded rim. The original channel and its floodplain stay at grade.
pub fn relief(x: f32, z: f32) f32 {
    const fade = weight(x, z);
    if (fade == 0) return 0;
    const shoulder = hill(x + 2705, z + 2610, 155, 140);
    const ridge = hill(x + 2900, z + 2310, 170, 95);
    const turf = hill(x + 2820, z + 2620, 126, 115);
    const rise = 21 * shoulder + 21 * ridge + 8 * turf;
    return fade * (rise + (shoulder + ridge + turf) * (1.75 * noise.fbm(x / 41, z / 41, 14, 3, 0.5) + 0.4 * noise.gradient(x / 8, z / 8, 42)));
}

/// Layer the far bank, a broken limestone ledge, and the high watershed.
/// The distance field is from the eroded world's actual drainage network.
pub fn highlands(x: f32, z: f32, bank: f32) f32 {
    const dx = x - centre[0];
    const dz = z - centre[1];
    if (dx > 900 or dz < -1110 or dz > 1580 or bank < 12) return 0;
    const rim = noise.smoothstep(0, 92, 4096 + x);
    const warp = 48 * noise.fbm(x / 170, z / 210, 165, 3, 0.45);
    const west = hill(dx + 566 + warp, dz - 78, 435, 490);
    const east = hill(dx - 62, dz - 542 + warp, 383, 354);
    const back = hill(dx + 910, dz - 712 + warp, 704, 732);
    const saddle = hill(dx - 485 + warp, dz + 430, 450, 500);
    // Leave a low pass looking across the stream to the layered watershed.
    const pass = hill(dx + 320, dz - 348, 448, 425);
    const shoulder = hill(dx + 1030 + warp, dz - 195, 335, 350);
    const skyline = 44 * hill(dx - 160 + warp, dz + 716, 455, 380) + 25 * hill(dx + 144, dz + 632 + warp, 340, 275);
    const ridge = (119 * west + 59 * east) * (1 - 0.89 * pass) + 249 * back + 88 * saddle + 126 * shoulder;
    // A longer watershed behind the notch. The near bank stays low under the skyline.
    const divide = 178 * hill(dx + 335 + warp, dz - 1150, 602, 413) +
        133 * hill(dx - 312, dz - 912 + warp, 542, 481);
    const cleft = @abs(noise.fbm(dx / 96, dz / 130, 177, 4, 0.42));
    const band = noise.smoothstep(71, 104, ridge + 14 * cleft);
    const rock = noise.fbm(x / 32, z / 41, 139, 4, 0.55);
    const rise = ridge * (1 + 0.085 * cleft) + band * (11 + 5 * rock) + divide * (0.82 + 0.16 * cleft);
    // Widen the valley floor, with wooded benches and a broken steeper lip.
    const terrace = noise.smoothstep(47, 75, bank + 9 * rock + 22 * cleft);
    const shelf = noise.smoothstep(-0.35, 0.25, noise.fbm(dx / 140, dz / 100, 247, 3, 0.5));
    const bluff = hill(dx + 458 + warp * 0.38, dz - 163, 202, 169);
    const slope = @max(0, bank - 12) * (0.31 + 0.19 * noise.smoothstep(112, 540, bank)) +
        terrace * (3 + 9 * shelf + 4 * rock + 58 * bluff);
    const edge = noise.smoothstep(1570, 1320, dz) * noise.smoothstep(890, 750, dx);
    return rim * edge * @min(rise + skyline, slope) * noise.smoothstep(12, 42, bank);
}

/// A broken rim of closed woodland alternating with pasture on the
/// lower slopes. Leave the original biome beyond the watershed.
pub fn rimWeight(x: f32, z: f32) f32 {
    const dx = x - centre[0];
    const dz = z - centre[1];
    return 1 - noise.smoothstep(730, 1220, @sqrt(dx * dx + dz * dz));
}

/// An old terrace below the ridge supports the woodland. Keep its
/// fine undulations and rejoin the drainage network before the bank.
pub fn shape(terrain: f32, x: f32, z: f32, bank: f32) f32 {
    // The pasture rolls down to the stream before the second wooded slope.
    const turf_weight = hill(x + 2790, z + 2775, 212, 166) * noise.smoothstep(18, 66, bank);
    const roll = 5.6 * hill(x + 2834, z + 2745, 92, 93) + 4.7 * hill(x + 2640, z + 2775, 135, 85) +
        8 * hill(x + 2744, z + 2650, 89, 87) - 4 * hill(x + 2830, z + 2612, 55, 109);
    const rise = terrain + relief(x, z) + highlands(x, z, bank) + turf_weight * roll;
    const dx = x + 2973;
    const dz = z + 2624;
    const terrace = (1 - noise.smoothstep(16, 54, @sqrt(dx * dx + dz * dz))) * noise.smoothstep(12, 28, bank);
    if (terrace == 0) return rise;
    const bench = 136 - 0.026 * dx + 0.017 * dz + 0.37 * noise.fbm(x / 6, z / 6, 252, 3, 0.52);
    return std.math.lerp(rise, bench, terrace);
}

pub const Landmark = struct { x: f32, z: f32, scale: f32 };
pub const oaks = [_]Landmark{
    .{ .x = -2758, .z = -2625, .scale = 1.02 },
    .{ .x = -2838, .z = -2578, .scale = 1.14 },
    .{ .x = -2805, .z = -2538, .scale = 0.82 },
    .{ .x = -2894, .z = -2521, .scale = 0.96 },
    .{ .x = -2840, .z = -2475, .scale = 0.78 },
    .{ .x = -2920, .z = -2462, .scale = 0.86 },
    .{ .x = -2718, .z = -2541, .scale = 1.13 },
    .{ .x = -2776, .z = -2570, .scale = 0.74 },
    .{ .x = -2766, .z = -2560, .scale = 0.43 },
    .{ .x = -2860, .z = -2550, .scale = 0.62 },
    .{ .x = -2847, .z = -2567, .scale = 0.46 },
    .{ .x = -2742, .z = -2624, .scale = 0.52 },
};

pub fn reserved(x: f32, z: f32, tree: bool) bool {
    if (weight(x, z) == 0) return false;
    const r: f32 = if (tree) 10 else 1.8;
    for (oaks) |oak| {
        const dx = x - oak.x;
        const dz = z - oak.z;
        if (dx * dx + dz * dz < r * r) return true;
    }
    // A break in the woodland looks out over the meadow.
    const a = x + 2973;
    const b = z + 2624;
    return a * a + b * b < (if (tree) @as(f32, 9) else 3);
}

/// A clearing extending out of the southern edge, with smaller breaks
/// on its sunward slopes. All three layers follow the same field edge.
pub fn pasture(x: f32, z: f32) f32 {
    if (z > -2630 or z < -3490 or x < -3270 or x > -2280) return 0;
    const field = hill(x + 2770, z + 2770, 221, 161);
    const clear = hill(x + 2520, z + 3310, 168, 132) + hill(x + 2900, z + 3100, 146, 64);
    const verge = noise.fbm(x / 48, z / 36, 329, 3, 0.56);
    return noise.smoothstep(-2630, -2680, z) * noise.smoothstep(0.08, 0.24, field + clear + 0.13 * verge);
}

pub const Cover = struct { wood: f32, shrub: f32, rock: f32, grass: f32, flowers: f32 };
pub fn cover(x: f32, z: f32, water: f32) Cover {
    const ragged = 17 * noise.fbm(x / 46, z / 46, 72, 3, 0.5) + 4 * noise.gradient(x / 9, z / 9, 82);
    const west = -x - 2903 + 0.24 * (z + 2600) + 15 * @sin(z / 38);
    const north = -z - 2694 + 18 * @sin(x / 48);
    const east = x + 2652 + 12 * @sin(z / 27);
    const far = z + 2390 - 0.15 * (x + 2870);
    const edge = @max(west, north, east, far) + ragged;
    const patch = noise.fbm(x / 12, z / 12, 19, 3, 0.55);
    const copse = hill(x + 2884, z + 2560, 38, 55) + hill(x + 2732, z + 2520, 58, 45) +
        hill(x + 2801, z + 2460, 45, 27);
    const wood = @max(noise.smoothstep(-14, 15, edge), noise.smoothstep(0.18, 0.72, copse + patch * 0.21));
    const open = 1 - wood;
    const bank = noise.smoothstep(14, 3, water) * noise.smoothstep(0.5, 2, water);
    const border = @max(noise.smoothstep(26, 0, @abs(edge)), 4 * wood * open);
    const drift = noise.fbm(x / 34, z / 17, 23, 3, 0.55) + 0.4 * patch;
    const grass = open * noise.smoothstep(0.05, 1.6, water);
    const brush = noise.smoothstep(-0.4, 0.32, patch);
    const thicket = noise.smoothstep(0.21, 0.51, patch + 0.33 * drift);
    return .{
        .wood = wood,
        .shrub = noise.smoothstep(2.8, 5.5, water) * (0.54 * border + 0.32 * bank * brush + wood * (0.045 + 0.43 * thicket) + open * 0.16 * thicket),
        .rock = 0.28 * bank * noise.smoothstep(4.4, 1.5, water) + 0.04 * wood * brush,
        .grass = grass,
        .flowers = grass * (0.012 + 0.988 * noise.smoothstep(0.045, 0.31, drift)),
    };
}

test "the reserve fades into the surrounding forest and preserves the channel" {
    try std.testing.expectEqual(1, mask(-2950, -2500));
    try std.testing.expectEqual(0, mask(-3450, -2500));
    try std.testing.expectEqual(0, weight(centre[0] + half, centre[1]));
    try std.testing.expectEqual(0, relief(-2890, -2431));
    try std.testing.expectEqual(0, cover(-2890, -2431, -1).grass);
    const bank = cover(-2864, -2432, 2);
    try std.testing.expect(bank.grass > 0.9 and bank.shrub == 0);
    try std.testing.expect(cover(-2973, -2624, 100).wood > 0.9);
    try std.testing.expect(cover(-2782, -2662, 100).grass > 0.9);
    for (oaks) |oak| try std.testing.expect(reserved(oak.x, oak.z, true));
}

test "ridges preserve the channel, feather the map border and frame the meadow" {
    try std.testing.expectEqual(132, shape(132, -2973, -2624, 0));
    try std.testing.expectEqual(0, highlands(-3370, -2400, 9));
    try std.testing.expectEqual(0, highlands(-4096, -1820, 1000));
    try std.testing.expect(highlands(-3370, -2400, 1000) > 105);
    const pass = highlands(centre[0] - 320, centre[1] + 348, 1000);
    try std.testing.expect(pass < 80);
    try std.testing.expect(highlands(centre[0] - 910, centre[1] + 712, 1000) > pass + 240);
    try std.testing.expectEqual(0, highlands(-2750, -2590, 1000));
    try std.testing.expectEqual(0, rimWeight(0, 0));
    try std.testing.expectEqual(1, pasture(-2770, -2770));
    try std.testing.expectEqual(0, pasture(-2770, -2594));
    try std.testing.expectEqual(0, highlands(-2670, -3226, 8));
}

test "sediment settles below the wall and respects the channel" {
    var original: [25]f32 = @splat(10);
    var bank: [25]f32 = @splat(80);
    original[12] = 6;
    original[13] = 5.9;
    original[14] = 5.8;
    bank[14] = 2;
    var h = original;
    deposit(&h, &original, &bank, 5, 11, 1, 0.3);
    try std.testing.expect(h[13] - original[13] > h[12] - original[12]);
    try std.testing.expectEqual(original[14], h[14]);
}
