//! The hollow's inside, after the film's `mats.hollow` (README.md): the oak's grey lip with moss on it, the pale wood that
//! teeth have worn round the door, and the dark rot of the room, each passing into the next. The image goes once round
//! the door and from its lip to the back wall; what grows up the trunk does so in the wood, however the image is wrapped.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const V = @Vector(3, f32);

pub const size = .{ 0.6, 0.6 };
pub const finish: material.Finish = .{ .specular = 0.5 };

/// The lip, the door and the room, as turned round the door's axis: metres out from the trunk's skin and from the axis.
pub const profile = [_][2]f32{ .{ -0.012, 0.117 }, .{ 0.004, 0.100 }, .{ 0.014, 0.088 }, .{ 0.016, 0.078 }, .{ 0.006, 0.068 }, .{ -0.015, door }, .{ -0.045, 0.064 }, .{ -0.047, 0.085 }, .{ -0.082, 0.115 }, .{ -0.132, 0.135 }, .{ -0.182, 0.140 }, .{ -0.232, 0.130 }, .{ -0.282, 0.105 }, .{ -0.317, 0.06 }, .{ -0.337, 0.001 } };
pub const door = 0.060;

/// The point `turn` radians round the door and `at` points along the profile, from the door's middle.
pub fn point(turn: f32, at: f32) V {
    const k: usize = @min(@as(usize, @intFromFloat(at)), profile.len - 2);
    const f = at - @as(f32, @floatFromInt(k));
    // Catmull and Rom's curve through the profile.
    var p: [2]f32 = undefined;
    for (&p, profile[k -| 1], profile[k], profile[k + 1], profile[@min(k + 2, profile.len - 1)]) |*o, w, x, y, z| o.* = 0.5 * (2 * x + f * (y - w) + f * f * (2 * w - 5 * x + 4 * y - z) + f * f * f * (3 * x - w - 3 * y + z));
    const out = @max(p[1], 0.0005);
    // The room reaches higher over the door than under it.
    return .{ p[0], out * @sin(turn) + 0.045 * smooth(6, 9, at), out * @cos(turn) };
}

/// Noise from -1 to 1 that changes `across` times a metre, and `up` times on the way up.
pub fn noise(p: V, across: f32, up: f32) f32 {
    const splat = struct {
        fn splat(x: f32) V {
            return @splat(x);
        }
    }.splat;
    const q = p * V{ across, up, across } + splat(40);
    const cell = @floor(q);
    const f = q - cell;
    const w = f * f * (splat(3) - splat(2) * f);
    var sum: f32 = 0;
    for (0..8) |k| {
        const c: V = .{ @floatFromInt(k & 1), @floatFromInt(k >> 1 & 1), @floatFromInt(k >> 2) };
        const r = @sin(@reduce(.Add, (cell + c) * V{ 127.1, 311.7, 74.7 }) + across) * 4375.85;
        sum += (2 * (r - @floor(r)) - 1) * @reduce(.Mul, splat(1) - c + (splat(2) * c - splat(1)) * w);
    }
    return sum;
}

/// `octaves` of it, each twice as fine and `gain` as strong as the last, from 0 to 1 and mostly near a half.
fn cloud(p: V, across: f32, up: f32, octaves: usize, gain: f32) f32 {
    var sum: f32 = 0;
    var all: f32 = 0;
    var weight: f32 = 1;
    var finer: f32 = 1;
    for (0..octaves) |_| {
        sum += weight * noise(p, across * finer, up * finer);
        all += weight;
        weight *= gain;
        finer *= 2;
    }
    return 0.5 + 0.85 * sum / all;
}

pub fn make(m: material.Maker) !material.Surface {
    const out = try m.surface();
    for (out.height, out.color, out.roughness, 0..) |*h, *c, *r, i| {
        const x, const up = m.place(i);
        const at = up * (profile.len - 1);
        const p = point(std.math.tau * x, at);
        const fibre = smooth(0.25, 0.75, 0.68 * cloud(p, 170, 15, 5, 0.62) + 0.32 * cloud(p, 640, 60, 3, 0.6));
        const split = smooth(0.36, 0.50, cloud(p, 74, 9, 3, 0.55));
        const grit = cloud(p, 420, 420, 4, 0.65);
        const blotch = cloud(p, 26, 26, 4, 0.6);
        // How far in, give or take: past the lip at 0, in the rot at 1.
        const in = smooth(2.8, 7.4, at) + 0.5 * (blotch - 0.5) + 0.35 * (fibre - 0.5) * smooth(3, 5, at);
        const lip = mix(mix(.{ 0.060, 0.047, 0.034 }, .{ 0.225, 0.180, 0.125 }, fibre), mix(.{ 0.030, 0.045, 0.010 }, .{ 0.140, 0.165, 0.040 }, grit), smooth(0.46, 0.62, cloud(p, 38, 38, 5, 0.65)));
        const worn = mix(.{ 0.200, 0.115, 0.055 }, .{ 0.480, 0.330, 0.190 }, fibre);
        const rot = material.shade(mix(.{ 0.030, 0.017, 0.009 }, .{ 0.170, 0.096, 0.049 }, fibre), (1 - 0.45 * smooth(0.45, 0.62, blotch)) * material.lerp(0.25, 1, split));
        c.* = material.shade(mix(mix(lip, worn, smooth(0.02, 0.18, in)), rot, smooth(0.45, 0.95, in)), 0.7 + 0.5 * smooth(0.3, 0.7, grit));
        h.* = 0.0024 * fibre + 0.0010 * grit + 0.0012 * split * smooth(0.4, 0.9, in);
        r.* = 0.82;
    }
    return out;
}
