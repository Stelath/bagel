//! Paints skin: how much of its two pigments lies where, and the relief of pores, furrows and lines. Where a feature lies
//! on the face is said in the model's own image, which is the same for everybody; how large it is, in metres.

const std = @import("std");
const vec = @import("material").space;
const model = @import("model.zig");
const surface = @import("surface.zig");
const wear = @import("wear.zig");
const ink = @import("ink.zig");
const hand = @import("hand.zig");
const known_face = @import("face.zig");
const folds = @import("folds.zig");
const foot = @import("foot.zig");
const tresses = @import("tresses.zig");
const Look = @import("person.zig").Look;
const V = vec.V;
const smooth = vec.smooth;
const noise = vec.noise;
const layers = vec.layers;
const splat = vec.splat;

/// Linear colour of skin with `melanin` (0.1 very pale, 0.35 light, 0.9 olive, 1.5 brown, 2.5 dark) and `blood` (0.4 usual, 1.2 lips)
/// over pale tissue: each takes its share of every colour (Beer and Lambert's law), fitted to skins from pale to dark.
pub fn tint(melanin: f32, blood: f32) V {
    const m = @max(melanin, 0);
    const b = @max(blood, 0);
    return .{ 0.72 * @exp(-0.75 * m - 0.05 * b), 0.56 * @exp(-1.0 * m - 0.62 * b), 0.52 * @exp(-1.25 * m - 0.50 * b) };
}

/// How much more or less than most people one of a face's marks has, by whose it is: from 1 - `by` to 1 + `by`.
fn own(seed: u32, which: u32, by: f32) f32 {
    return 1 + by * (2 * vec.cells(splat(0.5), seed +% 7 *% which).id - 1);
}

fn askew(q: V) V {
    return .{ 0.36 * q[0] + 0.48 * q[1] - 0.8 * q[2], -0.8 * q[0] + 0.6 * q[1], 0.48 * q[0] + 0.64 * q[1] + 0.6 * q[2] };
}

/// The sides of the face are alike: `a` from its middle, half the image's width out, and `v` down from the top.
pub const Spot = [2]f32;

const grid: usize = 256;
pub const Zones = [grid * grid * 3]u8;

fn pigments(zones: *const Zones, uv: Spot) V {
    const x = std.math.clamp(uv[0], 0, 1) * (grid - 1);
    const y = std.math.clamp(uv[1], 0, 1) * (grid - 1);
    const i: usize = @intFromFloat(x);
    const j: usize = @intFromFloat(y);
    var sum = splat(0);
    for (0..2) |dy| for (0..2) |dx| {
        const at = 3 * (@min(j + dy, grid - 1) * grid + @min(i + dx, grid - 1));
        const w = (1 - @abs(x - @as(f32, @floatFromInt(i + dx)))) * (1 - @abs(y - @as(f32, @floatFromInt(j + dy))));
        inline for (0..3) |k| sum[k] += w * @as(f32, @floatFromInt(@as(i8, @bitCast(zones[at + k])))) / 255;
    };
    return sum;
}

test "fitted pigments are signed and interpolate at the edge of the map" {
    var z: Zones = @splat(0);
    z[z.len - 1] = @bitCast(@as(i8, -51));
    try std.testing.expectApproxEqAbs(-0.1, pigments(&z, .{ 254.5 / 255.0, 1 })[2], 1e-5);
    try std.testing.expectEqual(splat(0), pigments(&z, .{ 0, 0 }));
}

/// The middle of the pocket between an eye and the corner of its lids by the nose.
pub const pocket = Spot{ 0.0500, 0.3795 };

/// Where hair grows on the head, cut short.
const scalp = [_]Spot{
    .{ -0.1, 0.226 },  .{ 0, 0.229 },     .{ 0.05, 0.226 },  .{ 0.085, 0.217 }, .{ 0.118, 0.205 }, .{ 0.142, 0.213 }, .{ 0.156, 0.236 },
    .{ 0.178, 0.255 }, .{ 0.204, 0.272 }, .{ 0.212, 0.295 }, .{ 0.215, 0.330 }, .{ 0.216, 0.390 }, .{ 0.254, 0.394 }, .{ 0.260, 0.335 },
    .{ 0.272, 0.302 }, .{ 0.305, 0.284 }, .{ 0.338, 0.292 }, .{ 0.358, 0.325 }, .{ 0.368, 0.370 }, .{ 0.380, 0.420 }, .{ 0.42, 0.455 },
    .{ 0.49, 0.475 },  .{ 0.7, 0.475 },   .{ 0.7, -0.3 },    .{ -0.1, -0.3 },
};
/// And a beard, and the moustache.
const beard = [_]Spot{
    .{ 0.234, 0.370 }, .{ 0.226, 0.420 }, .{ 0.200, 0.462 }, .{ 0.150, 0.492 }, .{ 0.100, 0.505 }, .{ 0.072, 0.500 }, .{ 0.050, 0.488 },
    .{ 0.020, 0.492 }, .{ -0.1, 0.493 },  .{ -0.1, 0.700 },  .{ 0.080, 0.695 }, .{ 0.160, 0.665 }, .{ 0.225, 0.610 }, .{ 0.262, 0.520 },
    .{ 0.256, 0.370 },
};
/// A brow's middle line from the nose out, and how wide it is there.
const usual = [_][3]f32{ .{ 0.026, 0.3435, 0.0085 }, .{ 0.050, 0.3325, 0.0105 }, .{ 0.080, 0.3225, 0.0095 }, .{ 0.105, 0.3200, 0.0068 }, .{ 0.122, 0.3250, 0.0046 }, .{ 0.138, 0.3315, 0.0030 } };

pub const Brows = [2][]const [3]f32;
/// Those that most people have, or their own where the file of a known face has them, left and right.
pub fn brows(gpa: std.mem.Allocator, known: ?known_face.Face) !Brows {
    var out: Brows = @splat(&usual);
    if (known) |*f| for (&out, 0..) |*o, side| {
        const low = f.way(.brow_low, side) orelse continue;
        const up = f.way(.brow_up, side) orelse continue;
        const own_ = try gpa.alloc([3]f32, low.len + 1);
        for (own_[1..], low, up) |*to, a, b| to.* = .{ 0.5 * (a[0] + b[0]), 0.5 * (a[1] + b[1]), 0.5 * @abs(a[1] - b[1]) };
        // Curves are drawn where a brow is dense: single hairs begin half a centimetre further in.
        own_[0] = .{ own_[1][0] - 0.009, own_[1][1] + 0.001, own_[1][2] };
        o.* = own_;
    };
    return out;
}

/// Where `p` lies in a brow: from 0 where it begins to 1 at its end, from -1 at its upper edge to 1 at the lower, how it rises
/// outwards there, and how wide it is.
pub const InBrow = struct { t: f32, off: f32, rise: f32, half: f32 };
pub fn inBrow(brow: []const [3]f32, p: Spot) ?InBrow {
    for (brow[1..], brow[0 .. brow.len - 1]) |b, a| if (p[0] >= a[0] and p[0] < b[0]) {
        const t = (p[0] - a[0]) / (b[0] - a[0]);
        const half = std.math.lerp(a[2], b[2], t);
        const from = brow[0][0];
        return .{ .t = (p[0] - from) / (brow[brow.len - 1][0] - from), .off = (p[1] - std.math.lerp(a[1], b[1], t)) / half, .rise = -(b[1] - a[1]) / (b[0] - a[0]), .half = half };
    };
    return null;
}

/// Distance to each lid in metres, and position from the inner to the outer corner.
fn fromLid(rim: []const V, middle: f32, p: V) ?struct { far: f32, lower: f32, outward: f32 } {
    if (vec.length(p - rim[0]) > 0.05) return null;
    var in: V = rim[0];
    var out: V = in;
    for (rim) |r| {
        if (@abs(r[0] - middle) < @abs(in[0] - middle)) in = r;
        if (@abs(r[0] - middle) > @abs(out[0] - middle)) out = r;
    }
    var far: f32 = 9;
    var lower: f32 = 9;
    for (rim, 0..) |a, i| {
        const b = rim[(i + 1) % rim.len];
        const t = (a[0] - in[0]) / (out[0] - in[0]);
        const e = b - a;
        const d = vec.length(p - a - e * splat(std.math.clamp(vec.dot(p - a, e) / @max(vec.dot(e, e), 1e-12), 0, 1)));
        const up = a[1] - std.math.lerp(in[1], out[1], t);
        if (up >= 0.0002) far = @min(far, d);
        if (up <= -0.0002) lower = @min(lower, d);
    }
    return .{ .far = far, .lower = lower, .outward = (p[0] - in[0]) / (out[0] - in[0]) };
}

test "the edge of the upper lid is found, and not the lower's" {
    const rim = [_]V{ .{ 0.02, 0, 0 }, .{ 0.03, 0.005, 0 }, .{ 0.04, 0.005, 0 }, .{ 0.05, 0, 0 }, .{ 0.035, -0.005, 0 } };
    const over = fromLid(&rim, 0, .{ 0.035, 0.006, 0 }).?;
    try std.testing.expectApproxEqAbs(0.001, over.far, 1e-6);
    try std.testing.expectApproxEqAbs(0.5, over.outward, 1e-6);
    const under = fromLid(&rim, 0, .{ 0.035, -0.005, 0 }).?;
    try std.testing.expect(under.far > 0.008 and under.lower < 1e-6 and fromLid(&rim, 0, .{ 0.2, 0, 0 }) == null);
}

/// How far inside `outline` the point is, below 0 outside, in shares of the image.
fn inside(outline: []const Spot, p: Spot) f32 {
    var near: f32 = 9;
    var in = false;
    for (outline, 0..) |b, i| {
        const a = outline[(i + outline.len - 1) % outline.len];
        const e = Spot{ b[0] - a[0], b[1] - a[1] };
        const d = Spot{ p[0] - a[0], p[1] - a[1] };
        const t = std.math.clamp((d[0] * e[0] + d[1] * e[1]) / (e[0] * e[0] + e[1] * e[1]), 0, 1);
        near = @min(near, std.math.hypot(d[0] - e[0] * t, d[1] - e[1] * t));
        if ((a[1] > p[1]) != (b[1] > p[1]) and p[0] < a[0] + (p[1] - a[1]) / (b[1] - a[1]) * e[0]) in = !in;
    }
    return if (in) near else -near;
}

/// The face's image is about this many metres across where hair ends.
const image_metres = 0.6;

/// How far the edge of where hair grows strays at `q`, metres from between the eyes.
pub fn ragged(q: V, look: Look) f32 {
    const seed: u32 = @truncate(look.seed *% 7919 +% 13);
    return 0.0035 * noise(q * splat(170), seed + 3) + 0.002 * noise(q * splat(700), seed + 4);
}

/// How thickly hair grows at `uv`, 0 to 1, each kind with an edge as ragged as `wobble`, metres.
/// `shade` is how far the skin about them shows the roots of a shaved beard, which thins out over centimetres.
pub const Growth = struct { scalp: f32, beard: f32, shade: f32, brow: f32 };
/// Women's brows, `sex` 0, run out thinner.
pub fn growth(uv: Spot, wobble: f32, sex: f32, brows_: Brows) Growth {
    const p = Spot{ @abs(uv[0] - 0.5), uv[1] };
    var on: f32 = 0;
    const line = brows_[if (uv[0] > 0.5) 0 else 1];
    if (inBrow(line, p)) |b| {
        if (line.ptr == &usual) {
            const thin = std.math.lerp(std.math.lerp(1, 0.62, smooth(0.055, 0.115, p[0])), 1, sex);
            // Thickest along its middle, thin where it begins and where it ends.
            on = smooth(1.25, 0.15, @abs(b.off) / thin + wobble * 170) * smooth(0.016, 0.062, p[0]) * smooth(0.142, 0.100, p[0]);
        } else on = smooth(1.20, 0.45, @abs(b.off) + wobble * 170) * smooth(-0.02, 0.22, b.t) * smooth(1.02, 0.80, b.t);
    }
    return .{
        // No straight line, and thin to begin with.
        .scalp = smooth(-0.010, 0.026, inside(&scalp, p) * image_metres + (2.2 + 3 * smooth(0.36, 0.42, p[0])) * wobble),
        .beard = smooth(-0.004, 0.012, inside(&beard, p) * image_metres + wobble),
        .shade = smooth(-0.008, 0.024, inside(&beard, p) * image_metres + 3 * wobble),
        .brow = on,
    };
}

/// 0 where the hair is clipped to the skin, if the sides are cut to less than half, 1 above that, at `q` metres from between the eyes: evenly over seven centimetres above
/// the ears, and lower down at the nape.
pub fn faded(q: V, look: Look) f32 {
    if (look.hair.sides > 0.5) return 1;
    const from = std.math.lerp(-0.006, -0.062, smooth(-0.120, -0.175, q[2]));
    return std.math.clamp((q[1] - from) / 0.070, 0, 1);
}

/// A crease from one place of the face to another, bent through a third, `wide` and `deep` in metres.
const Line = struct { from: Spot, by: Spot, to: Spot, wide: f32, deep: f32, age: f32 };
const lines = [_]Line{
    // Across the forehead.
    .{ .from = .{ -0.005, 0.236 }, .by = .{ 0.07, 0.226 }, .to = .{ 0.135, 0.246 }, .wide = 0.0011, .deep = 0.00030, .age = 34 },
    .{ .from = .{ -0.005, 0.262 }, .by = .{ 0.07, 0.250 }, .to = .{ 0.150, 0.276 }, .wide = 0.0012, .deep = 0.00034, .age = 30 },
    .{ .from = .{ -0.005, 0.289 }, .by = .{ 0.06, 0.275 }, .to = .{ 0.125, 0.292 }, .wide = 0.0010, .deep = 0.00026, .age = 38 },
    // Between the brows.
    .{ .from = .{ 0.018, 0.316 }, .by = .{ 0.016, 0.333 }, .to = .{ 0.019, 0.350 }, .wide = 0.0010, .deep = 0.00030, .age = 34 },
    // From the eye's corner.
    .{ .from = .{ 0.107, 0.362 }, .by = .{ 0.124, 0.349 }, .to = .{ 0.146, 0.341 }, .wide = 0.0007, .deep = 0.00022, .age = 30 },
    .{ .from = .{ 0.108, 0.369 }, .by = .{ 0.127, 0.365 }, .to = .{ 0.153, 0.365 }, .wide = 0.0007, .deep = 0.00024, .age = 28 },
    .{ .from = .{ 0.106, 0.377 }, .by = .{ 0.125, 0.383 }, .to = .{ 0.148, 0.392 }, .wide = 0.0007, .deep = 0.00022, .age = 31 },
    // From the nose to the mouth's corner.
    .{ .from = .{ 0.056, 0.460 }, .by = .{ 0.073, 0.488 }, .to = .{ 0.072, 0.530 }, .wide = 0.0010, .deep = 0.00042, .age = 24 },
    .{ .from = .{ 0.056, 0.535 }, .by = .{ 0.064, 0.552 }, .to = .{ 0.062, 0.572 }, .wide = 0.0014, .deep = 0.00022, .age = 40 },
    // Round the neck.
    .{ .from = .{ -0.01, 0.742 }, .by = .{ 0.12, 0.728 }, .to = .{ 0.27, 0.690 }, .wide = 0.0012, .deep = 0.00032, .age = 20 },
    .{ .from = .{ -0.01, 0.792 }, .by = .{ 0.12, 0.782 }, .to = .{ 0.28, 0.742 }, .wide = 0.0012, .deep = 0.00028, .age = 28 },
};

/// How deep into the creases `p` lies, metres.
fn creased(p: Spot, q: V, age: f32, seed: u32) f32 {
    var sum: f32 = 0;
    const bent = Spot{ p[0], p[1] + 0.0022 * noise(q * splat(90), seed) + 0.0007 * noise(q * splat(420), seed + 1) };
    for (lines, 0..) |l, i| {
        const much = smooth(l.age - 14, l.age + 22, age);
        if (much == 0) continue;
        var best: f32 = 9;
        var at: f32 = 0;
        var last = l.from;
        for (1..13) |k| {
            const t = @as(f32, @floatFromInt(k)) / 12;
            var next: Spot = undefined;
            for (&next, l.from, l.by, l.to) |*o, a, b, c| o.* = (1 - t) * (1 - t) * a + 2 * t * (1 - t) * b + t * t * c;
            const e = Spot{ next[0] - last[0], next[1] - last[1] };
            const d = Spot{ bent[0] - last[0], bent[1] - last[1] };
            const f = std.math.clamp((d[0] * e[0] + d[1] * e[1]) / (e[0] * e[0] + e[1] * e[1]), 0, 1);
            const far = std.math.hypot(d[0] - e[0] * f, d[1] - e[1] * f);
            if (far < best) {
                best = far;
                at = t - (1 - f) / 12;
            }
            last = next;
        }
        const x = best * image_metres / l.wide;
        const fades = smooth(0, 0.2, at) * smooth(1, 0.75, at) * (0.65 + 0.5 * noise(q * splat(70), seed + 9 + @as(u32, @intCast(i))));
        sum += 0.4 * l.deep * much * @max(fades, 0) * (@exp(-x * x) - 0.1 * @exp(-(x - 2.2) * (x - 2.2)));
    }
    return sum;
}

/// How much `r` has of the model's part `name`.
pub fn of(r: model.Region, comptime name: []const u8) f32 {
    return r[
        comptime for (model.regions, 0..) |n, i| {
            if (std.mem.eql(u8, n, name)) break i;
        } else unreachable
    ];
}

fn sides(r: model.Region, comptime name: []const u8) f32 {
    return @max(of(r, "left_" ++ name), of(r, "right_" ++ name));
}

fn lips(r: model.Region) f32 {
    return @max(of(r, "upper_lip"), of(r, "lower_lip"));
}

pub fn mouth(r: model.Region) f32 {
    return @max(lips(r), of(r, "mouth_sock"));
}

pub const Painter = struct {
    look: Look,
    limbs: wear.Limbs,
    hands: ?*const [2]hand.Hand = null,
    feet: ?*const [2]foot.Foot = null,
    /// Whether the image is the head's; the rest of the body has none of the face's marks.
    head: bool,
    brows: Brows = @splat(&usual),
    /// The lids' edges in order round each eye.
    lids: []const []const V = &.{},
    lips: ?folds.Lips = null,

    pub fn at(s: Painter, x: surface.Place) surface.Texel {
        const seed: u32 = @truncate(s.look.seed *% 7919 +% 13);
        const age = s.look.age;
        const flat = x.p - s.limbs.eyes;
        // Noise lies in rows along its axes: askew to the face none of them show.
        const q = askew(flat);
        const r = x.region;
        // By the edge that the folds draw: the net's own lips end a millimetre or two outside of it.
        const in_lip = if (s.lips) |l| folds.inLips(l, x.uv, x.p) + 0.0003 * noise(q * splat(900), seed + 19) else -1;
        const lip = smooth(-0.0005, 0.0005, in_lip);
        // From where the lips end, not from halfway to it: the net is a millimetre wide there.
        const inner = smooth(0.15, 0.8, of(r, "mouth_sock"));
        const nose = of(r, "nose_region");
        const cheek = @min(sides(r, "infraorbital_region") + sides(r, "zygomatic_region") + 0.7 * sides(r, "cheek_region"), 1);
        const orbit = sides(r, "orbital_region");
        const forehead = of(r, "forehead_region");
        const chin = of(r, "chin_region");
        const ear = of(r, "ears");
        const face = Spot{ @abs(x.uv[0] - 0.5), x.uv[1] };
        const hair: Growth = if (s.head and mouth(r) < 0.5) growth(x.uv, 0.4 * ragged(flat, s.look), s.look.sex, s.brows) else .{ .scalp = 0, .beard = 0, .shade = 0, .brow = 0 };

        // Pores: open on the nose and beside it, fewer and finer to the sides, none on lips and lids.
        const soft = std.math.clamp(orbit + lip, 0, 1);
        const wing = if (s.head) @exp(-square((face[0] - 0.075) / 0.045) - square((face[1] - 0.44) / 0.045)) else 0;
        const open = std.math.clamp(0.55 + 0.55 * nose + 0.55 * wing + 0.35 * cheek + 0.25 * chin + 0.18 * forehead - 0.45 * ear, 0, 1.2) * (1 - 0.9 * soft) * s.look.skin.pores;
        const pore = vec.cells(q * splat(1.0 / 0.00082), seed + 20);
        // Single pits, few of them wide, and wider ones still beside the nose.
        const wide = 0.12 + 0.11 * open * pore.id;
        const pit = vec.cells(q * splat(1.0 / 0.0021), seed + 29);
        const large = @exp(-square(pit.near / (0.05 + 0.05 * pit.id))) * smooth(0.25, 0.9, pit.id) * std.math.clamp(nose + wing + 0.45 * cheek, 0, 1);
        const hole = @min(@exp(-square(pore.near / wide)) * (0.08 + 0.92 * square(pore.id)) + large, 1.2);
        // The net of furrows between them, drawn out across the pull of the skin.
        const pull = V{ 1, 1 + 0.9 * forehead + 0.5 * orbit, 1 };
        const net = vec.cells(askew(flat * pull) * splat(1.0 / 0.00095) + splat(0.35 * noise(q * splat(900), seed + 30)), seed + 21);
        const furrow = smooth(0.24, 0.0, net.next - net.near);
        const coarse = vec.cells(askew(flat * pull) * splat(1.0 / 0.0021) + splat(0.4 * noise(q * splat(400), seed + 31)), seed + 22);
        const fold = smooth(0.12, 0.0, coarse.next - coarse.near);
        // Each plate of the net is a dome, which mirrors the light in one bright point; some lean further than others.
        const dome = @max(1 - square(net.near / 0.6), 0) * (0.3 + 0.7 * net.id) * (1 - 0.6 * soft);
        // Beads of oil and sweat.
        const drop = vec.cells(q * splat(1.0 / 0.0015), seed + 28);
        const bead = smooth(0.20, 0.05, drop.near) * smooth(0.30, 0.40, drop.id) * s.look.skin.oil * (1 - soft) * (1 - ear);
        const bumps = noise(q * splat(420), seed + 23);
        const swell = noise(q * splat(160), seed + 24);
        // Oil fills the net on the nose, whose end shines as one.
        const dry = (1 - lip) * (1 - 0.75 * nose);
        var height: f32 = -0.00015 * open * hole - 0.000045 * dry * furrow - 0.000065 * dry * (0.5 + age / 60) * fold;
        height += 0.000065 * dome * dry + 0.00012 * bead;
        height += 0.000034 * bumps * (1 - 0.7 * soft) * (1 - 0.7 * nose) + 0.000045 * swell * (1 - 0.6 * soft) * (0.6 + 0.6 * cheek + 0.5 * chin);
        // Lips fold up and down, all along them.
        const pleat = noise(.{ flat[0] * 820, flat[1] * 120, flat[2] * 150 }, seed + 25);
        const fine_pleat = noise(.{ flat[0] * 1900, flat[1] * 260, flat[2] * 300 }, seed + 26);
        const crack = smooth(0.24, 0, @abs(pleat));
        height += lip * (-0.00013 * crack + 0.00004 * fine_pleat + 0.00007 * pleat);
        var deep: f32 = 0;
        if (s.head and ear < 0.5 and inner < 0.5) {
            deep = creased(face, flat, age, seed + 40);
            height -= deep;
            // Crepe under and beside the eyes.
            const crepe = noise(.{ flat[0] * 260, flat[1] * 1500, flat[2] * 500 }, seed + 27);
            height += 0.000022 * orbit * smooth(18, 60, age) * crepe + 0.00001 * orbit * crepe;
        }

        // Pigment.
        const cloud = layers(q * splat(28), seed + 50, 3);
        const blotch = layers(q * splat(95), seed + 51, 3);
        const fleck = noise(q * splat(270), seed + 56);
        const mottle = noise(q * splat(620), seed + 52);
        var melanin = s.look.skin.melanin;
        var blood: f32 = 0.27 * s.look.skin.blush + 0.10;
        const uneven = s.look.skin.uneven;
        // Cheeks and nose, which see the most of sun and cold, are the least even close up.
        const fine = uneven * (1 + 1.1 * @min(cheek + nose, 1));
        melanin *= 1 + uneven * (0.13 * cloud + 0.10 * blotch) + fine * (0.07 * fleck + 0.10 * mottle);
        blood *= 1 + uneven * (0.12 * cloud + 0.15 * blotch) + fine * (0.15 * fleck + 0.24 * mottle);
        // What fat and food leave in it takes blue alone: the third of its colours, and the reason why no face is of one tone.
        // Carotene, which everybody eats: blue comes back four fifths as strong as green.
        var yellow: f32 = 0.32 * s.look.skin.yellow + uneven * (0.04 * cloud + 0.04 * noise(q * splat(70), seed + 59));
        const flush = s.look.skin.blush;
        // It comes and goes in patches of a few centimetres.
        blood += flush * 0.05 * smooth(0.05, 0.8, noise(q * splat(48), seed + 58)) * (1 - orbit);
        blood += flush * 0.30 * ear;
        if (s.head) {
            // Redness has its places: the cheeks, the end of the nose and beside its wings, the chin. The brow and about the mouth are paler.
            const apple = @exp(-square((face[0] - 0.100) / 0.042) - square((face[1] - 0.440) / 0.036));
            const tip = @exp(-square(face[0] / 0.036) - square((face[1] - 0.462) / 0.030));
            const by_wing = @exp(-square((face[0] - 0.050) / 0.014) - square((face[1] - 0.476) / 0.020));
            const end = @exp(-square(face[0] / 0.045) - square((face[1] - 0.588) / 0.022));
            blood += flush * (0.22 * own(seed, 1, 0.5) * apple * (1 + 0.5 * blotch) + 0.22 * own(seed, 2, 0.5) * tip + 0.12 * nose + 0.24 * by_wing + 0.10 * end);
            // About the mouth and beside the nose it is sallow, and so is the brow.
            const sallow = own(seed, 3, 0.5) * (@exp(-square((face[0] - 0.066) / 0.028) - square((face[1] - 0.500) / 0.045)) + 0.7 * @exp(-square(face[0] / 0.06) - square((face[1] - 0.560) / 0.018)));
            blood *= 1 - 0.18 * forehead - 0.15 * @min(sallow, 1);
            yellow += 0.12 * sallow + 0.07 * own(seed, 4, 0.5) * forehead + 0.05 * ear;
            blood *= 1 - 0.5 * hair.scalp;
        }
        // Spots that come and go: red, and a few with a pale head.
        const pimple = vec.cells(q * splat(1.0 / 0.017), seed + 66);
        const sore = smooth(0.17, 0.02, pimple.near + 0.03 * fleck) * smooth(0.72, 0.80, pimple.id) * (1 - soft) * (0.35 + 0.65 * smooth(0.10, 0.02, @abs(face[0] - 0.09)));
        blood += 0.55 * uneven * sore;
        melanin += s.look.skin.melanin * (0.06 * forehead - 0.05 * chin);
        if (s.head) {
            // Thin skin under the eye and on the lid shows what flows beneath, darker.
            const under = @exp(-square((face[0] - 0.066) / 0.034) - square((face[1] - 0.397) / 0.016));
            const tired = own(seed, 5, 0.6);
            blood -= 0.12 * under * (1 - 0.6 * orbit);
            blood += 0.05 * orbit;
            melanin += tired * (0.03 + 0.06 * s.look.skin.melanin) * under * (0.6 + age / 80) + (0.05 + 0.10 * s.look.skin.melanin) * orbit;
            // The upper lid's own skin, between its fold and the lashes.
            const lid = @exp(-square((face[0] - 0.066) / 0.036) - square((face[1] - 0.361) / 0.010));
            melanin += (0.20 + 0.45 * s.look.skin.melanin) * lid;
            const nostril = @exp(-square((face[0] - 0.026) / 0.013) - square((face[1] - 0.482) / 0.007));
            blood += 0.30 * nostril;
        }
        // Small veins on the nose and beside it.
        const vein = smooth(0.10, 0.0, @abs(noise(q * splat(260), seed + 53))) * smooth(0.1, 0.7, noise(q * splat(110), seed + 54));
        blood += 0.16 * vein * flush * (nose + 0.6 * wing) * smooth(20, 55, age);
        blood += 0.10 * hole * open;
        // Those of the nose are filled, and dark.
        const plug = nose * smooth(0.36, 0.44, face[1]) * smooth(0.55, 0.80, pore.id) * @exp(-square(pore.near / 0.17));
        melanin += (0.04 + 0.08 * s.look.skin.melanin) * hole * open + 0.03 * furrow + 0.15 * plug;
        // Freckles, sun spots and a few moles.
        const sun = std.math.clamp(0.25 + cheek + 0.9 * nose + 0.6 * forehead, 0, 1) * (1 - soft);
        const freckle = vec.cells(q * splat(1.0 / 0.0036) + splat(0.3 * noise(q * splat(800), seed + 60)), seed + 61);
        melanin += 0.42 * s.look.skin.freckles * sun * smooth(0.42 * freckle.id + 0.05, 0.10 * freckle.id, freckle.near) * smooth(1 - s.look.skin.freckles, 1.15 - s.look.skin.freckles, freckle.id + 0.3 * blotch);
        const spot = vec.cells(q * splat(1.0 / 0.012), seed + 62);
        melanin += 0.20 * smooth(25, 75, age) * sun * smooth(0.30, 0.05, spot.near + 0.08 * blotch) * smooth(0.55, 0.9, spot.id);
        const mole = vec.cells(q * splat(1.0 / 0.034) + splat(0.008 * noise(q * splat(900), seed + 63)), seed + 64);
        const on_mole = smooth(0.036 + 0.03 * mole.id, 0.02, mole.near) * smooth(0.86, 0.88, mole.id) * (1 - lip);
        melanin += 1.3 * on_mole;
        height += 0.0002 * on_mole + 0.00022 * uneven * sore;
        // Lips.
        const pale = noise(q * splat(300), seed + 55);
        // Their colour ends less sharply than their shape: from a tenth to nine tenths of it is two millimetres. The upper one is a little
        // darker and less red.
        const red = smooth(-0.0017, 0.0017, in_lip);
        const upper = of(r, "upper_lip");
        blood = std.math.lerp(blood, (if (s.head) std.math.lerp(1.10, 0.98, s.look.sex) * own(seed, 6, 0.2) * s.look.skin.lips else 0.92) + 0.45 * pale + 0.15 * fine_pleat - 0.12 * upper, red);
        yellow *= 1 - 0.5 * red;
        melanin = std.math.lerp(melanin, std.math.lerp(0.26, 0.31, s.look.sex) + 0.65 * s.look.skin.melanin + 0.14 * upper, red);
        // Palms are paler and redder than the rest, and a nail shows the blood beneath it.
        const left: usize = if (x.p[0] > 0) 0 else 1;
        const marks: hand.Marks = if (s.head) .{} else if (x.p[1] < 0.2) (if (s.feet) |f| f[left].at(x.p, x.n) else .{}) else if (s.hands) |h| h[left].at(x.p, x.n) else .{};
        melanin *= (1 - 0.72 * marks.palm) * (1 + 0.35 * @min(marks.knuckle, 1)) * (1 - 0.55 * marks.nail);
        blood += 0.16 * marks.palm + 0.10 * @min(marks.knuckle, 1) + 0.22 * marks.nail * (1 - marks.white);
        height = std.math.lerp(height, 0.00012, marks.nail) - marks.crease;
        // Lids' rims are bare, wet and red, and so are the pocket between the eye and its corner, and the nose and mouth inside.
        const by_nose = if (s.head) std.math.hypot((face[0] - pocket[0]) / 0.0050, (face[1] - pocket[1]) / 0.0042) else 9;
        const rim = if (s.head) @max(smooth(0.05, 0.3, of(r, "eye_sockets")), 0.4 * smooth(1.1, 0.75, by_nose)) else 0;
        const holes = if (s.head) smooth(0.075, 0.06, face[0]) * smooth(0.42, 0.44, face[1]) * smooth(0.57, 0.55, face[1]) else 0;
        const within = @max(inner, smooth(0.60, 0.35, x.open) * holes);
        blood = std.math.lerp(blood, 1.0, 0.7 * rim);
        blood = std.math.lerp(blood, 2.2, within);
        if (s.head) if (s.look.skin.zones) |z| {
            const offset = pigments(z, x.uv);
            melanin += offset[0];
            blood += offset[1];
            yellow = @max(0, yellow + offset[2]);
        };

        var color = tint(melanin, blood) * V{ 1, @exp(-0.05 * yellow), @exp(-0.60 * yellow) };
        if (s.head) {
            // Veins under thin skin turn it blue: below the eye and at the temple.
            const thin = 0.42 * @exp(-square((face[0] - 0.062) / 0.030) - square((face[1] - 0.398) / 0.014)) + 0.45 * @exp(-square((face[0] - 0.158) / 0.026) - square((face[1] - 0.330) / 0.034)) + 0.1 * orbit;
            color *= vec.mix(splat(1), .{ 0.86, 0.94, 1.0 }, @min(thin, 1));
        }
        color *= vec.mix(splat(1), .{ 0.80, 0.90, 0.95 }, 0.8 * marks.vein);
        color = vec.mix(color, .{ 0.62, 0.54, 0.44 }, 0.7 * marks.white);
        color *= splat((1 - 0.30 * smooth(0, 0.0004, marks.crease)) * (1 - 0.7 * marks.shade));
        // It lies under the skin, whose own colour it keeps a little of.
        if (!s.head and s.look.skin.ink > 0) color = vec.mix(color, color * V{ 0.085, 0.105, 0.125 }, 0.92 * s.look.skin.ink * ink.at(s.limbs, x.p, seed));
        // A shaved beard shows blue-grey through the skin; under hair the scalp lies dark.
        const root = vec.cells(q * splat(1.0 / 0.0012), seed + 70);
        const dots = smooth(0.30, 0.12, root.near) * (0.3 + 0.7 * root.id);
        const shaved = hair.beard * (1 - lip) * s.look.hair.beard;
        const of_hair = s.look.hair.tint();
        // The lips meet in a dark line, and the nostrils are black: light that gets in there does not come back.
        color *= splat(1 - @max(0.8 * smooth(0.3, 0.8, inner), 0.55 * smooth(0.68, 0.38, x.open) * holes));
        // Pores and furrows are deeper than they are wide, and hold some of the light.
        color *= splat(1 - (1 - lip) * (0.22 * hole * open + 0.10 * furrow + 0.10 * fold) * (1 - 0.5 * soft));
        // Moister than skin, so less light comes back, least where they meet and in their lines.
        color *= splat((1 - 0.34 * red) * (1 - red * (0.25 * smooth(0.95, 0.60, x.open) + 0.14 * crack)));
        color = vec.mix(color, color * V{ 0.58, 0.64, 0.70 }, 0.45 * hair.shade * (1 - lip) * s.look.hair.beard);
        color = vec.mix(color, of_hair * splat(0.8) + color * splat(0.12), 0.85 * shaved * dots);
        // Between hairs, which are finer than shadows are, little light reaches it.
        const falls = s.look.hair.groom != null or s.look.hair.length >= tresses.least;
        const kept = if (falls) 0.70 + 0.30 * smooth(0.0002, 0.0014, @abs(tresses.parted(flat, s.look) + 0.0006 * noise(q * splat(800), seed + 71)) + 0.01 * (1 - tresses.onTop(flat))) else faded(flat, s.look);
        const clipped = if (falls) 0 else hair.scalp * (1 - kept);
        color = vec.mix(color, color * V{ 0.70, 0.74, 0.78 }, 0.6 * clipped);
        color = vec.mix(color, of_hair * splat(0.8) + color * splat(0.12), 0.7 * clipped * dots);
        // Along a parting it is the roots that show, side by side, and a scalp paler than a face.
        var roots = s.look.hair;
        if (falls) {
            roots.melanin *= 1 + 0.45 * roots.roots;
            roots.melanin *= 1 + 0.7 * noise(.{ flat[0] * 150, flat[1] * 150, flat[2] * 2600 }, seed + 72);
            roots.red *= 0.5;
        }
        const under = if (roots.groom != null) 0 else 0.95 * (if (falls) smooth(0.25, 0.70, hair.scalp) else hair.scalp * hair.scalp);
        color = vec.mix(color, roots.tint() * splat(0.7) + color * splat(0.06), under * kept);
        // Where the head's hair begins, hairs hide it, and keep as much light again from what lies between them.
        const cover = if (roots.groom != null and s.head) roots.tint() else of_hair;
        color = vec.mix(color, color * splat(0.12) + cover * splat(0.3), 1 - @exp(-2.1 * x.hairs));
        // Brows shade the skin between strands. Their mean projected area includes taper and tilt.
        color *= splat(@exp(-0.72 * s.look.hair.brows * hair.brow));
        // The corner's edges lie in each other's shade.
        color *= splat(1 - 0.4 * @exp(-square((by_nose - 1.05) / 0.22)));
        // Lashes stand close along the upper lid's edge, a dark line from any further off, and shade the lid over it.
        for (s.lids) |rim_| if (fromLid(rim_, s.limbs.eyes[0], x.p)) |l| {
            const lined = s.look.eyes.lined;
            // Fade both rows and their painted shadow where the lids meet.
            const taper = smooth(1, 0.72, l.outward);
            const below = (0.14 + 0.55 * lined) * smooth(0, 0.28, l.outward) * taper * @exp(-square((l.lower - 0.0008) / 0.0037));
            color = vec.mix(color, color * V{ 0.48, 0.34, 0.33 }, below);
            const rooted = smooth(-0.02, 0.15, l.outward) * taper * std.math.lerp(std.math.lerp(1, 0.6, s.look.sex), 1, lined);
            color *= vec.mix(splat(1), .{ 0.36, 0.31, 0.29 }, (0.6 + 0.4 * lined) * rooted * @exp(-square(l.far / 0.0048)));
            const width = 0.00045 + 0.00095 * lined * smooth(0.05, 0.52, l.outward) * smooth(0.88, 0.56, l.outward);
            color = vec.mix(color, .{ 0.014, 0.009, 0.007 }, @min(1.6 * rooted * @exp(-square(l.far / width)), 0.95));
        };
        height += 0.00002 * shaved * dots;

        // Oil lies on the forehead's middle and the nose; the furrows break the shine.
        const oil = s.look.skin.oil * std.math.clamp(0.15 + 0.75 * nose + 0.55 * forehead * smooth(0.14, 0.02, face[0]) + 0.3 * chin + 0.2 * wing, 0, 1);
        const patch = noise(q * splat(130), seed + 57);
        var roughness = 0.40 - 0.14 * oil + 0.05 * patch + 0.045 * fleck + 0.05 * mottle + 0.10 * furrow + 0.16 * hole * open + 0.03 * cheek * (1 - oil);
        roughness += 0.10 * (@mod(net.id * 17.3, 1) - 0.5);
        roughness = std.math.lerp(roughness, 0.23, 0.65 * bead);
        roughness = dryRoughness(roughness);
        roughness = std.math.lerp(roughness, 0.415 + 0.07 * fine_pleat + 0.14 * crack, lip);
        roughness = std.math.lerp(roughness, 0.25, @max(inner, rim));
        roughness = std.math.lerp(roughness, 0.9, hair.scalp * kept);
        roughness = std.math.lerp(roughness, 0.27, marks.nail);
        if (s.look.skin.wet > 0) {
            const on = water(q, seed, s.look.skin.wet * (1 - @max(rim, inner)));
            height = height * (1 - 0.75 * on.film) + on.high;
            color *= splat(1 - 0.12 * s.look.skin.wet) * vec.mix(splat(1), .{ 1, 0.95, 0.92 }, s.look.skin.wet);
            roughness = std.math.lerp(roughness, on.rough, on.much);
        }
        // How thin it is, for the sun behind it: ears and the wings of the nose.
        const wings = if (s.head) @exp(-square((face[0] - 0.044) / 0.014) - square((face[1] - 0.462) / 0.018)) else 0;
        // The upper lid's fold is shut only while the eye is open: what is drawn out loses its shade (people.slang), but not all of it.
        const lid = if (s.head) @min(1.5 * orbit, 1) * smooth(0.375, 0.365, face[1]) else 0;
        // Nor does the wet edge between the lips see any light.
        const shut = @max((1 - x.open) * (1 - 0.25 * lid), 0.95 * smooth(0.1, 0.5, inner));
        return .{ .color = color, .height = height, .roughness = roughness, .mask = std.math.clamp(ear * (0.75 + 0.35 * noise(q * splat(110), seed + 65)) + 0.55 * wings, 0, 1), .shut = shut };
    }
};

// Account for scattering within a pore in GGX alpha, before the wet surfaces override it.
fn dryRoughness(roughness: f32) f32 {
    return @sqrt(square(@max(roughness, 0)) + square(0.27));
}

test "dry skin keeps a broad reflection even where oily" {
    const nose = dryRoughness(0.32);
    const cheek = dryRoughness(0.42);
    try std.testing.expect(nose < cheek and dryRoughness(-0.1) == dryRoughness(0));
    try std.testing.expectApproxEqAbs(0.175, square(nose), 0.001);
    try std.testing.expectApproxEqAbs(0.25, square(cheek), 0.001);
}

/// Water on skin at `q`: how much of what lies under it a film fills, how `high` drops stand on that, metres, and how `rough` its
/// top is where there is any, `much`.
const Water = struct { film: f32, high: f32, rough: f32, much: f32 };
fn water(q: V, seed: u32, wet: f32) Water {
    // It runs off in patches, and what is left draws together into drops, small ones between the large.
    const lies = layers(q * splat(45), seed + 80, 3) + 0.35 * noise(q * splat(420), seed + 81);
    const film = smooth(0.12, -0.08, lies - 0.5 * wet + 0.4);
    var high: f32 = 0;
    for ([_]struct { across: f32, share: f32 }{ .{ .across = 0.0064, .share = 0.10 }, .{ .across = 0.0036, .share = 0.35 }, .{ .across = 0.0020, .share = 0.60 } }, 0..) |size, i| {
        const n: u32 = @intCast(i);
        // No drop on skin is round.
        const bent = q * splat(1 / size.across) + V{ noise(q * splat(0.9 / size.across), seed + 90 + n), noise(q * splat(0.9 / size.across), seed + 93 + n), noise(q * splat(0.9 / size.across), seed + 96 + n) } * splat(0.22);
        const drop = vec.cells(bent, seed + 82 + n);
        if (drop.id > size.share * wet) continue;
        const wide = 0.16 + 0.17 * @mod(drop.id * 97.3, 1);
        high = @max(high, 0.20 * wide * size.across * @max(1 - square(drop.near / wide), 0));
    }
    high *= 1 - 0.8 * film;
    const drop = smooth(0, 0.00005, high);
    return .{ .film = @max(film, drop), .high = high, .rough = std.math.lerp(std.math.lerp(0.26, 0.11, film), 0.06, drop), .much = wet * @max(0.55, film, drop) };
}

fn square(a: f32) f32 {
    return a * a;
}

test "water stands on wet skin in drops no higher than they are wide, and none on dry" {
    var high: f32 = 0;
    var bare: usize = 0;
    for (0..40000) |i| {
        const q = V{ 0.0003 * @as(f32, @floatFromInt(i % 200)), 0.0003 * @as(f32, @floatFromInt(i / 200)), 0.01 };
        const on = water(q, 7, 0.8);
        high = @max(high, on.high);
        if (on.high == 0) bare += 1;
        try std.testing.expect(on.film >= 0 and on.film <= 1 and on.high >= 0 and on.high < 0.001);
        try std.testing.expectEqual(0, water(q, 7, 0).high);
    }
    try std.testing.expect(high > 0.0001 and bare > 20000 and bare < 39000);
}

test "hair grows on both sides alike, on the crown and not on the face" {
    try std.testing.expect(growth(.{ 0.5, 0.1 }, 0, 1, @splat(&usual)).scalp == 1 and growth(.{ 0.05, 0.2 }, 0, 1, @splat(&usual)).scalp == 1);
    try std.testing.expect(growth(.{ 0.5, 0.3 }, 0, 1, @splat(&usual)).scalp == 0 and growth(.{ 0.6, 0.45 }, 0, 1, @splat(&usual)).scalp == 0);
    try std.testing.expect(growth(.{ 0.5, 0.6 }, 0, 1, @splat(&usual)).beard == 1 and growth(.{ 0.5, 0.45 }, 0, 1, @splat(&usual)).beard == 0);
    try std.testing.expect(growth(.{ 0.58, 0.3225 }, 0, 1, @splat(&usual)).brow == 1 and growth(.{ 0.42, 0.3225 }, 0, 1, @splat(&usual)).brow == 1);
    try std.testing.expect(growth(.{ 0.615, 0.3265 }, 0, 0, @splat(&usual)).brow < growth(.{ 0.615, 0.3265 }, 0, 1, @splat(&usual)).brow);
    // More of a pigment never makes any colour lighter.
    for (0..20) |i| {
        const m = @as(f32, @floatFromInt(i)) * 0.15;
        try std.testing.expect(@reduce(.And, tint(m, 0.4) > tint(m + 0.1, 0.4)) and @reduce(.And, tint(m, 0.4) > tint(m, 0.6)));
    }
}
