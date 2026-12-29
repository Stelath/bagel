//! How sound crosses the open: the octaves everything that never stops is weighed in, what distance and the ground in
//! between take from each, and how any number of such sources become noise in two ears.

const std = @import("std");
const mixer = @import("mixer.zig");
const Ground = @import("world_format").Ground;
const Vec3 = @import("../math/math.zig").Vec3;

/// The octaves around 63, 125, 250, 500, 1000, 2000, 4000, 8000 and 16000 Hz.
pub const octaves = 9;
/// A power, or a share of it, in each octave.
pub const Spectrum = @Vector(octaves, f32);
const middle: Spectrum = .{ 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16_000 };
const sound_speed = 340.0;

comptime {
    std.debug.assert(mixer.bed_count == 2 * octaves);
}

/// Noise of this level between `low` and `high` Hz, going as the frequency to the power `tilt` between them, by octave.
pub fn noise(comptime low: f64, comptime high: f64, comptime tilt: f64, comptime level: f64) Spectrum {
    return comptime blk: {
        @setEvalBranchQuota(100_000);
        var out: [octaves]f64 = @splat(0);
        var sum: f64 = 0;
        const parts = 6;
        // From an octave under the lowest, whose power goes to it.
        for (0..(octaves + 1) * parts) |i| {
            const f = 1000 * @exp2((@as(f64, i) + 0.5) / parts - 5.5);
            const edges = (1 + std.math.pow(f64, low / f, 6)) * (1 + std.math.pow(f64, f / high, 6));
            const power = f * std.math.pow(f64, f, 2 * tilt) / edges;
            out[@max(i / parts, 1) - 1] += power;
            sum += power;
        }
        for (&out) |*o| o.* *= level * level / sum;
        break :blk @as(Spectrum, @floatCast(@as(@Vector(octaves, f64), out)));
    };
}

/// Decibels a metre of air takes at 20 degrees and 70% humidity (ISO 9613-1).
const loss: Spectrum = .{ 0.00009, 0.00033, 0.00112, 0.00279, 0.00498, 0.00904, 0.02309, 0.07763, 0.28107 };

/// The share of each octave left after `d` metres of air.
pub fn reach(d: f32) Spectrum {
    return @exp(@as(Spectrum, @splat(-0.23026 * d)) * loss);
}

/// The share of the level, not the power, that a sound of `hz` keeps over `d` metres of air.
pub fn carry(hz: f32, d: f32) f32 {
    const x = std.math.clamp(@log2(hz / 1000) + 4, 0, octaves - 1.001);
    const i: usize = @intFromFloat(x);
    const table: [octaves]f32 = loss;
    const db = table[i] * std.math.pow(f32, table[i + 1] / table[i], x - @as(f32, @floatFromInt(i)));
    return @exp(-0.11513 * db * d);
}

/// Metres longer the way over the ground is than the straight line it blocks from `a` to `b`; 0 for a clear view.
/// shortcut: only the height field stands in the way, no trunks, rocks or walls; ask the scene once it can be asked.
pub fn detour(ground: Ground, a: Vec3, b: Vec3) f32 {
    const flat = std.math.hypot(b[0] - a[0], b[2] - a[2]);
    const steps: usize = @intFromFloat(@min(24, flat / 2));
    var most: f32 = 0;
    for (1..@max(steps, 1)) |i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
        const h = ground.height(a[0] + (b[0] - a[0]) * t, a[2] + (b[2] - a[2]) * t) - (a[1] + (b[1] - a[1]) * t);
        if (h > 0) most = @max(most, 0.5 * h * h / (flat * t * (1 - t)));
    }
    return most;
}

/// The share of the power that bends over such a hill, after Maekawa: 1 at the edge of sight, less the higher the pitch.
/// 25 dB at most, as in ISO 9613-2.
pub fn behind(way: f32) Spectrum {
    const one: Spectrum = @splat(1);
    return @max(one / (one + @as(Spectrum, @splat(40.0 / sound_speed * way)) * middle), @as(Spectrum, @splat(0.003)));
}

/// The same for the level of a sound of `hz`.
pub fn muffled(way: f32, hz: f32) f32 {
    return @sqrt(@max(1 / (1 + 40.0 / sound_speed * way * hz), 0.003));
}

/// Noise as two ears take it in, a power for each and what of it is the same in both.
pub const Heard = struct {
    left: Spectrum = @splat(0),
    right: Spectrum = @splat(0),
    both: Spectrum = @splat(0),

    /// One more source, at `pan` from -1 for the left to 1 for the right. The shorter the waves, the less an ear's share
    /// matches the other's, unless it stands straight ahead; so sources spread out in front sound as wide as they are.
    pub fn add(h: *Heard, power: Spectrum, pan: f32) void {
        const g = mixer.Ears.at(pan, 1).gain;
        const late = middle * @as(Spectrum, @splat(0.0006 * pan));
        h.left += power * @as(Spectrum, @splat(g[0] * g[0]));
        h.right += power * @as(Spectrum, @splat(g[1] * g[1]));
        h.both += power * @as(Spectrum, @splat(g[0] * g[1])) / (@as(Spectrum, @splat(1)) + @as(Spectrum, @splat(3)) * late * late);
    }

    /// Noise all around, with `same` of its power alike in both ears.
    pub fn around(h: *Heard, left: Spectrum, right: Spectrum, same: f32) void {
        h.left += left;
        h.right += right;
        h.both += @sqrt(left * right) * @as(Spectrum, @splat(same));
    }

    /// `o` as well, its level times `l` in the left ear and `r` in the right.
    pub fn plus(h: *Heard, o: Heard, l: Spectrum, r: Spectrum) void {
        h.left += o.left * l * l;
        h.right += o.right * r * r;
        h.both += o.both * l * r;
    }

    pub fn ease(h: *Heard, to: Heard, share: f32) void {
        const s: Spectrum = @splat(share);
        h.left += (to.left - h.left) * s;
        h.right += (to.right - h.right) * s;
        h.both += (to.both - h.both) * s;
    }

    /// The levels of two beds of noise an octave that together give this: the root of the matrix the three powers make,
    /// which moves smoothly as they do.
    pub fn levels(h: Heard, gain: f32) [mixer.bed_count][2]f32 {
        const tiny: Spectrum = @splat(1e-20);
        const s = @sqrt(@max(h.left * h.right - h.both * h.both, tiny));
        const scale = @as(Spectrum, @splat(gain)) / @sqrt(h.left + h.right + s + s + tiny);
        const first: [octaves]f32 = (h.left + s) * scale;
        const cross: [octaves]f32 = h.both * scale;
        const second: [octaves]f32 = (h.right + s) * scale;
        var out: [mixer.bed_count][2]f32 = undefined;
        // Under a hundredth of a 16-bit step there is nothing to hear, and a silent bed costs nothing.
        for (0..octaves) |i| {
            out[2 * i] = if (first[i] < 3e-7) .{ 0, 0 } else .{ first[i], cross[i] };
            out[2 * i + 1] = if (second[i] < 3e-7) .{ 0, 0 } else .{ cross[i], second[i] };
        }
        return out;
    }
};

/// Gives the mixer's beds their octaves, two of each. As steep at the edges as they are, they add up to an even spectrum.
pub fn tune(m: *mixer.Mixer) void {
    var bands: [mixer.bed_count]mixer.Band = undefined;
    for (@as([octaves]f32, middle), 0..) |hz, i| {
        bands[2 * i] = .of(hz / std.math.sqrt2, hz * std.math.sqrt2, -0.5);
        bands[2 * i + 1] = bands[2 * i];
    }
    m.tune(&bands);
}

pub fn smooth(a: f32, b: f32, x: f32) f32 {
    const t = std.math.clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

/// `hash01` of shaders/shared.slang.
pub fn hash(x: u32, y: u32, salt: u32) f32 {
    var h = x *% 0x8da6b343 ^ y *% 0xd8163841 ^ salt *% 0xcb1ab31f;
    h ^= h >> 16;
    h *%= 0x7feb352d;
    h ^= h >> 15;
    h *%= 0x846ca68b;
    h ^= h >> 16;
    return @as(f32, @floatFromInt(h >> 8)) / 16777216;
}

/// Its `valueNoise`, which the plants' gusts (`salt` 3) and the shore's waves are read from.
pub fn field(x: f64, y: f64, period: u32, salt: u32) f32 {
    const s: f32 = @floatCast(x - @floor(x));
    const t: f32 = @floatCast(y - @floor(y));
    const i: u32 = @intFromFloat(@mod(@floor(x), @as(f64, @floatFromInt(period))));
    const k: u32 = @intFromFloat(@mod(@floor(y), @as(f64, @floatFromInt(period))));
    const next_i = (i + 1) % period;
    const next_k = (k + 1) % period;
    const u = s * s * (3 - 2 * s);
    const lerp = std.math.lerp;
    return lerp(lerp(hash(i, k, salt), hash(next_i, k, salt), u), lerp(hash(i, next_k, salt), hash(next_i, next_k, salt), u), t * t * (3 - 2 * t));
}

/// A smooth wander between -1 and 1, one turn a unit of `t`.
pub fn sway(t: f64, salt: u32) f32 {
    const i: u32 = @truncate(@as(u64, @intFromFloat(t)));
    const s: f32 = @floatCast(t - @floor(t));
    return 2 * std.math.lerp(hash(i, 0, salt + 100), hash(i +% 1, 0, salt + 100), s * s * (3 - 2 * s)) - 1;
}

// Tests ------------------------------------------------------------------------------------------

const testing = std.testing;

test "the beds bring each ear the power asked for, and as much of it alike" {
    const m = try testing.allocator.create(mixer.Mixer);
    defer testing.allocator.destroy(m);
    for ([_]f32{ 0.9, 0, -0.5 }) |same| {
        m.init();
        tune(m);
        var h: Heard = .{};
        h.around(comptime noise(200, 6000, -0.5, 0.05), comptime noise(200, 6000, -0.5, 0.1), 0);
        h.both = @sqrt(h.left * h.right) * @as(Spectrum, @splat(same));
        m.levels(0, h.levels(1));
        var out: [2 * mixer.rate]f32 = undefined;
        m.mix(out[0..9600]);
        m.mix(&out);
        var sum: [3]f32 = @splat(0);
        var i: usize = 0;
        while (i < out.len) : (i += 2) for (&sum, [3]f32{ out[i] * out[i], out[i + 1] * out[i + 1], out[i] * out[i + 1] }) |*s, x| {
            s.* += x / mixer.rate;
        };
        try testing.expectApproxEqRel(0.05, @sqrt(sum[0]), 0.08);
        try testing.expectApproxEqRel(0.1, @sqrt(sum[1]), 0.08);
        try testing.expectApproxEqAbs(same, sum[2] / @sqrt(sum[0] * sum[1]), 0.06);
    }
}

test "distance dulls, and a hill muffles the high notes most" {
    const far = reach(300);
    try testing.expect(far[1] > 0.95 and far[7] < 0.01);
    try testing.expectApproxEqRel(@sqrt(far[6]), carry(4000, 300), 1e-3);
    var heights: [64 * 64]f32 = undefined;
    for (&heights, 0..) |*h, i| h.* = if (i % 64 == 32) 10 else 0;
    const ground: Ground = .{ .n = 64, .spacing = 1, .origin = 0, .h = &heights };
    try testing.expectEqual(0, detour(ground, .{ 4, 1, 30 }, .{ 28, 1, 30 }));
    try testing.expectEqual(0, detour(ground, .{ 4, 12, 30 }, .{ 60, 12, 30 }));
    const way = detour(ground, .{ 12, 1, 30 }, .{ 52, 1, 30 });
    // Over a wall 9 m above the line, 20 m from either end: twice 21.9 m instead of 40.
    try testing.expectApproxEqRel(2 * std.math.hypot(20.0, 9.0) - 40, way, 0.15);
    try testing.expect(behind(way)[0] > 8 * behind(way)[6] and behind(way)[0] < 0.05 and behind(0)[8] == 1);
}
