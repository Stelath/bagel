//! The cloud layer's map, which src/render/sky.zig writes once below the haze in the sky's table texture (air.slang's
//! CLOUD_ROW): `texels` a side over `tile` metres, with a texel of the tile's far side around it so that linear filtering
//! wraps. Red is the clouds' shape, tiling fractal value noise remapped so that every value from 0 to 1 is equally
//! common: `Weather.cloud_cover` is then the share covered, and `Weather.cloudMean` averages over values alone. Green is
//! finer noise of the same kind, which shaders/sky.slang reads at a smaller scale to wear the clouds' edges.

const std = @import("std");

pub const tile = 6000;
pub const texels = 254;
pub const side = texels + 2;

/// `rgba16_float` texels, `side` rows of `side`, the top row first.
pub fn map(allocator: std.mem.Allocator) ![]f16 {
    const shape = try allocator.alloc(f32, texels * texels);
    defer allocator.free(shape);
    const detail = try allocator.alloc(f32, texels * texels);
    defer allocator.free(detail);
    for (0..texels) |j| for (0..texels) |i| {
        const x = (@as(f32, @floatFromInt(i)) + 0.5) / texels;
        const y = (@as(f32, @floatFromInt(j)) + 0.5) / texels;
        // Cells of 1.5 km and down for the shape, of 750 m and down for the detail.
        shape[j * texels + i] = fbm(x, y, 4, 6, 1);
        detail[j * texels + i] = fbm(x, y, 8, 4, 11);
    };
    try equalize(allocator, shape);
    try equalize(allocator, detail);
    const out = try allocator.alloc(f16, side * side * 4);
    for (0..side) |j| for (0..side) |i| {
        // Stored texel i is the tile's i - 1, wrapped.
        const k = (j + texels - 1) % texels * texels + (i + texels - 1) % texels;
        out[(j * side + i) * 4 ..][0..4].* = .{ @floatCast(shape[k]), @floatCast(detail[k]), 0, 0 };
    };
    return out;
}

/// Octaves of value noise from `period` cells across the tile, doubling, each half the last's amplitude.
fn fbm(x: f32, y: f32, period: u32, octaves: u32, seed: u32) f32 {
    var sum: f32 = 0;
    var amplitude: f32 = 1;
    var p = period;
    for (0..octaves) |o| {
        sum += amplitude * valueNoise(x * @as(f32, @floatFromInt(p)), y * @as(f32, @floatFromInt(p)), p, seed + @as(u32, @intCast(o)));
        amplitude *= 0.5;
        p *= 2;
    }
    return sum;
}

/// Smoothly interpolated hashes at the integer lattice, which repeats every `period` cells.
fn valueNoise(u: f32, v: f32, period: u32, seed: u32) f32 {
    const iu: u32 = @intFromFloat(@floor(u));
    const iv: u32 = @intFromFloat(@floor(v));
    const fu = fade(u - @floor(u));
    const fv = fade(v - @floor(v));
    const a = hash(iu % period, iv % period, seed);
    const b = hash((iu + 1) % period, iv % period, seed);
    const c = hash(iu % period, (iv + 1) % period, seed);
    const d = hash((iu + 1) % period, (iv + 1) % period, seed);
    return std.math.lerp(std.math.lerp(a, b, fu), std.math.lerp(c, d, fu), fv);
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
}
