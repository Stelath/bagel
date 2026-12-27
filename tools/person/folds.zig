//! What the head model leaves out, whose points lie 2.6 mm apart: the folds of the lids, nose, mouth and cheeks, and the bones
//! and cords that show under the skin. Each is a stroke over the face in its image, as in skin.zig, and pushes the skin in or
//! out about it by true distances. Then how much of the open each place sees.

const std = @import("std");
const vec = @import("material").space;
const model = @import("model.zig");
const surface = @import("surface.zig");
const V = vec.V;
const known_face = @import("face.zig");
const Spot = @import("skin.zig").Spot;
const smooth = vec.smooth;
const splat = vec.splat;

/// A valley `deep` at its middle and gone at twice `wide`, or a ridge below 0. The skin rises by `lip` beside it, above it as the
/// stroke goes out from the face's middle; under it the valley is `below` times as wide. All in metres. It is as deep at `age` as it says, and less before.
/// `image` is how much skin there is to a unit of the image: where skin lies folded on itself, what is within is as far off as
/// the skin between is long. `man` is the share of it that women do not have, and by a share of `varies` it differs from one to the
/// next, half as much between their sides. A face that is known has its shape already: into it are cut only those of a `way` that its
/// file knows, there, and those that `stays` says.
const Stroke = struct { path: []const Spot, wide: f32, deep: f32, lip: f32 = 0, age: f32 = 0, man: f32 = 0, ends: f32 = 0.2, below: f32 = 1, image: f32 = 0, varies: f32 = 0.3, stays: bool = false, way: ?known_face.Fold = null };
const strokes = [_]Stroke{
    // The upper lid folds in under the brow's skin, along the crease the model has there: beside it this would be a second one.
    .{ .path = &.{ .{ 0.047, 0.3620 }, .{ 0.054, 0.3525 }, .{ 0.067, 0.3478 }, .{ 0.076, 0.3462 }, .{ 0.086, 0.3480 }, .{ 0.096, 0.3551 }, .{ 0.106, 0.3640 } }, .wide = 0.0013, .deep = 0.0014, .lip = 0.0009, .below = 0.6, .ends = 0.3, .image = 0.45, .way = .crease },
    // The lower one's bulge ends in a finer fold, and the socket below in a furrow.
    .{ .path = &.{ .{ 0.050, 0.3910 }, .{ 0.070, 0.3985 }, .{ 0.090, 0.3915 }, .{ 0.102, 0.3800 } }, .wide = 0.0016, .deep = 0.00016, .ends = 0.5 },
    .{ .path = &.{ .{ 0.041, 0.3860 }, .{ 0.052, 0.4020 }, .{ 0.072, 0.4160 }, .{ 0.095, 0.4120 } }, .wide = 0.0032, .deep = 0.0008, .age = 40, .ends = 0.45 },
    // Round the wings of the nose.
    .{ .path = &.{ .{ 0.037, 0.4380 }, .{ 0.047, 0.4490 }, .{ 0.0520, 0.4630 }, .{ 0.047, 0.4760 }, .{ 0.038, 0.4840 } }, .wide = 0.0012, .deep = 0.0013, .man = 0.4, .ends = 0.4, .way = .wing },
    // From there to the mouth's corner.
    .{ .path = &.{ .{ 0.050, 0.4480 }, .{ 0.065, 0.4680 }, .{ 0.076, 0.4970 }, .{ 0.079, 0.5290 }, .{ 0.074, 0.5560 } }, .wide = 0.0042, .deep = 0.0008, .lip = 0.0009, .age = 45, .ends = 0.5 },
    // The groove from the nose to the lip, between its two ridges.
    .{ .path = &.{ .{ 0, 0.4890 }, .{ 0, 0.5000 }, .{ 0, 0.5130 } }, .wide = 0.0030, .deep = 0.0010, .ends = 0.4, .way = .groove },
    .{ .path = &.{ .{ 0.0065, 0.4890 }, .{ 0.0085, 0.5000 }, .{ 0.0105, 0.5120 } }, .wide = 0.0020, .deep = -0.0004, .ends = 0.4, .way = .ridge },
    // The lips' own edges stand up a little.
    .{ .path = &.{ .{ 0, 0.5146 }, .{ 0.0050, 0.5143 }, .{ 0.0110, 0.5130 }, .{ 0.020, 0.5145 }, .{ 0.030, 0.5168 }, .{ 0.039, 0.5215 }, .{ 0.0445, 0.5270 } }, .wide = 0.0009, .deep = 0.00006, .lip = 0.00032, .ends = 0.4, .way = .lip_up },
    .{ .path = &.{ .{ 0, 0.5425 }, .{ 0.015, 0.5423 }, .{ 0.028, 0.5405 }, .{ 0.038, 0.5365 } }, .wide = 0.0014, .deep = 0.00015, .lip = 0.0002, .ends = 0.5, .way = .lip_low },
    // The mouth's corner, and the hollow between lip and chin.
    .{ .path = &.{ .{ 0.0430, 0.5275 }, .{ 0.0480, 0.5300 }, .{ 0.0520, 0.5350 } }, .wide = 0.0026, .deep = 0.0003, .ends = 0.5, .way = .corner },
    .{ .path = &.{ .{ 0, 0.5530 }, .{ 0.018, 0.5525 }, .{ 0.036, 0.5480 } }, .wide = 0.0042, .deep = 0.0014, .ends = 0.5 },
    // Bone: the jaw's edge and angle, the cheekbone with the hollow under it, the brow's outer end and the temple behind it.
    .{ .path = &.{ .{ 0.030, 0.6120 }, .{ 0.080, 0.6030 }, .{ 0.130, 0.5820 }, .{ 0.180, 0.5530 }, .{ 0.220, 0.5220 }, .{ 0.244, 0.4850 } }, .wide = 0.0085, .deep = -0.0014, .man = 0.5, .ends = 0.3 },
    .{ .path = &.{ .{ 0.030, 0.6550 }, .{ 0.100, 0.6420 }, .{ 0.170, 0.6080 }, .{ 0.235, 0.5550 } }, .wide = 0.0110, .deep = 0.0024, .man = 0.4, .ends = 0.3 },
    .{ .path = &.{ .{ 0.085, 0.4215 }, .{ 0.125, 0.4150 }, .{ 0.165, 0.4060 }, .{ 0.215, 0.3950 } }, .wide = 0.0080, .deep = -0.0010, .ends = 0.5 },
    .{ .path = &.{ .{ 0.095, 0.4900 }, .{ 0.130, 0.4720 }, .{ 0.175, 0.4500 } }, .wide = 0.0130, .deep = 0.0017, .man = 0.5, .ends = 0.5 },
    .{ .path = &.{ .{ 0.098, 0.3180 }, .{ 0.125, 0.3230 }, .{ 0.140, 0.3400 } }, .wide = 0.0070, .deep = -0.0008, .man = 1, .ends = 0.5 },
    .{ .path = &.{ .{ 0.155, 0.3050 }, .{ 0.170, 0.3350 }, .{ 0.180, 0.3620 } }, .wide = 0.0150, .deep = 0.0010, .man = 0.5, .ends = 0.5 },
    // The forehead's: the arches over the brows, and the hollow over those.
    .{ .path = &.{ .{ 0.014, 0.3340 }, .{ 0.034, 0.3190 }, .{ 0.060, 0.3080 }, .{ 0.085, 0.3040 } }, .wide = 0.0075, .deep = -0.0024, .man = 0.6, .ends = 0.4, .varies = 0.45 },
    .{ .path = &.{ .{ 0, 0.2940 }, .{ 0.035, 0.2900 }, .{ 0.075, 0.2820 }, .{ 0.110, 0.2850 } }, .wide = 0.0080, .deep = 0.0013, .man = 0.4, .ends = 0.5, .varies = 0.5 },
    // The chin's two pads.
    .{ .path = &.{ .{ 0.014, 0.5730 }, .{ 0.024, 0.5850 }, .{ 0.026, 0.5980 } }, .wide = 0.0060, .deep = -0.0008, .man = 0.3, .ends = 0.5, .varies = 0.6 },
    // The neck's cords from behind the ears, and its cartilage.
    .{ .path = &.{ .{ 0.285, 0.5600 }, .{ 0.225, 0.6500 }, .{ 0.140, 0.7350 }, .{ 0.055, 0.8000 } }, .wide = 0.0095, .deep = -0.0023, .man = 0.5, .ends = 0.3 },
    .{ .path = &.{ .{ 0, 0.7000 }, .{ 0, 0.7220 }, .{ 0, 0.7450 } }, .wide = 0.0085, .deep = -0.0026, .man = 0.85, .ends = 0.5 },
    // The ear: the ridge inside its rim with its two arms, the groove between ridge and rim, the flap before the canal and the knob
    // across from it.
    .{ .path = &.{ .{ 0.3067, 0.4214 }, .{ 0.3119, 0.4068 }, .{ 0.3103, 0.3930 }, .{ 0.3040, 0.3797 }, .{ 0.2856, 0.3645 }, .{ 0.2742, 0.3582 } }, .wide = 0.0017, .deep = -0.0017, .ends = 0.3, .stays = true },
    .{ .path = &.{ .{ 0.3048, 0.3813 }, .{ 0.3002, 0.3658 }, .{ 0.2917, 0.3491 } }, .wide = 0.0018, .deep = -0.0013, .ends = 0.4, .stays = true },
    .{ .path = &.{ .{ 0.3173, 0.4179 }, .{ 0.3212, 0.4008 }, .{ 0.3186, 0.3865 }, .{ 0.3122, 0.3736 }, .{ 0.3043, 0.3596 } }, .wide = 0.0016, .deep = 0.0013, .ends = 0.3, .stays = true },
    .{ .path = &.{ .{ 0.2540, 0.3830 }, .{ 0.2555, 0.4053 }, .{ 0.2560, 0.4260 } }, .wide = 0.0028, .deep = -0.0019, .ends = 0.5, .stays = true },
    .{ .path = &.{ .{ 0.2895, 0.4344 }, .{ 0.2986, 0.4242 }, .{ 0.3067, 0.4131 } }, .wide = 0.0028, .deep = -0.0010, .ends = 0.5, .stays = true },
};
const steps = 24;

/// A stroke laid on one side of a face.
const Laid = struct { path: []const Spot, ends: f32, cut: bool, at: [steps + 1]V, out: [steps + 1]V, low: V, high: V };

/// Where `stroke` goes on one side of a face, or null where it does not go at all.
fn course(stroke: Stroke, known: ?*const known_face.Face, side: usize) ?[]const Spot {
    const f = known orelse return stroke.path;
    if (stroke.way) |name| if (f.way(name, side)) |w| return w;
    return if (stroke.stays) stroke.path else null;
}

/// Which quads of `s` lie nearer than `far`, metres, to a stroke that is finer than they are. `scale` is what makes the face's own
/// image of theirs.
pub fn beside(gpa: std.mem.Allocator, s: surface.Surface, scale: f32, far: f32, known: ?known_face.Face) ![]bool {
    const out = try gpa.alloc(bool, s.quads.len);
    @memset(out, false);
    // Half a metre is as wide as the image, about.
    const out_to = far / 0.54;
    for (strokes) |stroke| if (stroke.wide < 0.0018) for ([_]f32{ 1, -1 }, 0..) |side, which| {
        const path = course(stroke, if (known) |*f| f else null, which) orelse continue;
        for (0..steps) |k| {
            const a = along(path, @as(f32, @floatFromInt(k)) / steps);
            const b = along(path, @as(f32, @floatFromInt(k + 1)) / steps);
            const e = Spot{ b[0] - a[0], b[1] - a[1] };
            for (s.uvs, out) |uv, *o| {
                const x = side * (scale * 0.5 * (uv[0][0] + uv[2][0]) - 0.5) - a[0];
                const y = scale * 0.5 * (uv[0][1] + uv[2][1]) - a[1];
                if (@max(@abs(x), @abs(y)) > 0.03 + out_to) continue;
                const f = std.math.clamp((x * e[0] + y * e[1]) / (e[0] * e[0] + e[1] * e[1]), 0, 1);
                if (std.math.hypot(x - f * e[0], y - f * e[1]) < out_to) o.* = true;
            }
        }
    };
    return out;
}

/// Pushes the strokes into the points of `s`; its normals stay as they were. `seed` is whose they are, and `character` how far they
/// lie from everybody's.
pub fn fold(gpa: std.mem.Allocator, s: surface.Surface, age: f32, sex: f32, character: f32, seed: u64, known: ?known_face.Face) !void {
    const laid = try gpa.alloc([2]Laid, strokes.len);
    var random: std.Random.DefaultPrng = .init(seed);
    const luck = random.random();
    var much: [strokes.len][2]f32 = undefined;
    for (&much, strokes) |*m, stroke| {
        const own = luck.floatNorm(f32);
        // One that crosses the middle is as deep on both sides of it.
        const apart: f32 = if (stroke.path[0][0] == 0) 0 else 0.5;
        for (m) |*x| x.* = @max(0, 1 + character * stroke.varies * std.math.clamp(own + apart * luck.floatNorm(f32), -2, 2));
    }
    const pattern: u32 = @truncate(seed);
    const bossy = @max(0, 1 + 0.6 * character * std.math.clamp(luck.floatNorm(f32), -2, 2));
    for (laid, strokes) |*both, stroke| for (both, [_]f32{ 1, -1 }, 0..) |*l, side, which| {
        const goes = course(stroke, if (known) |*f| f else null, which);
        l.cut = goes != null;
        l.path = goes orelse stroke.path;
        // A drawn one ends where the fold does.
        l.ends = if (l.path.ptr == stroke.path.ptr) stroke.ends else 0.25;
        for (0..steps + 1) |k| {
            const p = along(l.path, @as(f32, @floatFromInt(k)) / steps);
            const x = on(s, .{ 0.5 + side * p[0], p[1] }) orelse return error.OffTheFace;
            l.at[k] = x.p;
            l.out[k] = x.n;
        }
        l.low = l.at[0];
        l.high = l.at[0];
        for (l.at) |p| {
            l.low = @min(l.low, p);
            l.high = @max(l.high, p);
        }
        l.low -= splat(4 * stroke.wide);
        l.high += splat(4 * stroke.wide);
    };
    const spots = try gpa.alloc(Spot, s.points.len);
    for (s.quads, s.uvs) |q, uv| for (q, uv) |i, t| {
        spots[i] = .{ @abs(t[0] - 0.5), t[1] };
    };
    for (s.points, s.normals, spots) |*p, n, spot| {
        const q = p.*;
        for (laid, strokes, much) |both, stroke, deeper| {
            var sum: f32 = 0;
            var nearest: f32 = 9;
            for (both, [_]f32{ 1, -1 }, deeper) |l, side, m| {
                if (!l.cut or @reduce(.Or, q < l.low) or @reduce(.Or, q > l.high)) continue;
                var near: f32 = 9;
                var signed: f32 = 0;
                var t: f32 = 0;
                var facing: f32 = 0;
                for (l.at[0..steps], l.at[1..], l.out[0..steps], 0..) |a, b, out, k| {
                    const e = b - a;
                    const f = std.math.clamp(vec.dot(q - a, e) / @max(vec.dot(e, e), 1e-12), 0, 1);
                    const off = q - a - e * splat(f);
                    const far = vec.length(off);
                    if (far < near) {
                        near = far;
                        signed = std.math.copysign(far, side * vec.dot(off, vec.cross(out, e)));
                        t = (@as(f32, @floatFromInt(k)) + f) / steps;
                        facing = vec.dot(out, n);
                    }
                }
                // Where the two sides meet they are one: whichever is nearer.
                if (near >= nearest) continue;
                nearest = near;
                const seen = along(l.path, t);
                const across = std.math.copysign(@max(near, stroke.image * std.math.hypot(spot[0] - seen[0], spot[1] - seen[1])), signed) / stroke.wide;
                const x = if (across < 0) across / stroke.below else across;
                // One that starts at the face's middle goes on across it.
                const begins = if (l.path[0][0] == 0) 1 else smooth(0, l.ends, t);
                const ends = smooth(1, 1 - l.ends, t);
                const by = m * begins * ends * smooth(0, 0.5, facing) * smooth(4, 3, @abs(x));
                sum = by * (stroke.lip * @exp(-(x - 1.7) * (x - 1.7) / 1.4) - stroke.deep * @exp(-x * x));
            }
            p.* += n * splat(sum * (1 - stroke.man * (1 - sex)) * if (stroke.age == 0) 1 else smooth(stroke.age - 35, stroke.age + 10, age));
        }
        // The forehead's two bosses are rounder than a stroke can be. No forehead and no chin is as even as the model's.
        const boss: f32 = if (known != null) 0 else @exp(-square((spot[0] - 0.066) / 0.030) - square((spot[1] - 0.253) / 0.026));
        const brow = smooth(0.335, 0.310, spot[1]) * smooth(0.30, 0.22, spot[0]);
        const chin = smooth(0.548, 0.562, spot[1]) * smooth(0.625, 0.605, spot[1]) * smooth(0.075, 0.045, spot[0]);
        p.* += n * splat(0.0013 * boss * bossy + character * (0.00075 * brow * vec.noise(q * splat(38), pattern +% 1) + 0.00020 * (brow + chin) * vec.noise(q * splat(95), pattern +% 2) + 0.00006 * chin * vec.noise(q * splat(210), pattern +% 3)));
    }
}

/// The edge of an upper or a lower lip on one side of a face, from its middle to the mouth's corner: in the image, as a stroke goes
/// (`Stroke.path`), and on `s`.
pub const Edge = [steps + 2]struct { spot: Spot, p: V };
pub const Lips = [2]struct { up: Edge, low: Edge };

pub fn lips(s: surface.Surface, known: ?known_face.Face) !Lips {
    var out: Lips = undefined;
    for (&out, [_]f32{ 1, -1 }, 0..) |*o, side, which| {
        var paths: [3][]const Spot = undefined;
        for (strokes) |stroke| for ([_]known_face.Fold{ .lip_up, .lip_low, .corner }, &paths) |name, *path| if (stroke.way == name) {
            path.* = course(stroke, if (known) |*f| f else null, which) orelse stroke.path;
        };
        for ([_]*Edge{ &o.up, &o.low }, paths[0..2]) |edge, path| for (edge, 0..) |*e, k| {
            e.spot = if (k > steps) along(paths[2], 0.5) else along(path, @as(f32, @floatFromInt(k)) / steps);
            e.p = (on(s, .{ 0.5 + side * e.spot[0], e.spot[1] }) orelse return error.OffTheFace).p;
        };
    }
    return out;
}

/// How far `p` of the image, whose point is `q`, lies inside the lips, metres, below 0 outside.
pub fn inLips(both: Lips, p: [2]f32, q: V) f32 {
    const l = &both[if (p[0] >= 0.5) 0 else 1];
    const a = @abs(p[0] - 0.5);
    if (a > 0.08 or @abs(p[1] - 0.53) > 0.05) return -1;
    var in: f32 = 9;
    for ([_]*const Edge{ &l.up, &l.low }, [_]f32{ 1, -1 }) |edge, down| {
        var near: f32 = 9;
        var inside = false;
        for (edge[1..], edge[0 .. edge.len - 1]) |y, x| {
            const e = y.p - x.p;
            near = @min(near, vec.length(q - x.p - e * splat(std.math.clamp(vec.dot(q - x.p, e) / @max(vec.dot(e, e), 1e-12), 0, 1))));
            if (a >= x.spot[0] and a < y.spot[0]) inside = down * (p[1] - std.math.lerp(x.spot[1], y.spot[1], (a - x.spot[0]) / (y.spot[0] - x.spot[0]))) > 0;
        }
        in = @min(in, if (inside) near else -near);
    }
    return in;
}

test "the folds about an eye leave its lids open as they were, and lips lie between their edges" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // A level face as large as its image, with a point to every 1.5 mm.
    const n = 400;
    const points = try gpa.alloc(V, (n + 1) * (n + 1));
    const normals = try gpa.alloc(V, points.len);
    @memset(normals, .{ 0, 0, 1 });
    for (points, 0..) |*p, i| p.* = .{ 0.0015 * @as(f32, @floatFromInt(i % (n + 1))) - 0.3, 0.3 - 0.0015 * @as(f32, @floatFromInt(i / (n + 1))), 0 };
    const quads = try gpa.alloc([4]u32, n * n);
    const uvs = try gpa.alloc([4][2]f32, quads.len);
    for (quads, uvs, 0..) |*q, *uv, i| {
        const a: u32 = @intCast(i / n * (n + 1) + i % n);
        q.* = .{ a, a + n + 1, a + n + 2, a + 1 };
        for (uv, q) |*t, k| t.* = .{ points[k][0] / 0.6 + 0.5, 0.5 - points[k][1] / 0.6 };
    }
    try fold(gpa, .{ .points = points, .normals = normals, .regions = &.{}, .quads = quads, .uvs = uvs }, 60, 1, 0, 1, null);
    const mouth = try lips(.{ .points = points, .normals = normals, .regions = &.{}, .quads = quads, .uvs = uvs }, null);
    for ([_]Spot{ .{ 0.5, 0.505 }, .{ 0.5, 0.520 }, .{ 0.52, 0.540 }, .{ 0.48, 0.550 }, .{ 0.56, 0.530 } }, [_]f32{ -0.0058, 0.0032, 0.0010, -0.0047, -0.0072 }) |at, far|
        try std.testing.expectApproxEqAbs(far, inLips(mouth, at, .{ 0.6 * (at[0] - 0.5), 0.6 * (0.5 - at[1]), 0 }), 0.0004);
    var deepest: f32 = 0;
    for (points) |p| {
        // The lids' edges, as the model's image has them.
        const x = (@abs(p[0]) / 0.6 - 0.0732) / 0.0224;
        const y = (0.5 - p[1] / 0.6 - 0.3715) / 0.0172;
        if (@abs(@sqrt(x * x + y * y) - 1) < 0.08) try std.testing.expect(@abs(p[2]) < 0.0003);
        if (@abs(@abs(p[0]) - 0.0456) < 0.006 and p[1] > 0.0860 and p[1] < 0.0960) deepest = @min(deepest, p[2]);
    }
    try std.testing.expect(deepest < -0.0009);
}

/// The place at `t` of the curve through all of `path` (Catmull and Rom).
fn along(path: []const Spot, t: f32) Spot {
    const x = t * @as(f32, @floatFromInt(path.len - 1));
    const i: usize = @min(@as(usize, @intFromFloat(x)), path.len - 2);
    const f = x - @as(f32, @floatFromInt(i));
    var out: Spot = undefined;
    for (&out, 0..) |*o, c| {
        const b = path[i][c];
        const d = path[i + 1][c];
        // One from the face's middle meets its other half there without a corner.
        const a = if (i > 0) path[i - 1][c] else if (path[0][0] == 0) (if (c == 0) -d else d) else 2 * b - d;
        const e = if (i + 2 < path.len) path[i + 2][c] else 2 * d - b;
        o.* = b + 0.5 * f * (d - a + f * (2 * a - 5 * b + 4 * d - e + f * (3 * (b - d) + e - a)));
    }
    return out;
}

/// Where `s` has `uv` of its image.
pub fn on(s: surface.Surface, uv: Spot) ?struct { p: V, n: V } {
    for (s.quads, s.uvs) |q, c| for (0..2) |half| {
        const k = [3]usize{ 0, half + 1, half + 2 };
        const e = Spot{ c[k[1]][0] - c[0][0], c[k[1]][1] - c[0][1] };
        const g = Spot{ c[k[2]][0] - c[0][0], c[k[2]][1] - c[0][1] };
        const d = Spot{ uv[0] - c[0][0], uv[1] - c[0][1] };
        const area = e[0] * g[1] - g[0] * e[1];
        if (area == 0) continue;
        const a = (d[0] * g[1] - g[0] * d[1]) / area;
        const b = (e[0] * d[1] - d[0] * e[1]) / area;
        if (a < -1e-3 or b < -1e-3 or a + b > 1.001) continue;
        const w = [3]f32{ 1 - a - b, a, b };
        var p: V = @splat(0);
        var n: V = @splat(0);
        for (k, w) |i, x| {
            p += s.points[q[i]] * splat(x);
            n += s.normals[q[i]] * splat(x);
        }
        return .{ .p = p, .n = vec.unit(n) };
    };
    return null;
}

/// How far a place looks about for what shuts it in; the engine finds what is further away.
const reach = 0.014;
const cell = 0.002;
const Grid = std.AutoHashMapUnmanaged([3]i32, std.ArrayList(u32));

fn cellOf(p: V) [3]i32 {
    const c: @Vector(3, i32) = @intFromFloat(@floor(p / splat(cell)));
    return c;
}

/// Finds for each point of `s` the share of the sky over it, weighed as light is, that neither `s` nor the eyes shut out.
pub fn open(gpa: std.mem.Allocator, s: *surface.Surface, eyes: [2]model.Eye) !void {
    var grid: Grid = .empty;
    for (s.quads, 0..) |q, i| {
        const a = @min(s.points[q[0]], s.points[q[1]], s.points[q[2]], s.points[q[3]]);
        const b = @max(s.points[q[0]], s.points[q[1]], s.points[q[2]], s.points[q[3]]);
        const lo = cellOf(a);
        const hi = cellOf(b);
        var z = lo[2];
        while (z <= hi[2]) : (z += 1) {
            var y = lo[1];
            while (y <= hi[1]) : (y += 1) {
                var x = lo[0];
                while (x <= hi[0]) : (x += 1) {
                    const got = try grid.getOrPut(gpa, .{ x, y, z });
                    if (!got.found_existing) got.value_ptr.* = .empty;
                    try got.value_ptr.append(gpa, @intCast(i));
                }
            }
        }
    }
    s.open = try gpa.alloc(f32, s.points.len);
    var next: std.atomic.Value(usize) = .init(0);
    var threads: [16]std.Thread = undefined;
    const cores = @min(threads.len, std.Thread.getCpuCount() catch 4);
    for (threads[0..cores]) |*t| t.* = try .spawn(.{}, look, .{ &next, s.*, &grid, eyes });
    for (threads[0..cores]) |t| t.join();
}

const rays = 64;

fn look(next: *std.atomic.Value(usize), s: surface.Surface, grid: *const Grid, eyes: [2]model.Eye) void {
    while (true) {
        const from = next.fetchAdd(256, .monotonic);
        if (from >= s.points.len) return;
        for (from..@min(from + 256, s.points.len)) |i| {
            const n = s.normals[i];
            const side = vec.unit(vec.cross(n, if (@abs(n[1]) < 0.9) V{ 0, 1, 0 } else V{ 1, 0, 0 }));
            const up = vec.cross(n, side);
            var shut: f32 = 0;
            for (0..rays) |k| {
                const r2 = (@as(f32, @floatFromInt(k)) + 0.5) / rays;
                const a = @as(f32, @floatFromInt(k)) * 2.399963;
                const way = side * splat(@sqrt(r2) * @cos(a)) + up * splat(@sqrt(r2) * @sin(a)) + n * splat(@sqrt(1 - r2));
                const far = hit(s, grid, eyes, s.points[i] + n * splat(0.00012), way);
                shut += smooth(reach, 0.25 * reach, far) / rays;
            }
            s.open[i] = 1 - shut;
        }
    }
}

/// How far `way` goes from `p` before it meets something, or `reach`.
fn hit(s: surface.Surface, grid: *const Grid, eyes: [2]model.Eye, p: V, way: V) f32 {
    var best: f32 = reach;
    for (eyes) |e| {
        const d = p - e.middle;
        const b = vec.dot(d, way);
        const c = vec.dot(d, d) - e.outside[60] * e.outside[60];
        if (c > 0 and b < 0 and b * b > c) best = @min(best, -b - @sqrt(b * b - c));
    }
    const pace = cell * 0.5;
    var last = [3]i32{ std.math.minInt(i32), 0, 0 };
    var t: f32 = 0;
    // shortcut: half a cell a step skips a cell cut at its very corner, which one ray in `rays` may miss.
    while (t < best + pace) : (t += pace) {
        const at = cellOf(p + way * splat(t));
        if (std.meta.eql(at, last)) continue;
        last = at;
        const list = grid.get(at) orelse continue;
        for (list.items) |i| {
            const q = s.quads[i];
            for (0..2) |half| best = @min(best, cut(s.points[q[0]], s.points[q[half + 1]], s.points[q[half + 2]], p, way) orelse best);
        }
    }
    return best;
}

/// Moeller and Trumbore's.
fn cut(a: V, b: V, c: V, p: V, way: V) ?f32 {
    const e = b - a;
    const f = c - a;
    const h = vec.cross(way, f);
    const det = vec.dot(e, h);
    if (@abs(det) < 1e-14) return null;
    const d = p - a;
    const u = vec.dot(d, h) / det;
    if (u < 0 or u > 1) return null;
    const g = vec.cross(d, e);
    const v = vec.dot(way, g) / det;
    if (v < 0 or u + v > 1) return null;
    const t = vec.dot(f, g) / det;
    return if (t > 0) t else null;
}

test "the foot of a wall sees half the sky, and the open floor all of it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = 0.05;
    var points = [_]V{ .{ -l, 0, 0 }, .{ -l, 0, l }, .{ l, 0, l }, .{ l, 0, 0 }, .{ l, l, 0 }, .{ -l, l, 0 }, .{ 0, 0, 0.0002 }, .{ 0, 0, 0.03 } };
    var normals: [8]V = @splat(.{ 0, 1, 0 });
    const far: model.Eye = .{ .middle = .{ 9, 9, 9 }, .outside = @splat(0.01), .iris = 0.005 };
    var s: surface.Surface = .{ .points = &points, .normals = &normals, .regions = &.{}, .quads = &.{ .{ 0, 1, 2, 3 }, .{ 0, 3, 4, 5 } }, .uvs = &.{} };
    try open(arena.allocator(), &s, .{ far, far });
    try std.testing.expect(s.open[7] == 1 and @abs(s.open[6] - 0.5) < 0.06);
    // A curve goes through its ends.
    const end = along(&.{ .{ 0.1, 0.2 }, .{ 0.2, 0.1 }, .{ 0.3, 0.4 } }, 1);
    try std.testing.expect(@abs(end[0] - 0.3) < 1e-6 and @abs(end[1] - 0.4) < 1e-6);
}

fn square(a: f32) f32 {
    return a * a;
}
