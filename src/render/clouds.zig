//! The cloud layer's map, which src/render/sky.zig writes once below the haze in the sky's table texture (air.slang's
//! CLOUD_ROW): `texels` a side over `tile` metres, with a texel of the tile's far side around it so that linear filtering
//! wraps. Red is the clouds' shape, tiling fractal gradient noise, warped, remapped so that every value from 0 to 1 is equally
//! common: `Weather.cloud_cover` is then the share covered, and `Weather.cloudMean` averages over values alone. Green is
//! finer noise of the same kind, which shaders/sky.slang reads at a smaller scale to wear the clouds' edges.
//! Blue and alpha hold the slices of a tiling volume of billows for the cloud volume, `billow_slices` cells of
//! `billow_side` texels and a gutter: alpha is the slice above blue's, so one filtered read interpolates all three axes.

const std = @import("std");

pub const tile = 12000;
pub const texels = 254;
pub const side = texels + 2;
pub const billow_side = 40;
pub const billow_slices = 36;
const billow_cell = billow_side + 2;
const billow_columns = 6;

/// `rgba16_float` texels, `side` rows of `side`, the top row first.
pub fn map(allocator: std.mem.Allocator) ![]f16 {
    const shape = try allocator.alloc(f32, texels * texels);
    defer allocator.free(shape);
    const detail = try allocator.alloc(f32, texels * texels);
    defer allocator.free(detail);
    for (0..texels) |j| for (0..texels) |i| {
        const x = (@as(f32, @floatFromInt(i)) + 0.5) / texels;
        const y = (@as(f32, @floatFromInt(j)) + 0.5) / texels;
        // Every size from 2 km down to scraps, as real fields have, gathered loosely into regions. The warp draws the
        // outlines out into hooks and tongues.
        const u = @mod(x + 0.02 * fbm(x, y, 9, 3, 0.6, 31), 1);
        const v = @mod(y + 0.02 * fbm(x, y, 9, 3, 0.6, 41), 1);
        shape[j * texels + i] = 0.35 * gradientNoise(x * 3, y * 3, 3, 51) + fbm(u, v, 9, 5, 0.65, 1);
        detail[j * texels + i] = fbm(x, y, 32, 3, 0.5, 11);
    };
    try equalize(allocator, shape);
    try equalize(allocator, detail);
    const out = try allocator.alloc(f16, side * side * 4);
    for (0..side) |j| for (0..side) |i| {
        // Stored texel i is the tile's i - 1, wrapped.
        const k = (j + texels - 1) % texels * texels + (i + texels - 1) % texels;
        out[(j * side + i) * 4 ..][0..4].* = .{ @floatCast(shape[k]), @floatCast(detail[k]), 0, 0 };
    };
    const volume = try billowVolume(allocator);
    defer allocator.free(volume);
    for (0..billow_slices) |s| for (0..billow_cell) |j| for (0..billow_cell) |i| {
        const x = 1 + s % billow_columns * billow_cell + i;
        const y = 1 + s / billow_columns * billow_cell + j;
        const texel = (j + billow_side - 1) % billow_side * billow_side + (i + billow_side - 1) % billow_side;
        const slice = billow_side * billow_side;
        out[(y * side + x) * 4 ..][2..4].* = .{ @floatCast(volume[s * slice + texel]), @floatCast(volume[(s + 1) % billow_slices * slice + texel]) };
    };
    return out;
}

/// The billows, slice by slice; the caller frees them.
fn billowVolume(allocator: std.mem.Allocator) ![]f32 {
    const volume = try allocator.alloc(f32, billow_side * billow_side * billow_slices);
    errdefer allocator.free(volume);
    for (0..billow_slices) |s| for (0..billow_side) |j| for (0..billow_side) |i| {
        const at = [3]f32{ (@as(f32, @floatFromInt(i)) + 0.5) / billow_side, (@as(f32, @floatFromInt(j)) + 0.5) / billow_side, @as(f32, @floatFromInt(s)) / billow_slices };
        volume[(s * billow_side + j) * billow_side + i] = 0.6 * billows(at, 3, 21) + 0.27 * billows(at, 6, 22) + 0.13 * billows(at, 12, 23);
    };
    try equalize(allocator, volume);
    return volume;
}

/// Cells across and down `heaps`, each of three slices and the one above them.
const heap_cells = [2]u32{ 4, 3 };
pub const heap_size = [2]u32{ heap_cells[0] * billow_cell, heap_cells[1] * billow_cell };

/// The billows alone as `rgba8_unorm` texels, a sixth of their bytes in the map: for passes that read them many times a pixel they then
/// stay in the card's nearest memory (shaders/cascade.slang, `billow`).
pub fn heaps(allocator: std.mem.Allocator) ![]u8 {
    const volume = try billowVolume(allocator);
    defer allocator.free(volume);
    const out = try allocator.alloc(u8, heap_size[0] * heap_size[1] * 4);
    for (0..heap_size[1]) |y| for (0..heap_size[0]) |x| {
        const first = 3 * (y / billow_cell * heap_cells[0] + x / billow_cell);
        const texel = (y % billow_cell + billow_side - 1) % billow_side * billow_side + (x % billow_cell + billow_side - 1) % billow_side;
        for (0..4) |k| out[(y * heap_size[0] + x) * 4 + k] = @intFromFloat(@round(255 * volume[(first + k) % billow_slices * billow_side * billow_side + texel]));
    };
    return out;
}

/// Rounded lobes: 1 at the points of a jittered lattice that repeats every `period` cells, falling away from the nearest.
fn billows(at: [3]f32, period: u32, seed: u32) f32 {
    var cell: [3]u32 = undefined;
    var in: [3]f32 = undefined;
    for (at, &cell, &in) |v, *c, *f| {
        const u = v * @as(f32, @floatFromInt(period));
        c.* = @intFromFloat(@floor(u));
        f.* = u - @floor(u);
    }
    var nearest: f32 = 3;
    for (0..27) |k| {
        const step = [3]u32{ @intCast(k % 3), @intCast(k / 3 % 3), @intCast(k / 9) };
        var id: [3]u32 = undefined;
        for (&id, cell, step) |*o, c, s| o.* = (c + period + s - 1) % period;
        const lane = seed + 131 * id[2];
        var d2: f32 = 0;
        for (in, step, 0..) |f, s, axis| {
            const d = @as(f32, @floatFromInt(s)) - 1 + hash(id[0], id[1], lane + 977 * @as(u32, @intCast(axis))) - f;
            d2 += d * d;
        }
        nearest = @min(nearest, d2);
    }
    return 1 - @sqrt(nearest);
}

/// Octaves of gradient noise from `period` cells across the tile, doubling, each `keep` of the last's amplitude.
fn fbm(x: f32, y: f32, period: u32, octaves: u32, keep: f32, seed: u32) f32 {
    var sum: f32 = 0;
    var amplitude: f32 = 1;
    var p = period;
    for (0..octaves) |o| {
        sum += amplitude * gradientNoise(x * @as(f32, @floatFromInt(p)), y * @as(f32, @floatFromInt(p)), p, seed + @as(u32, @intCast(o)));
        amplitude *= keep;
        p *= 2;
    }
    return sum;
}

/// Perlin's: slopes of hashed directions at the integer lattice, which repeats every `period` cells. About -0.7 to 0.7,
/// and unlike interpolated values it leaves no blocks along the lattice.
fn gradientNoise(u: f32, v: f32, period: u32, seed: u32) f32 {
    const iu: u32 = @intFromFloat(@floor(u));
    const iv: u32 = @intFromFloat(@floor(v));
    const fu = u - @floor(u);
    const fv = v - @floor(v);
    var corner: [4]f32 = undefined;
    for (&corner, 0..) |*c, k| {
        const i: u32 = @intCast(k & 1);
        const j: u32 = @intCast(k >> 1);
        const turn = std.math.tau * hash((iu + i) % period, (iv + j) % period, seed);
        c.* = @cos(turn) * (fu - @as(f32, @floatFromInt(i))) + @sin(turn) * (fv - @as(f32, @floatFromInt(j)));
    }
    return std.math.lerp(std.math.lerp(corner[0], corner[1], fade(fu)), std.math.lerp(corner[2], corner[3], fade(fu)), fade(fv));
}

fn fade(t: f32) f32 {
    return t * t * t * (t * (t * 6 - 15) + 10);
}

fn hash(x: u32, y: u32, seed: u32) f32 {
    var h: u32 = x *% 0x8da6b343 ^ y *% 0xd8163841 ^ seed *% 0xcb1ab31f;
    h ^= h >> 13;
    h *%= 0x5bd1e995;
    h ^= h >> 15;
    return @as(f32, @floatFromInt(h >> 8)) / (1 << 24);
}

/// Replaces each value by its rank's place from 0 to 1, so every value is equally common.
fn equalize(allocator: std.mem.Allocator, values: []f32) !void {
    const order = try allocator.alloc(u32, values.len);
    defer allocator.free(order);
    for (order, 0..) |*o, i| o.* = @intCast(i);
    std.sort.pdq(u32, order, values, struct {
        fn less(v: []f32, a: u32, b: u32) bool {
            return v[a] < v[b];
        }
    }.less);
    for (order, 0..) |o, rank| values[o] = (@as(f32, @floatFromInt(rank)) + 0.5) / @as(f32, @floatFromInt(values.len));
}

test "the cloud map wraps at its edges and holds every shape value equally often" {
    const m = try map(std.testing.allocator);
    defer std.testing.allocator.free(m);
    // The gutter repeats the far side: stored column 0 is the tile's last, column side - 1 its first.
    for (0..side) |j| {
        try std.testing.expectEqual(m[(j * side + 0) * 4], m[(j * side + texels) * 4]);
        try std.testing.expectEqual(m[(j * side + side - 1) * 4], m[(j * side + 1) * 4]);
    }
    var below: u32 = 0;
    var sum: f64 = 0;
    for (1..side - 1) |j| for (1..side - 1) |i| {
        const v: f32 = m[(j * side + i) * 4];
        sum += v;
        if (v < 0.25) below += 1;
    };
    try std.testing.expectApproxEqAbs(0.5, sum / (texels * texels), 1e-3);
    try std.testing.expectApproxEqAbs(0.25, @as(f32, @floatFromInt(below)) / (texels * texels), 1e-3);
    // The warped shape runs on across the tile's edge: its mean step there is no larger than anywhere else.
    var across: [2]f32 = .{ 0, 0 };
    for (1..side - 1) |j| for ([2]usize{ 0, side / 2 }, &across) |i, *a| {
        a.* += @abs(@as(f32, m[(j * side + i) * 4]) - m[(j * side + i + 1) * 4]);
    };
    try std.testing.expect(across[0] < 1.5 * across[1]);
}

test "the small table of billows holds the slices of the map" {
    const m = try map(std.testing.allocator);
    defer std.testing.allocator.free(m);
    const small = try heaps(std.testing.allocator);
    defer std.testing.allocator.free(small);
    for (0..billow_slices) |s| for ([_]usize{ 0, 7, billow_cell - 1 }) |i| {
        const here = (i + 1 + s % billow_columns * billow_cell + (1 + s / billow_columns * billow_cell + 5) * side) * 4;
        const there = (i + s / 3 % heap_cells[0] * billow_cell + (s / 3 / heap_cells[0] * billow_cell + 5) * heap_size[0]) * 4 + s % 3;
        for (0..2) |k| try std.testing.expectApproxEqAbs(m[here + 2 + k], @as(f32, @floatFromInt(small[there + k])) / 255, 0.003);
    };
}

test "a billow slice's gutter wraps and its alpha is the slice above" {
    const m = try map(std.testing.allocator);
    defer std.testing.allocator.free(m);
    const last = billow_slices - 1;
    const row = 1 + last / billow_columns * billow_cell + 7;
    const column = 1 + last % billow_columns * billow_cell;
    for (2..4) |channel| try std.testing.expectEqual(m[(row * side + column) * 4 + channel], m[(row * side + column + billow_side) * 4 + channel]);
    for (0..billow_cell) |i| try std.testing.expectEqual(m[(8 * side + 1 + i) * 4 + 2], m[(row * side + column + i) * 4 + 3]);
}
