//! Hashing and 2D gradient noise. Only +, -, *, / and floor are used, so every optimise mode rounds
//! the same way and a seed gives the same bytes everywhere.

const std = @import("std");

pub fn mix(x: u32) u32 {
    var h = x;
    h ^= h >> 16;
    h *%= 0x85EBCA6B;
    h ^= h >> 13;
    h *%= 0xC2B2AE35;
    h ^= h >> 16;
    return h;
}

pub fn hash3(a: u32, b: u32, c: u32) u32 {
    return mix(a *% 0x8DA6B343 ^ mix(b *% 0xD8163841 ^ mix(c *% 0xCB1AB31F)));
}

/// A uniform value in [0, 1) from a hash.
pub fn unit(h: u32) f32 {
    return @as(f32, @floatFromInt(h >> 8)) * (1.0 / 16777216.0);
}

const gradients = blk: {
    var g: [16][2]f32 = undefined;
    for (&g, 0..) |*v, i| {
        const a = @as(f32, @floatFromInt(i)) * (2.0 * std.math.pi / 16.0) + 0.2;
        v.* = .{ @cos(a), @sin(a) };
    }
    break :blk g;
};

fn fade(t: f32) f32 {
    return t * t * t * (t * (t * 6 - 15) + 10);
}

/// Perlin gradient noise, roughly in [-1, 1].
pub fn gradient(x: f32, y: f32, seed: u32) f32 {
    const fx = @floor(x);
    const fy = @floor(y);
    const ix: u32 = @bitCast(@as(i32, @intFromFloat(fx)));
    const iy: u32 = @bitCast(@as(i32, @intFromFloat(fy)));
    const tx = x - fx;
    const ty = y - fy;
    const g00 = gradients[hash3(ix, iy, seed) & 15];
    const g10 = gradients[hash3(ix +% 1, iy, seed) & 15];
    const g01 = gradients[hash3(ix, iy +% 1, seed) & 15];
    const g11 = gradients[hash3(ix +% 1, iy +% 1, seed) & 15];
    const n00 = g00[0] * tx + g00[1] * ty;
    const n10 = g10[0] * (tx - 1) + g10[1] * ty;
    const n01 = g01[0] * tx + g01[1] * (ty - 1);
    const n11 = g11[0] * (tx - 1) + g11[1] * (ty - 1);
    const u = fade(tx);
    const v = fade(ty);
    const a = n00 + (n10 - n00) * u;
    const b = n01 + (n11 - n01) * u;
    return (a + (b - a) * v) * 1.4;
}

/// Each octave is turned by a 3-4-5 triangle's angle so the lattice axes of the octaves do not line up.
fn nextOctave(x: *f32, y: *f32) void {
    const nx = (0.8 * x.* - 0.6 * y.*) * 2.0 + 17.3;
    const ny = (0.6 * x.* + 0.8 * y.*) * 2.0 + 31.7;
    x.* = nx;
    y.* = ny;
}

/// Fractal sum, normalised to roughly [-1, 1].
pub fn fbm(x0: f32, y0: f32, seed: u32, octaves: u32, gain: f32) f32 {
    var x = x0;
    var y = y0;
    var sum: f32 = 0;
    var amp: f32 = 1;
    var norm: f32 = 0;
    for (0..octaves) |i| {
        sum += amp * gradient(x, y, seed +% @as(u32, @intCast(i)));
        norm += amp;
        amp *= gain;
        nextOctave(&x, &y);
    }
    return sum / norm;
}

/// Ridged fractal in [0, 1]: sharp crests where the noise crosses zero, each octave weighted by the one
/// before so the detail gathers on the crests (Musgrave).
pub fn ridged(x0: f32, y0: f32, seed: u32, octaves: u32, gain: f32) f32 {
    var x = x0;
    var y = y0;
    var sum: f32 = 0;
    var amp: f32 = 1;
    var norm: f32 = 0;
    var weight: f32 = 1;
    for (0..octaves) |i| {
        var r = 1 - @abs(gradient(x, y, seed +% @as(u32, @intCast(i))));
        r = @max(r, 0);
        r = r * r * weight;
        weight = @min(r * 2, 1);
        sum += amp * r;
        norm += amp;
        amp *= gain;
        nextOctave(&x, &y);
    }
    return sum / norm;
}

/// fbm with its domain bent by two more fbm fields, `warp` lattice units at most, which turns round
/// blobs into lobed, elongated shapes.
pub fn warped(x: f32, y: f32, seed: u32, octaves: u32, warp: f32) f32 {
    const qx = x + warp * fbm(x + 5.2, y + 1.3, seed +% 101, 2, 0.5);
    const qy = y + warp * fbm(x + 9.1, y + 4.7, seed +% 202, 2, 0.5);
    return fbm(qx, qy, seed +% 303, octaves, 0.5);
}

pub fn smoothstep(e0: f32, e1: f32, x: f32) f32 {
    const t = std.math.clamp((x - e0) / (e1 - e0), 0, 1);
    return t * t * (3 - 2 * t);
}

test gradient {
    var lo: f32 = 0;
    var hi: f32 = 0;
    for (0..10000) |i| {
        const f: f32 = @floatFromInt(i);
        const n = gradient(f * 0.137, f * 0.071, 7);
        lo = @min(lo, n);
        hi = @max(hi, n);
    }
    try std.testing.expect(lo > -1.2 and hi < 1.2 and hi - lo > 1.0);
}
