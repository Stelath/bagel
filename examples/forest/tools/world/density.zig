//! Moisture and the per-kind density maps, from slope, height, drainage, valleys, the stream and noise.
//!
//! Each map is the file `<name>.r8`, laid out as the engine reads it (`readMap` in
//! src/world/format.zig): m by m bytes at 4 m, texel (i, k) on height sample (2i, 2k), density = value
//! / 255. The names written today:
//! - `density_broadleaf`, `density_conifer`, `density_shrub`, `density_rock`: how likely an instance of
//!   that kind is to be kept where a candidate falls; for trees, also how full the forest is.
//! - `density_grass`, `density_flowers`: ground cover for the grass milestone to scatter, not placed here.
//! - `moisture`: 0 dry to 1 wet, for ground materials.

const std = @import("std");
const noise = @import("noise.zig");
const pool = @import("pool.zig");
const Ground = @import("ground.zig").Ground;
const stream = @import("stream.zig");

pub const Kind = enum { broadleaf, conifer, shrub, rock, grass, flowers };
pub const kinds = std.enums.values(Kind);

/// Shares of the world the maps are calibrated to, whatever the seed and size.
pub const Targets = struct {
    /// Of the ground, covered by forest.
    forest: f32 = 0.42,
    /// Of the trees, conifers.
    conifer: f32 = 0.25,
};

/// What the maps are made from, all on the density grid.
pub const Inputs = struct {
    reference: bool = false,
    m: usize,
    spacing: f32,
    seed: u32,
    height: []f32,
    /// Height blurred over about 15 m, so slope follows the hillsides and not the small bumps.
    smooth: []f32,
    /// Height minus its average over a few hundred metres: negative in valleys, positive on crests.
    relief: []f32,
    /// Drainage area in square metres, spread over lower neighbours.
    area: []f32,
    /// Metres to the nearest water's edge, negative in the water.
    water: []f32,
    /// 1 where the stream's water stands over the ground in the texel or in one beside it, else 0.
    shallows: []f32,
    /// Height above, and distance along the flow path to, the larger valley channel the ground
    /// drains to; huge where it drains off the world first.
    hand: []f32,
    valley: []f32,
    /// Steepest slope (rise over run) of the ground in the texel, and the share of steep ground nearby.
    steep: []f32,
    talus: []f32,
    /// Heights that 10 and 90 percent of the ground lies below.
    low: f32,
    high: f32,

    /// Borrows `area`, `hand` and `valley`.
    pub fn init(gpa: std.mem.Allocator, ground: Ground, area: []f32, hand: []f32, valley: []f32, s: stream.Stream, seed: u32) !Inputs {
        const n = ground.n;
        const m = n / 2;
        const spacing = ground.spacing * 2;
        const height = try gpa.alloc(f32, m * m);
        const steep = try gpa.alloc(f32, m * m);
        const steep_mask = try gpa.alloc(f32, m * m);
        defer gpa.free(steep_mask);
        for (0..m) |k| for (0..m) |i| {
            var sum: f32 = 0;
            var wsum: f32 = 0;
            var most: f32 = 0;
            for (0..3) |dk| for (0..3) |di| {
                const z = @min(n - 2, (2 * k + dk) -| 1);
                const x = @min(n - 2, (2 * i + di) -| 1);
                const wt: f32 = @floatFromInt((2 - @abs(@as(i32, @intCast(dk)) - 1)) * (2 - @abs(@as(i32, @intCast(di)) - 1)));
                sum += wt * ground.h[z * n + x];
                wsum += wt;
                // The bilinear surface's slope at the middle of the cell this sample starts.
                most = @max(most, ground.slope(ground.origin + (@as(f32, @floatFromInt(x)) + 0.5) * ground.spacing, ground.origin + (@as(f32, @floatFromInt(z)) + 0.5) * ground.spacing));
            };
            height[k * m + i] = sum / wsum;
            steep[k * m + i] = most;
            steep_mask[k * m + i] = if (most > 0.7) 1 else 0;
        };
        const smooth = try gpa.alloc(f32, m * m);
        try blur(gpa, height, m, 3, smooth);
        const relief = try gpa.alloc(f32, m * m);
        try blur(gpa, height, m, 40, relief);
        for (relief, height) |*r, v| r.* = v - r.*;
        const talus = try gpa.alloc(f32, m * m);
        try blur(gpa, steep_mask, m, 3, talus);
        const water = try gpa.alloc(f32, m * m);
        stream.edgeDistance(water, m, spacing, s, 150, 1e9);
        const shallows = try gpa.alloc(f32, m * m);
        @memset(shallows, 0);
        stream.submerged(shallows, m, spacing, ground.h, n, ground.spacing, s);

        // The 10th and 90th percentile heights, from a histogram in 10 cm bins.
        var hist: [8192]u32 = @splat(0);
        for (height) |v| hist[@min(hist.len - 1, @as(usize, @intFromFloat(@max(v, 0) * 10)))] += 1;
        var acc: usize = 0;
        var low: f32 = 0;
        var high: f32 = 0;
        for (hist, 0..) |c, b| {
            const before = acc;
            acc += c;
            if (before < height.len / 10 and acc >= height.len / 10) low = @as(f32, @floatFromInt(b)) / 10;
            if (before < height.len * 9 / 10 and acc >= height.len * 9 / 10) high = @as(f32, @floatFromInt(b)) / 10;
        }
        return .{ .m = m, .spacing = spacing, .seed = seed, .height = height, .smooth = smooth, .relief = relief, .area = area, .water = water, .shallows = shallows, .hand = hand, .valley = valley, .steep = steep, .talus = talus, .low = low, .high = @max(high, low + 1) };
    }

    pub fn deinit(in: Inputs, gpa: std.mem.Allocator) void {
        for ([_][]f32{ in.height, in.smooth, in.relief, in.water, in.shallows, in.steep, in.talus }) |a| gpa.free(a);
    }
};

/// Rise over run of the smoothed ground, and the share of it facing north (-z), in [-1, 1].
fn gradient(in: Inputs, x: usize, z: usize) struct { f32, f32 } {
    const m = in.m;
    const l = if (x == 0) x else x - 1;
    const r = if (x == m - 1) x else x + 1;
    const u = if (z == 0) z else z - 1;
    const d = if (z == m - 1) z else z + 1;
    const gx = (in.smooth[z * m + r] - in.smooth[z * m + l]) / (@as(f32, @floatFromInt(r - l)) * in.spacing);
    const gz = (in.smooth[d * m + x] - in.smooth[u * m + x]) / (@as(f32, @floatFromInt(d - u)) * in.spacing);
    const s = @sqrt(gx * gx + gz * gz);
    // Ground rising southwards faces north; flat ground faces nowhere.
    return .{ s, gz / (s + 1e-6) * noise.smoothstep(0.03, 0.12, s) };
}

pub fn moistureAt(in: Inputs, i: usize, slope: f32) f32 {
    const edge = @max(in.water[i], 0) / 30;
    const near = 1 / (1 + edge * edge);
    // A wetness index without logarithms: drainage area to the quarter power over slope.
    const wet = @sqrt(@sqrt(@sqrt(in.area[i])) / (slope + 0.03));
    const hollow = noise.smoothstep(0, -25, in.relief[i]);
    return std.math.clamp(0.5 * noise.smoothstep(2.5, 9, wet) + 0.6 * near + 0.3 * hollow, 0, 1);
}

/// How strongly a texel wants forest, before the share of forest is calibrated. Slope still counts,
/// but a coarse warped field, the height above the valley floor, the side of the hill it faces and
/// warped clearings count as much, so edges cross the contours instead of tracing them.
fn forestScore(in: Inputs, x: usize, z: usize) f32 {
    const i = z * in.m + x;
    const s, const north = gradient(in, x, z);
    const moist = moistureAt(in, i, s);
    const wx = @as(f32, @floatFromInt(x)) * in.spacing;
    const wz = @as(f32, @floatFromInt(z)) * in.spacing;
    const seed = in.seed;
    // The floors of larger valleys stay open: low above their channel and close to it along the ground.
    // Some reaches of a valley are wooded down to the water all the same.
    const floor = noise.smoothstep(8, 2, in.hand[i]) * noise.smoothstep(120, 40, in.valley[i]) *
        noise.smoothstep(-0.3, 0.2, noise.fbm(wx * (1.0 / 600.0), wz * (1.0 / 600.0), seed +% 23, 2, 0.5));
    const region = noise.warped(wx * (1.0 / 2200.0), wz * (1.0 / 2200.0), seed +% 11, 3, 0.7);
    const clearing = noise.smoothstep(0.12, 0.4, noise.warped(wx * (1.0 / 420.0), wz * (1.0 / 420.0), seed +% 12, 3, 1.1));
    const edge = 0.6 * noise.fbm(wx * (1.0 / 90.0), wz * (1.0 / 90.0), seed +% 13, 3, 0.5) + 0.4 * noise.fbm(wx * (1.0 / 25.0), wz * (1.0 / 25.0), seed +% 14, 2, 0.5);
    return 0.3 * noise.smoothstep(0.04, 0.2, s) + 0.2 * noise.smoothstep(-12, 20, in.relief[i]) + 0.12 * north -
        0.6 * floor - 0.25 * noise.smoothstep(0.6, 0.9, moist) + 0.55 * region - 0.4 * clearing * (1 - 0.5 * noise.smoothstep(0.1, 0.25, s)) +
        0.16 * edge - 0.6 * noise.smoothstep(0.8, 1.1, in.steep[i]);
}

/// How strongly a texel's trees are conifers: higher, steeper and north-facing ground, in stands
/// shaped by a warped field.
fn coniferScore(in: Inputs, x: usize, z: usize) f32 {
    const i = z * in.m + x;
    const s, const north = gradient(in, x, z);
    const wx = @as(f32, @floatFromInt(x)) * in.spacing;
    const wz = @as(f32, @floatFromInt(z)) * in.spacing;
    const elev = (in.height[i] - in.low) / (in.high - in.low);
    return 0.5 * elev + 0.3 * noise.smoothstep(0.1, 0.4, s) + 0.3 * north +
        0.45 * noise.warped(wx * (1.0 / 700.0), wz * (1.0 / 700.0), in.seed +% 16, 3, 0.8) + 0.1 * noise.fbm(wx * (1.0 / 150.0), wz * (1.0 / 150.0), in.seed +% 17, 2, 0.5);
}

const forest_edge = 0.05;
const conifer_edge = 0.08;

fn forestAt(score: f32, bias: f32) f32 {
    return noise.smoothstep(-forest_edge, forest_edge, score - bias);
}

fn coniferAt(score: f32, bias: f32) f32 {
    return noise.smoothstep(-conifer_edge, conifer_edge, score - bias);
}

/// Density of every kind at one texel, each in [0, 1].
fn densityAt(in: Inputs, x: usize, z: usize, forest_score: f32, conifer_score: f32, cal: Calibration) [kinds.len]f32 {
    const i = z * in.m + x;
    const s, _ = gradient(in, x, z);
    const moist = moistureAt(in, i, s);
    const wx = @as(f32, @floatFromInt(x)) * in.spacing;
    const wz = @as(f32, @floatFromInt(z)) * in.spacing;
    const seed = in.seed;
    const rel = in.relief[i];
    const water = in.water[i];
    const steep = in.steep[i];
    const forest = forestAt(forest_score, cal.forest);
    const near_forest = noise.smoothstep(-0.12, 0.12, forest_score - cal.forest);
    const trees = treesAt(in, i, wx, wz, forest);
    const conifer = coniferAt(conifer_score, cal.conifer);

    const patches = noise.smoothstep(0.1, 0.5, noise.fbm(wx * (1.0 / 80.0), wz * (1.0 / 80.0), seed +% 18, 3, 0.5));
    const shrub = 0.4 * 4 * near_forest * (1 - near_forest) + 0.04 * forest + 0.03 * (1 - forest) * patches +
        0.35 * noise.smoothstep(8, 2, water) * noise.smoothstep(0.3, 1, water);

    // Rocks on crags and outcrops, in the scree below them, along the stream, and a few field stones.
    const rock = 0.8 * noise.smoothstep(0.45, 0.85, steep) + 0.5 * noise.smoothstep(0.02, 0.3, in.talus[i]) +
        0.9 * noise.smoothstep(6, 0.5, water) * noise.smoothstep(-0.2, 0.3, water) +
        0.06 * noise.smoothstep(0.3, 0.6, noise.fbm(wx * (1.0 / 120.0), wz * (1.0 / 120.0), seed +% 19, 3, 0.5)) +
        0.08 * noise.smoothstep(15, 40, rel);

    const meadow = (1 - forest) * (1 - noise.smoothstep(0.45, 0.7, s)) * (1 - noise.smoothstep(0.6, 1.0, steep));
    // Flowers drift over whole meadows: a coarse field picks the meadows, a finer one the drifts in them.
    const fields = noise.smoothstep(-0.1, 0.3, noise.warped(wx * (1.0 / 650.0), wz * (1.0 / 650.0), seed +% 20, 3, 0.8));
    const drifts = noise.smoothstep(-0.05, 0.3, noise.warped(wx * (1.0 / 140.0), wz * (1.0 / 140.0), seed +% 21, 4, 0.9));
    const flowers = fields * (0.25 + 0.75 * drifts) * (0.8 + 0.2 * noise.fbm(wx * (1.0 / 12.0), wz * (1.0 / 12.0), seed +% 22, 2, 0.5));

    var out: [kinds.len]f32 = undefined;
    out[@backingInt(Kind.broadleaf)] = trees * (1 - conifer);
    out[@backingInt(Kind.conifer)] = trees * conifer;
    out[@backingInt(Kind.shrub)] = shrub;
    out[@backingInt(Kind.rock)] = rock;
    out[@backingInt(Kind.grass)] = meadow * (0.55 + 0.45 * moist);
    out[@backingInt(Kind.flowers)] = meadow * flowers * (1 - 0.6 * moist) * (1 - noise.smoothstep(0.2, 0.35, s));
    if (in.reference) {
        const site = @import("reserve.zig");
        const half = @as(f32, @floatFromInt(in.m)) * in.spacing / 2;
        const w = site.weight(wx - half, wz - half);
        const rim = site.rimWeight(wx - half, wz - half);
        if (rim > 0 and w < 1) {
            const clear = noise.smoothstep(0.115, 0.38, noise.fbm(wx / 174, wz / 111, 317, 3, 0.5) + 0.14 * noise.gradient(wx / 42, wz / 56, 559));
            const woodland = (1 - clear) * (1 - noise.smoothstep(0.57, 0.79, s));
            const high = [kinds.len]f32{ woodland, 0, 0.09 * woodland + 0.53 * clear * woodland, rock, 1 - woodland, 0.25 * clear };
            for (&out, high) |*v, value| v.* = std.math.lerp(v.*, value, rim);
        }
        if (w > 0) {
            const c = site.cover(wx - half, wz - half, water);
            // Occasional small shrubs and stones where the footpath meets the sward.
            const verge = path(2 * half, in.seed, wx - half, wz - half);
            const edge = 4 * verge * (1 - verge);
            const desired = [kinds.len]f32{ c.wood, 0, c.shrub + 0.32 * edge, c.rock + 0.17 * edge, c.grass, c.flowers };
            for (&out, desired) |*v, value| v.* = std.math.lerp(v.*, value, w);
        }
        const pasture = site.pasture(wx - half, wz - half) * noise.smoothstep(2, 9, water);
        if (pasture > 0) {
            const field = [kinds.len]f32{ 0, 0, 0.004 + 0.28 * (1 - pasture), 0.0006, 1, 0.18 + 0.48 * drifts };
            for (&out, field) |*v, value| v.* = std.math.lerp(v.*, value, pasture);
        }
        const o = @import("overlook.zig").cover(wx - half, wz - half);
        if (o.weight > 0) {
            const desired = [kinds.len]f32{ o.wood, 0, o.shrub, @max(o.rock, 0.5 * noise.smoothstep(0.8, 1.6, steep)), o.grass, o.flowers };
            for (&out, desired) |*v, value| v.* = std.math.lerp(v.*, value, o.weight);
        }
    }
    const dry = noise.smoothstep(0, 0.3, water);
    for (&out) |*v| v.* = std.math.clamp(v.*, 0, 1) * dry;
    return out;
}

/// Forest, plus single trees in the meadow and a few more along the banks.
fn treesAt(in: Inputs, i: usize, wx: f32, wz: f32, forest: f32) f32 {
    const singles = 0.015 * noise.smoothstep(-0.3, 0.4, noise.fbm(wx * (1.0 / 300.0), wz * (1.0 / 300.0), in.seed +% 15, 2, 0.5));
    const banks = noise.smoothstep(25, 6, in.water[i]) * noise.smoothstep(1, 3, in.water[i]);
    return forest + (1 - forest) * (singles + 0.1 * banks);
}

/// The seed-one trail through the open meadow to the stream. Positions are
/// in centred world metres, shared by ground cover and instance placement.
pub fn path(size: f32, seed: u32, x: f32, z: f32) f32 {
    if (size != 8192 or seed != 1 or z < -2700 or z > -2434 or x < -2930 or x > -2710) return 0;
    const t = (z + 2700) / 266;
    const centre = -2740 - 159 * t + 10 * @sin(t * 15) + 4 * @sin(t * 31);
    return (1 - noise.smoothstep(1, 4.5, @abs(x - centre))) * noise.smoothstep(0, 0.04, t) * noise.smoothstep(1, 0.96, t);
}

pub fn quantise(v: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(v, 0, 1) * 255));
}

/// Offsets of the forest and conifer scores that give the target shares.
pub const Calibration = struct { forest: f32, conifer: f32 };

/// Writes moisture and one map per kind, after calibrating the forest and conifer shares.
pub fn build(gpa: std.mem.Allocator, in: Inputs, targets: Targets, moisture: []u8, maps: *const [kinds.len][]u8) !Calibration {
    const m = in.m;
    const fs = try gpa.alloc(f32, m * m);
    defer gpa.free(fs);
    const cs = try gpa.alloc(f32, m * m);
    defer gpa.free(cs);
    const Scores = struct { in: Inputs, fs: []f32, cs: []f32 };
    pool.forRows(m, Scores{ .in = in, .fs = fs, .cs = cs }, struct {
        fn row(c: Scores, z: usize) void {
            for (0..c.in.m) |x| {
                c.fs[z * c.in.m + x] = forestScore(c.in, x, z);
                c.cs[z * c.in.m + x] = coniferScore(c.in, x, z);
            }
        }
    }.row);

    const row_sums = try gpa.alloc([2]f64, m);
    defer gpa.free(row_sums);
    var cal: Calibration = .{ .forest = 0, .conifer = 0 };
    // Bisection on each offset; the shares fall as the offset rises.
    var lo: f32 = -3;
    var hi: f32 = 3;
    for (0..40) |_| {
        cal.forest = (lo + hi) / 2;
        const share = sums(in, fs, cs, cal, row_sums, .forest);
        if (share[0] / share[1] > targets.forest) lo = cal.forest else hi = cal.forest;
    }
    lo = -3;
    hi = 3;
    for (0..40) |_| {
        cal.conifer = (lo + hi) / 2;
        const share = sums(in, fs, cs, cal, row_sums, .conifer);
        if (share[0] / share[1] > targets.conifer) lo = cal.conifer else hi = cal.conifer;
    }

    const Ctx = struct { in: Inputs, fs: []const f32, cs: []const f32, cal: Calibration, moisture: []u8, maps: *const [kinds.len][]u8 };
    pool.forRows(m, Ctx{ .in = in, .fs = fs, .cs = cs, .cal = cal, .moisture = moisture, .maps = maps }, struct {
        fn row(c: Ctx, z: usize) void {
            for (0..c.in.m) |x| {
                const i = z * c.in.m + x;
                c.moisture[i] = quantise(moistureAt(c.in, i, gradient(c.in, x, z)[0]));
                for (densityAt(c.in, x, z, c.fs[i], c.cs[i], c.cal), 0..) |v, k| c.maps[k][i] = quantise(v);
            }
        }
    }.row);
    return cal;
}

/// For `.forest`: forest cover and texel count. For `.conifer`: conifer trees and all trees. Rows are
/// summed on their own and then in order, so the result does not depend on the thread count.
fn sums(in: Inputs, fs: []const f32, cs: []const f32, cal: Calibration, rows: [][2]f64, comptime what: enum { forest, conifer }) [2]f64 {
    const Ctx = struct { in: Inputs, fs: []const f32, cs: []const f32, cal: Calibration, rows: [][2]f64 };
    pool.forRows(in.m, Ctx{ .in = in, .fs = fs, .cs = cs, .cal = cal, .rows = rows }, struct {
        fn row(c: Ctx, z: usize) void {
            var a: f64 = 0;
            var b: f64 = 0;
            for (0..c.in.m) |x| {
                const i = z * c.in.m + x;
                const forest = forestAt(c.fs[i], c.cal.forest);
                if (what == .forest) {
                    a += forest;
                    b += 1;
                } else {
                    const trees = treesAt(c.in, i, @as(f32, @floatFromInt(x)) * c.in.spacing, @as(f32, @floatFromInt(z)) * c.in.spacing, forest);
                    a += trees * coniferAt(c.cs[i], c.cal.conifer);
                    b += trees;
                }
            }
            c.rows[z] = .{ a, b };
        }
    }.row);
    var total: [2]f64 = .{ 0, 0 };
    for (rows) |r| {
        total[0] += r[0];
        total[1] += r[1];
    }
    return total;
}

/// Three box blurs in a row, close to a Gaussian of the given radius in texels.
pub fn blur(gpa: std.mem.Allocator, src: []const f32, m: usize, radius: usize, out: []f32) !void {
    const tmp = try gpa.alloc(f32, src.len);
    defer gpa.free(tmp);
    @memcpy(out, src);
    const Ctx = struct { a: []f32, b: []f32, m: usize, r: usize, stride: usize, step: usize };
    const pass = struct {
        // One running-sum line per row: line `k` starts at k * stride and steps by `step`.
        fn line(c: Ctx, k: usize) void {
            const r: i64 = @intCast(c.r);
            const len: i64 = @intCast(c.m);
            var sum: f64 = 0;
            var j: i64 = -r - 1;
            while (j < r) : (j += 1) sum += c.a[k * c.stride + @as(usize, @intCast(std.math.clamp(j, 0, len - 1))) * c.step];
            for (0..c.m) |t| {
                const ti: i64 = @intCast(t);
                sum += c.a[k * c.stride + @as(usize, @intCast(@min(ti + r, len - 1))) * c.step];
                sum -= c.a[k * c.stride + @as(usize, @intCast(std.math.clamp(ti - r - 1, 0, len - 1))) * c.step];
                c.b[k * c.stride + t * c.step] = @floatCast(sum / @as(f64, @floatFromInt(2 * c.r + 1)));
            }
        }
    }.line;
    for (0..3) |_| {
        pool.forRows(m, Ctx{ .a = out, .b = tmp, .m = m, .r = radius, .stride = m, .step = 1 }, pass);
        pool.forRows(m, Ctx{ .a = tmp, .b = out, .m = m, .r = radius, .stride = 1, .step = m }, pass);
    }
}

test blur {
    var src: [64]f32 = @splat(3);
    var out: [64]f32 = undefined;
    try blur(std.testing.allocator, &src, 8, 2, &out);
    for (out) |v| try std.testing.expectApproxEqAbs(@as(f32, 3), v, 1e-5);
}
