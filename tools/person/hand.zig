//! What a hand has and the model leaves out: nails, knuckles and the skin that lies in folds over them, tendons, veins, and the
//! lines of the palm. All of it is laid out by the hand's own joints as it stands.

const std = @import("std");
const vec = @import("material").space;
const surface = @import("surface.zig");
const palm = @import("pose.zig").palm;
const V = vec.V;
const splat = vec.splat;
const smooth = vec.smooth;
const dot = vec.dot;
const noise = vec.noise;

/// At a place on it: `swell`, metres it stands out, and `crease`, metres a line goes in; `nail`, 0 to 1, whose `white` is where it
/// stands free or begins; `vein`, `palm` and `knuckle` are how much of each there is, and `shade` how
/// little light gets in.
pub const Marks = struct { swell: f32 = 0, crease: f32 = 0, nail: f32 = 0, white: f32 = 0, vein: f32 = 0, palm: f32 = 0, knuckle: f32 = 0, shade: f32 = 0 };

/// A joint's folds: how far along the finger they lie, metres to the next, how deep they are and how far the joint stands out.
const Folds = struct { along: f32, apart: f32, deep: f32, out: f32 };
const Finger = struct {
    /// Its joints from the knuckle to the tip, and the way its nail faces.
    at: []const V,
    back: V,
    nail: [2]f32,
};

pub const Hand = struct {
    j: [21]V,
    elbow: V,
    /// To the little finger's side, the way it points, and the way its back faces.
    across: V,
    ahead: V,
    back: V,
    /// How far tendons and veins show, 0 to 1, and whose hand it is.
    lean: f32,
    seed: u32,

    pub fn init(j: [21]V, elbow: V, lean: f32, seed: u32) Hand {
        const across = vec.unit(j[17] - j[5]);
        const way = (j[5] + j[9] + j[13] + j[17]) * splat(0.25) - j[0];
        const ahead = vec.unit(way - across * splat(dot(way, across)));
        return .{ .j = j, .elbow = elbow, .across = across, .ahead = ahead, .back = -palm(j, across, ahead), .lean = lean, .seed = seed };
    }

    fn finger(h: *const Hand, k: usize) Finger {
        // The thumb's first joint is in the palm, and its back is turned to the side.
        return if (k == 0)
            .{ .at = h.j[2..5], .back = h.back * splat(0.5) - h.across * splat(0.85), .nail = .{ 0.0075, 0.0145 } }
        else
            .{ .at = h.j[1 + 4 * k ..][0..4], .back = h.back, .nail = ([_][2]f32{ .{ 0.0056, 0.0115 }, .{ 0.0059, 0.0120 }, .{ 0.0055, 0.0115 }, .{ 0.0045, 0.0095 } })[k - 1] };
    }

    /// Of the skin at `p`, which faces along `n`, as it stands.
    pub fn at(h: *const Hand, p: V, n: V) Marks {
        var out: Marks = .{};
        const from = p - h.j[0];
        const up = dot(from, h.ahead);
        const lower = vec.unit(h.j[0] - h.elbow);
        const on_arm = vec.length(p - h.elbow - lower * splat(dot(p - h.elbow, lower)));
        if (up < -0.30 or up > 0.24 or (up < 0 and on_arm > 0.08) or vec.length(from) > 0.32) return out;
        const facing = dot(n, h.back);
        const over = smooth(0.1, 0.6, facing);
        const wave = noise(p * splat(330), h.seed + 1);

        // Which finger, if any: the nearest, past the web between them.
        var nearest: f32 = 1;
        var which: usize = 0;
        for (0..5) |k| {
            const f = h.finger(k);
            for (f.at[1..], f.at[0 .. f.at.len - 1]) |b, a| {
                const e = b - a;
                const far = vec.length(p - a - e * splat(std.math.clamp(dot(p - a, e) / dot(e, e), 0, 1)));
                if (far < nearest) {
                    nearest = far;
                    which = k;
                }
            }
        }
        const f = h.finger(which);
        const tip = f.at[f.at.len - 1];
        const way = vec.unit(tip - f.at[0]);
        const back = vec.unit(f.back - way * splat(dot(f.back, way)));
        const beside = vec.cross(way, back);
        const past = dot(p - f.at[0], way);
        const web = 0.42 * vec.length(f.at[1] - f.at[0]);
        const on = if (nearest < 0.02) smooth(web - 0.008, web + 0.006, past) else 0;
        if (on > 0) {
            const top = dot(n, back);
            const side = dot(p - f.at[1], beside);
            out.palm = on * smooth(0.0, -0.5, top);
            for (f.at[1 .. f.at.len - 1], 0..) |joint, k| {
                const last = k + 2 == f.at.len - 1;
                const folds: Folds = if (last and which > 0) .{ .along = 0.0030, .apart = 0.0013, .deep = 0.00016, .out = 0.0003 } else .{ .along = 0.0052, .apart = 0.0019, .deep = 0.00030, .out = 0.0009 };
                const t = dot(p - joint, way);
                const here = @exp(-square(t / folds.along));
                const dorsal = on * smooth(0.25, 0.75, top);
                out.swell += folds.out * @exp(-square(t / 0.0075)) * dorsal;
                // They bow round the joint, away from its middle.
                const bowed = t * (1 - 14 * @abs(side)) + 0.00045 * wave;
                out.crease += folds.deep * here * dorsal * line(@mod(bowed / folds.apart, 1) - 0.5, 0.16) * (0.7 + 0.5 * noise(p * splat(700), h.seed + 2));
                out.knuckle += here * dorsal;
                // On the other side it folds along one line, or two.
                const under = on * smooth(-0.1, -0.5, top);
                out.crease += 0.00045 * under * (line(t + 0.0004 * wave, 0.0006) + if (last) 0 else 0.7 * line(t - 0.0021 + 0.0005 * wave, 0.0005));
            }
            out.crease += 0.00045 * smooth(-0.1, -0.5, top) * line(past - web - 0.004 + 0.0004 * wave, 0.0007);
            const wide, const long = f.nail;
            nail(&out, dot(p - tip, beside) / wide, (dot(tip - p, way) - 0.0004) / long, f.nail, smooth(0.0, 0.25, top), if (which < 3) 1 else 0.3);
            if (on == 1) return out;
        }
        const rest = 1 - on;
        const x = dot(from, h.across);
        // The knuckles themselves stand out most.
        for (1..5) |k| {
            const at_knuckle = h.j[1 + 4 * k];
            const off = p - at_knuckle;
            const flat = off - h.back * splat(dot(off, h.back));
            const here = @exp(-dot(flat, flat) / square(0.0080)) * over;
            out.swell += 0.0021 * here;
            out.knuckle += 0.7 * here;
            out.crease += 0.00016 * here * line(@mod(dot(off, h.ahead) / 0.0022 + 0.5 * wave, 1) - 0.5, 0.2);
            // From each a tendon runs to the wrist, where they come together.
            const to = dot(at_knuckle - h.j[0], h.ahead);
            const share = up / to;
            if (share > 0 and share < 1) {
                const tendon = x - std.math.lerp(0.22, 1, share) * dot(at_knuckle - h.j[0], h.across);
                out.swell += h.lean * 0.0011 * @exp(-square(tendon / 0.0019)) * smooth(0.12, 0.55, share) * over;
            }
        }
        const there = @max(over, 0.6 * smooth(0.0, -0.03, up));
        out.vein = rest * h.lean * there * smooth(0.10, 0.07, up) * veins(.{ dot(p, h.across), dot(p, h.back), dot(p, h.ahead) }, h.seed + 3);
        out.swell += 0.0007 * out.vein;

        if (up > -0.012) out.palm = @max(out.palm, rest * smooth(0.0, -0.45, facing) * smooth(-0.012, 0.006, up));
        const inside = rest * smooth(-0.35, -0.7, facing);
        if (inside > 0) {
            const from_x = dot(h.j[5] - h.j[0], h.across);
            const q = [2]f32{ (x - from_x) / (dot(h.j[17] - h.j[0], h.across) - from_x), up / dot(h.j[9] - h.j[0], h.ahead) };
            for (lines) |l| out.crease += inside * 0.00055 * line(0.08 * awayFrom(l, q) + 0.0004 * wave, 0.0008);
            for ([_]f32{ 0.001, -0.007 }) |t| out.crease += inside * 0.00040 * line(up - t + 0.0009 * noise(p * splat(90), h.seed + 8), 0.0007);
        }
        return out;
    }
};

/// Draws a nail that is `size` half across and along: `u` runs from -1 to 1 over it and `v` from its free end to where it begins.
/// `top` is 0 where the skin faces away from it, and `moon` how much of the pale half moon shows.
pub fn nail(out: *Marks, u: f32, v: f32, size: [2]f32, top: f32, moon: f32) void {
    if (@abs(u) > 1.4 or v < -0.2 or v > 1.3 or top == 0) return;
    // Metres inside its outline, which is round where it begins.
    const in = @min((1 - @abs(u)) * size[0], (1 - 0.30 * u * u - v) * size[1], (v - 0.10 * u * u) * size[1]);
    out.nail = smooth(-0.0001, 0.0002, in) * top;
    // Skin rolls up against its sides and over where it begins; its free end throws a line of shade. It is bent across.
    const held = top * smooth(0.0, 0.12, v);
    out.crease += held * (0.00035 * line(in + 0.0002, 0.0003) - 0.00030 * line(in + 0.0013, 0.0008));
    out.crease = std.math.lerp(out.crease, -0.00045 * (1 - u * u), out.nail);
    out.shade = @max(out.shade, 0.8 * top * line(v * size[1] + 0.0004, 0.0003) * smooth(1.0, 0.8, @abs(u)));
    out.white = out.nail * @max(smooth(0.10, 0.07, v - 0.06 * u * u), 0.45 * moon * smooth(0.78, 0.84, v - 0.1 + 0.18 * u * u));
}

/// How much of a vein is at `p`, whose third number runs along the limb: a net drawn out that way, open here and there.
pub fn veins(p: V, seed: u32) f32 {
    const bent = p + V{ noise(p * splat(55), seed), noise(p * splat(55), seed + 1), noise(p * splat(55), seed + 2) } * splat(0.006);
    const net = vec.cells(bent / V{ 0.021, 0.021, 0.048 }, seed + 3);
    return smooth(-0.15, 0.25, noise(p * splat(24), seed + 4)) * smooth(0.13, 0.0, net.next - net.near);
}

/// The palm's three great lines, from under the forefinger to under the little one, and from the wrist to the knuckles.
const lines = [_][3][2]f32{
    .{ .{ 1.10, 0.72 }, .{ 0.60, 0.68 }, .{ 0.12, 0.98 } },
    .{ .{ -0.15, 0.72 }, .{ 0.45, 0.68 }, .{ 1.00, 0.42 } },
    .{ .{ -0.15, 0.74 }, .{ 0.42, 0.55 }, .{ 0.20, 0.03 } },
};

/// How far `q` is from the curve through `l`'s ends, drawn to its middle.
fn awayFrom(l: [3][2]f32, q: [2]f32) f32 {
    var best: f32 = 9;
    var last = l[0];
    for (1..13) |k| {
        const t = @as(f32, @floatFromInt(k)) / 12;
        var next: [2]f32 = undefined;
        for (&next, l[0], l[1], l[2]) |*o, a, b, c| o.* = (1 - t) * (1 - t) * a + 2 * t * (1 - t) * b + t * t * c;
        const e = [2]f32{ next[0] - last[0], next[1] - last[1] };
        const d = [2]f32{ q[0] - last[0], q[1] - last[1] };
        const f = std.math.clamp((d[0] * e[0] + d[1] * e[1]) / (e[0] * e[0] + e[1] * e[1]), 0, 1);
        best = @min(best, std.math.hypot(d[0] - e[0] * f, d[1] - e[1] * f));
        last = next;
    }
    return best;
}

pub fn line(from: f32, wide: f32) f32 {
    return @exp(-square(from / wide));
}

fn square(a: f32) f32 {
    return a * a;
}

/// Pushes what stands out of `hands` into the points of `s`.
pub fn shape(s: surface.Surface, hands: *const [2]Hand) void {
    for (s.points, s.normals) |*p, n| p.* += n * splat(hands[if (p[0] > 0) 0 else 1].at(p.*, n).swell);
}

test "each finger has a nail at its end, on its back alone, and an arm further up has none" {
    var j: [21]V = undefined;
    j[0] = .{ 0.5, 1, 0 };
    // A left hand held out before him, its palm down and its thumb to his right.
    for (1..5) |k| j[k] = .{ 0.48 - 0.02 * @as(f32, @floatFromInt(k)), 1, 0.02 + 0.025 * @as(f32, @floatFromInt(k)) };
    for (1..5) |f| for (0..4) |k| {
        j[1 + 4 * f + k] = .{ 0.45 + 0.02 * @as(f32, @floatFromInt(f)), 1, 0.09 + 0.028 * @as(f32, @floatFromInt(k)) };
    };
    var h: Hand = .init(j, .{ 0.5, 1, -0.26 }, 1, 3);
    h.back = .{ 0, 1, 0 };
    for (1..5) |f| {
        const tip = j[4 + 4 * f];
        try std.testing.expect(h.at(tip + V{ 0, 0.006, -0.006 }, .{ 0, 1, 0 }).nail > 0.9);
        try std.testing.expect(h.at(tip + V{ 0, -0.006, -0.006 }, .{ 0, -1, 0 }).nail == 0);
        try std.testing.expect(h.at(j[2 + 4 * f] + V{ 0, 0.008, 0 }, .{ 0, 1, 0 }).nail == 0);
    }
    try std.testing.expectEqual(Marks{}, h.at(.{ 0.5, 1.04, -0.5 }, .{ 0, 1, 0 }));
    try std.testing.expect(h.at(.{ 0.49, 0.985, 0.05 }, .{ 0, -1, 0 }).palm > 0.9);
}
