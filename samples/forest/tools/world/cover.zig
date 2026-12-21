//! What covers the ground where: one weight map per ground layer the game draws (`App.drawWorld`'s `.ground`),
//! from the density maps, moisture, slope and the stream. Each map is the file `ground_<layer>.r8`, laid out as
//! the density maps are; at every texel the layers' weights add up to 255 exactly.
//! - `litter`: the forest floor, under trees and where the ground is neither open, wet nor bare.
//! - `meadow`: open grassland, where the grass map is.
//! - `moss`: wet ground, in the forest and in wet meadows.
//! - `rock`: bare rock and scree, on crags and steep rocky ground.
//! - `pebbles`: river stones, in the stream and along its banks.

const std = @import("std");
const noise = @import("noise.zig");
const pool = @import("pool.zig");
const density = @import("density.zig");

pub const Layer = enum { litter, meadow, moss, rock, pebbles };
pub const layers = std.enums.values(Layer);

/// Each layer's share of texel `i`, adding up to 1. `grass`, `rock`, `conifer` and `moisture` are the texel's
/// maps, 0 to 1.
pub fn cover(in: density.Inputs, i: usize, grass: f32, rock: f32, conifer: f32, moisture: f32) [layers.len]f32 {
    const steep = in.steep[i];
    const water = in.water[i];
    const wx = @as(f32, @floatFromInt(i % in.m)) * in.spacing;
    const wz = @as(f32, @floatFromInt(i / in.m)) * in.spacing;
    // The stream's bed and the banks within a few metres of the water. Nothing but stones under the water: soil
    // there grew grass in it.
    const pebbles = @max(in.shallows[i], noise.smoothstep(6, 1, water) * (0.75 + 0.25 * noise.smoothstep(-0.2, 0.3, noise.fbm(wx * (1.0 / 30.0), wz * (1.0 / 30.0), in.seed +% 41, 2, 0.5))));
    // Crags, and the rocky ground of the rock map where it is steep enough to shed soil.
    const bare = std.math.clamp(noise.smoothstep(0.57, 0.91, steep) + noise.smoothstep(0.35, 0.8, rock) * noise.smoothstep(0.29, 0.54, steep), 0, 1);
    const open = noise.smoothstep(0.05, 0.45, grass);
    // Moss where it is wet, and in patches under the conifers.
    const patches = noise.smoothstep(0, 0.4, noise.fbm(wx * (1.0 / 60.0), wz * (1.0 / 60.0), in.seed +% 42, 3, 0.5));
    var wet = std.math.clamp(noise.smoothstep(0.45, 0.7, moisture) + 0.5 * conifer * patches * (1 - open), 0, 1);
    if (in.reference) {
        // A wet, shaded soil can support moss under scattered litter.
        // Keep the bank saturated but break up solid carpets on the terrace.
        const damp = noise.smoothstep(4, 14, water) * (1 - open);
        const mottling = noise.fbm(wx / 11, wz / 9, 523, 3, 0.5);
        wet *= 1 - damp * (0.85 - 0.20 * mottling);
    }
    var out: [layers.len]f32 = undefined;
    const soil = (1 - pebbles) * (1 - bare);
    out[@backingInt(Layer.pebbles)] = pebbles;
    out[@backingInt(Layer.rock)] = (1 - pebbles) * bare;
    out[@backingInt(Layer.meadow)] = soil * open * (1 - 0.6 * wet);
    out[@backingInt(Layer.moss)] = soil * wet * (1 - 0.4 * open);
    out[@backingInt(Layer.litter)] = soil * (1 - open) * (1 - wet);
    const size = @as(f32, @floatFromInt(in.m)) * in.spacing;
    const worn = density.path(size, in.seed, wx - size / 2, wz - size / 2);
    // Keep exposed stream bed and rock. Trampled organic soil grades into gravel.
    const worn_ground = worn * (out[0] + out[1] + out[2]);
    inline for (0..3) |k| out[k] *= 1 - worn;
    out[@backingInt(Layer.litter)] += worn_ground * 0.55;
    out[@backingInt(Layer.pebbles)] += worn_ground * 0.45;
    return out;
}

/// The shares as bytes adding up to 255: each rounded down, then the largest remainders rounded up.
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

/// Writes the weight maps, `maps` in `layers` order, from `density_maps` (in `density.kinds` order) and `moisture`.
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

test quantise {
    const q = quantise(.{ 0.2, 0.2, 0.2, 0.2, 0.2 });
    var sum: u32 = 0;
    for (q) |v| sum += v;
    try std.testing.expectEqual(@as(u32, 255), sum);
    try std.testing.expectEqual([5]u8{ 255, 0, 0, 0, 0 }, quantise(.{ 1, 0, 0, 0, 0 }));
    try std.testing.expectEqual([5]u8{ 128, 127, 0, 0, 0 }, quantise(.{ 0.5, 0.5, 0, 0, 0 }));
}
