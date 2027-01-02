const std = @import("std");
const noise = @import("noise.zig");
const pool = @import("pool.zig");
const density = @import("density.zig");

pub const Layer = enum { litter, meadow, moss, rock, pebbles };
pub const layers = std.enums.values(Layer);

fn bankGravel(distance: f32, bar: f32) f32 {
    return noise.smoothstep(2.1 + 0.9 * bar, -1.1 + 0.5 * bar, distance);
}

pub fn cover(in: density.Inputs, i: usize, grass: f32, rock: f32, conifer: f32, moisture: f32) [layers.len]f32 {
    const steep = in.steep[i];
    const water = in.water[i];
    const wx = @as(f32, @floatFromInt(i % in.m)) * in.spacing;
    const wz = @as(f32, @floatFromInt(i / in.m)) * in.spacing;
    const pebbles = if (in.reference) bankGravel(water, noise.smoothstep(-0.33, 0.38, noise.fbm(wx / 21, wz / 13, in.seed +% 41, 3, 0.5))) else @max(in.shallows[i], noise.smoothstep(6, 1, water) * (0.75 + 0.25 * noise.smoothstep(-0.2, 0.3, noise.fbm(wx * (1.0 / 30.0), wz * (1.0 / 30.0), in.seed +% 41, 2, 0.5))));
    var bare = std.math.clamp(noise.smoothstep(0.57, 0.91, steep) + noise.smoothstep(0.35, 0.8, rock) * noise.smoothstep(0.29, 0.54, steep), 0, 1);
    if (in.reference) {
        const half = @as(f32, @floatFromInt(in.m)) * in.spacing * 0.5;
        const shelf = @import("reserve.zig").mask(wx - half, wz - half) * noise.smoothstep(8, 24, water);
        const debris = noise.smoothstep(0.04, 0.30, in.talus[i]) * noise.smoothstep(0.16, 0.5, steep);
        bare = @max(bare, shelf * (0.72 * debris));
    }
    const drawn = if (in.reference) @import("overlook.zig").cover(wx - @as(f32, @floatFromInt(in.m)) * in.spacing * 0.5, wz - @as(f32, @floatFromInt(in.m)) * in.spacing * 0.5) else @import("overlook.zig").Cover{};
    const held = drawn.weight * (drawn.grass + drawn.tangle);
    bare *= 1 - @max(held, drawn.weight * drawn.wood);
    const open = noise.smoothstep(0.05, 0.45, grass);
    const patches = noise.smoothstep(0, 0.4, noise.fbm(wx * (1.0 / 60.0), wz * (1.0 / 60.0), in.seed +% 42, 3, 0.5));
    var wet = std.math.clamp(noise.smoothstep(0.45, 0.7, moisture) + 0.5 * conifer * patches * (1 - open), 0, 1);
    wet *= 1 - held;
    if (in.reference) {
        const damp = noise.smoothstep(4, 14, water) * (1 - open);
        const mottling = noise.fbm(wx / 11, wz / 9, 523, 3, 0.5);
        wet *= @max(0, 1 - damp * (0.85 - 0.20 * mottling));
        wet *= 1 - open * 0.68 * noise.smoothstep(10, 2, water);
        wet = std.math.lerp(wet, 0.85, drawn.weight * drawn.wood * (1 - drawn.grass - drawn.tangle));
    }
    var out: [layers.len]f32 = undefined;
    const soil = (1 - pebbles) * (1 - bare);
    out[@backingInt(Layer.pebbles)] = pebbles;
    out[@backingInt(Layer.rock)] = (1 - pebbles) * bare;
    const mossy: f32 = if (in.reference) 0.6 else 0;
    out[@backingInt(Layer.meadow)] = soil * open * (1 - mossy * wet);
    out[@backingInt(Layer.moss)] = soil * wet * (1 - (1 - mossy) * open);
    out[@backingInt(Layer.litter)] = soil * (1 - open) * (1 - wet);
    const size = @as(f32, @floatFromInt(in.m)) * in.spacing;
    const wash = if (in.reference) @import("overlook.zig").gravel(wx - size / 2, wz - size / 2) else 0;
    const worn = @max(density.path(size, in.seed, wx - size / 2, wz - size / 2) * (1 - drawn.weight), wash);
    const worn_ground = worn * (out[0] + out[1] + out[2]);
    inline for (0..3) |k| out[k] *= 1 - worn;
    const stones = std.math.lerp(0.45, 0.13, wash);
    out[@backingInt(Layer.litter)] += worn_ground * (1 - stones);
    out[@backingInt(Layer.pebbles)] += worn_ground * stones;
    return out;
}

pub fn quantise(shares: [layers.len]f32) [layers.len]u8 {
    var sum: f32 = 0;
    for (shares) |s| sum += s;
    var out: [layers.len]u8 = undefined;
    var rest: [layers.len]f32 = undefined;
    var left: i32 = 255;
    for (shares, &out, &rest) |s, *o, *r| {
        const v = s / sum * 255;
        o.* = @intFromFloat(@floor(v));
        r.* = v - @floor(v);
        left -= o.*;
    }
    while (left > 0) : (left -= 1) {
        var best: usize = 0;
        for (rest, 0..) |r, k| if (r > rest[best]) {
            best = k;
        };
        out[best] += 1;
        rest[best] = -1;
    }
    return out;
}

pub fn build(in: density.Inputs, density_maps: *const [density.kinds.len][]u8, moisture: []const u8, maps: *const [layers.len][]u8) void {
    const Ctx = struct { in: density.Inputs, d: *const [density.kinds.len][]u8, moisture: []const u8, maps: *const [layers.len][]u8 };
    pool.forRows(in.m, Ctx{ .in = in, .d = density_maps, .moisture = moisture, .maps = maps }, struct {
        fn row(c: Ctx, z: usize) void {
            for (0..c.in.m) |x| {
                const i = z * c.in.m + x;
                const d = c.d;
                const byte = struct {
                    fn of(v: u8) f32 {
                        return @as(f32, @floatFromInt(v)) / 255;
                    }
                }.of;
                const trees = byte(d[@backingInt(density.Kind.broadleaf)][i]) + byte(d[@backingInt(density.Kind.conifer)][i]);
                const conifer = if (trees > 0) byte(d[@backingInt(density.Kind.conifer)][i]) / trees else 0;
                const shares = cover(c.in, i, byte(d[@backingInt(density.Kind.grass)][i]), byte(d[@backingInt(density.Kind.rock)][i]), conifer, byte(c.moisture[i]));
                for (quantise(shares), c.maps) |v, map| map[i] = v;
            }
        }
    }.row);
}

test "the gravel margin stays narrow even on the inside of a bend" {
    for ([_]f32{ 0, 0.5, 1 }) |bar| {
        try std.testing.expectEqual(1, bankGravel(-1.5, bar));
        try std.testing.expect(bankGravel(0, bar) > 0.65);
        try std.testing.expectEqual(0, bankGravel(3, bar));
    }
}

test quantise {
    const q = quantise(.{ 0.2, 0.2, 0.2, 0.2, 0.2 });
    var sum: u32 = 0;
    for (q) |v| sum += v;
    try std.testing.expectEqual(@as(u32, 255), sum);
    try std.testing.expectEqual([5]u8{ 255, 0, 0, 0, 0 }, quantise(.{ 1, 0, 0, 0, 0 }));
    try std.testing.expectEqual([5]u8{ 128, 127, 0, 0, 0 }, quantise(.{ 0.5, 0.5, 0, 0, 0 }));
}
