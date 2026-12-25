//! Vectors, and noise in space, where `noise.zig` has it on a tile: what is painted on a mesh with images of its own is
//! worked out where the surface lies, so that no seam of them shows.

const std = @import("std");

/// Metres; y is up.
pub const V = @Vector(3, f32);

pub fn splat(x: f32) V {
    return @splat(x);
}
pub fn dot(a: V, b: V) f32 {
    return @reduce(.Add, a * b);
}
pub fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
pub fn length(a: V) f32 {
    return @sqrt(dot(a, a));
}
pub fn unit(a: V) V {
    return a / splat(@max(length(a), 1e-20));
}
pub fn mix(a: V, b: V, t: f32) V {
    return a + (b - a) * splat(t);
}
pub const lerp = std.math.lerp;

/// 0 up to `from`, 1 past `to`, a smooth step between; `from` may be the larger.
pub fn smooth(from: f32, to: f32, x: f32) f32 {
    const t = std.math.clamp((x - from) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}

fn hash(x: i32, y: i32, z: i32, seed: u32) u32 {
    var h = @as(u32, @bitCast(x)) *% 0x8da6b343 ^ @as(u32, @bitCast(y)) *% 0xd8163841 ^ @as(u32, @bitCast(z)) *% 0xcb1ab31f ^ seed *% 0x9e3779b9;
    h ^= h >> 15;
    h *%= 0x85ebca6b;
    h ^= h >> 13;
    h *%= 0xc2b2ae35;
    return h ^ h >> 16;
}

fn part(h: u32, shift: u5) f32 {
    return @as(f32, @floatFromInt(h >> shift & 1023)) / 1023;
}

/// Smooth random bumps about 1 apart, of mean 0, seldom past 1 either way.
pub fn noise(p: V, seed: u32) f32 {
    const f = @floor(p);
    const t = p - f;
    const s = t * t * t * (t * (t * splat(6) - splat(15)) + splat(10));
    const i: @Vector(3, i32) = @intFromFloat(f);
    var c: [8]f32 = undefined;
    for (&c, 0..) |*v, k| {
        const dx: i32 = @intCast(k & 1);
        const dy: i32 = @intCast(k >> 1 & 1);
        const dz: i32 = @intCast(k >> 2);
        const h = hash(i[0] + dx, i[1] + dy, i[2] + dz, seed);
        const g: V = .{ part(h, 0) * 2 - 1, part(h, 10) * 2 - 1, part(h, 20) * 2 - 1 };
        v.* = dot(g, t - V{ @floatFromInt(dx), @floatFromInt(dy), @floatFromInt(dz) });
    }
    const x0 = lerp(c[0], c[1], s[0]);
    const x1 = lerp(c[2], c[3], s[0]);
    const x2 = lerp(c[4], c[5], s[0]);
    const x3 = lerp(c[6], c[7], s[0]);
    return 1.7 * lerp(lerp(x0, x1, s[1]), lerp(x2, x3, s[1]), s[2]);
}

/// `octaves` of it, each twice as fine and half as strong.
pub fn layers(p: V, seed: u32, octaves: u32) f32 {
    var sum: f32 = 0;
    var by: f32 = 1;
    var q = p;
    for (0..octaves) |o| {
        sum += by * noise(q, seed +% @as(u32, @intCast(o)) *% 101);
        q = q * splat(2.03) + splat(17.3);
        by *= 0.5;
    }
    return sum;
}

/// The distance to the nearest of points strewn about 1 apart, to the second nearest, a random number of the nearest and
/// where it is.
pub const Cell = struct { near: f32, next: f32, id: f32, at: V };
pub fn cells(p: V, seed: u32) Cell {
    const f = @floor(p);
    const t = p - f;
    const i: @Vector(3, i32) = @intFromFloat(f);
    var out: Cell = .{ .near = 9, .next = 9, .id = 0, .at = p };
    var dz: i32 = -1;
    while (dz <= 1) : (dz += 1) {
        var dy: i32 = -1;
        while (dy <= 1) : (dy += 1) {
            var dx: i32 = -1;
            while (dx <= 1) : (dx += 1) {
                const h = hash(i[0] + dx, i[1] + dy, i[2] + dz, seed);
                const at: V = .{ @as(f32, @floatFromInt(dx)) + part(h, 0), @as(f32, @floatFromInt(dy)) + part(h, 10), @as(f32, @floatFromInt(dz)) + part(h, 20) };
                const d = dot(at - t, at - t);
                if (d < out.near) {
                    out = .{ .near = d, .next = out.near, .id = part(h *% 0x2545f491, 20), .at = f + at };
                } else out.next = @min(out.next, d);
            }
        }
    }
    return .{ .near = @sqrt(out.near), .next = @sqrt(out.next), .id = out.id, .at = out.at };
}

test "noise is even, goes on past its cells' edges and is another for another seed" {
    var sum: f32 = 0;
    var most: f32 = 0;
    var same: f32 = 0;
    for (0..20000) |k| {
        const p: V = .{ @as(f32, @floatFromInt(k)) * 0.0371, @as(f32, @floatFromInt(k % 97)) * 0.13 - 6, -3.7 };
        const a = noise(p, 1);
        sum += a;
        most = @max(most, @abs(a - noise(p + splat(1e-3), 1)));
        same += a * noise(p, 2);
        try std.testing.expect(@abs(a) < 2.5 and cells(p, 1).near <= cells(p, 1).next);
    }
    try std.testing.expect(@abs(sum / 20000) < 0.03 and most < 0.02 and @abs(same / 20000) < 0.02);
}
