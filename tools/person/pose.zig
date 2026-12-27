//! Puts a person into a pose: hips, feet and fists go where they are told, and the joints between follow. The model stands, and
//! every joint's turn is away from that.

const std = @import("std");
const vec = @import("material").space;
const model = @import("model.zig");
const V = vec.V;
const splat = vec.splat;
const unit = vec.unit;
const dot = vec.dot;
const cross = vec.cross;

/// Places in metres from the ground under him as he would stand: x to his left, y up, z ahead. Pairs are left, then right.
pub const Pose = struct {
    /// Where the middle of his hips is.
    /// As the model stands, unless given.
    hips: ?[3]f32 = null,
    /// Degrees his arms are let down to his sides where his hands are told nothing.
    drop: f32 = 0,
    /// Degrees his hips tip ahead, or back below 0, and how much further his back bends from there to the shoulders.
    lean: f32 = 0,
    bend: f32 = 0,
    /// Degrees his back leans over to his left from there to the shoulders, and turns to his left.
    aside: f32 = 0,
    twist: f32 = 0,
    /// Degrees his face looks down from level, or the way it looks, and degrees it tips to his left shoulder.
    nod: f32 = 0,
    face: ?[3]f32 = null,
    tilt: f32 = 0,
    /// Where the middle of his eyes is to be: his hips go where that takes them.
    eyes: ?[3]f32 = null,
    /// One that is null hangs or stands as the model has it.
    hands: [2]?Hand = @splat(null),
    feet: [2]?Foot = @splat(null),

    /// A fist round a bar, or an open hand.
    pub const Hand = struct {
        /// The middle of the bar where it is held, or an open hand's wrist; and the way from his thumb to his little finger.
        at: [3]f32,
        along: [3]f32,
        /// Of the bar.
        radius: f32 = 0,
        open: ?Open = null,
        /// A place his elbow is towards.
        elbow: [3]f32,
        /// Degrees the back of his hand tips up from the way his forearm comes.
        lift: f32 = 15,

        /// The way it points, how far its fingers bend, 0 straight and 1 as when it hangs, and how far they stand apart, 0 to 1.
        pub const Open = struct { ahead: [3]f32, bend: f32 = 0.35, apart: f32 = 0.6 };
    };
    pub const Foot = struct {
        /// The ankle; a place his knee is towards; and the way his toes point.
        at: [3]f32,
        knee: [3]f32,
        toes: [3]f32 = .{ 0, 0, 1 },
    };
};

/// Where a point near a bone goes, as rows: a turn and then a shift. The skin mixes those of the bones about it.
pub const Move = [12]f32;

pub fn moved(m: Move, p: V) V {
    return turned(m, p) + V{ m[3], m[7], m[11] };
}
pub fn turned(m: Move, n: V) V {
    return .{ m[0] * n[0] + m[1] * n[1] + m[2] * n[2], m[4] * n[0] + m[5] * n[1] + m[6] * n[2], m[8] * n[0] + m[9] * n[1] + m[10] * n[2] };
}

/// A turn, by its columns.
const Turn = [3]V;
const still: Turn = .{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } };

fn on(t: Turn, v: V) V {
    return t[0] * splat(v[0]) + t[1] * splat(v[1]) + t[2] * splat(v[2]);
}
fn after(t: Turn, first: Turn) Turn {
    return .{ on(t, first[0]), on(t, first[1]), on(t, first[2]) };
}
fn back(t: Turn) Turn {
    return .{ .{ t[0][0], t[1][0], t[2][0] }, .{ t[0][1], t[1][1], t[2][1] }, .{ t[0][2], t[1][2], t[2][2] } };
}
fn about(axis: V, degrees: f32) Turn {
    const a = unit(axis);
    const s = @sin(std.math.degreesToRadians(degrees));
    const c = @cos(std.math.degreesToRadians(degrees));
    var out: Turn = undefined;
    for (&out, still) |*o, e| o.* = e * splat(c) + cross(a, e) * splat(s) + a * splat(dot(a, e) * (1 - c));
    return out;
}
/// The least turn that takes the way `a` to `b`.
fn between(a: V, b: V) Turn {
    const axis = cross(unit(a), unit(b));
    return if (vec.length(axis) < 1e-6) still else about(axis, std.math.radiansToDegrees(std.math.atan2(vec.length(axis), dot(unit(a), unit(b)))));
}
/// The one that takes the way `a`, and `b` as near as can be, to `to_a` and `to_b`.
fn carrying(a: V, b: V, to_a: V, to_b: V) Turn {
    return after(square(to_a, to_b), back(square(a, b)));
}
fn square(a: V, b: V) Turn {
    const x = unit(a);
    const y = unit(b - x * splat(dot(b, x)));
    return .{ x, y, cross(x, y) };
}
/// The turn that lies in the middle between two.
fn halfway(a: Turn, b: Turn) Turn {
    const d = after(b, back(a));
    const axis = V{ d[1][2] - d[2][1], d[2][0] - d[0][2], d[0][1] - d[1][0] };
    return if (vec.length(axis) < 1e-6) a else after(about(axis, 0.5 * std.math.radiansToDegrees(std.math.atan2(vec.length(axis), d[0][0] + d[1][1] + d[2][2] - 1))), a);
}
/// Degrees `t` turns about `axis`, whatever else it does.
fn twist(t: Turn, axis: V) f32 {
    const v = V{ t[1][2] - t[2][1], t[2][0] - t[0][2], t[0][1] - t[1][0] };
    const w = 1 + t[0][0] + t[1][1] + t[2][2];
    return 2 * std.math.radiansToDegrees(std.math.atan2(dot(v, unit(axis)), w));
}

const joints = 64;
// The model's own numbers for its joints; those of an arm and a leg follow on each other.
const hips = 0;
const spine = 1;
const neck = 4;
pub const head = 5;
const arms = [2]usize{ 32, 8 };
const legs = [2]usize{ 60, 56 };

pub const Skeleton = struct {
    rest: [joints]V,
    parents: []const i32,
    turns: [joints]Turn = @splat(still),
    places: [joints]V = undefined,

    /// `rest` as he stands, on a ground that lies `floor` high.
    pub fn read(body: model.Npz, rest: []const V, floor: f32) !Skeleton {
        var s: Skeleton = .{ .rest = undefined, .parents = try body.array(i32, "joint_parent_indices") };
        if (s.parents.len != joints or rest.len != joints) return error.BadSkeleton;
        for (&s.rest, rest) |*j, r| j.* = r - V{ 0, floor, 0 };
        return s;
    }

    /// As the model stands.
    pub fn standing(s: Skeleton) Skeleton {
        var out = s;
        out.places = s.rest;
        return out;
    }

    /// Where a point that goes with joint `j` alone lies.
    pub fn carried(s: Skeleton, j: usize, p: V) V {
        return s.places[j] + on(s.turns[j], p - s.rest[j]);
    }

    /// Each hand as it stands: its wrist, then four joints for the thumb and each finger to its tip.
    pub fn hands(s: Skeleton) [2][21]V {
        return .{ s.rest[arms[0] + 3 ..][0..21].*, s.rest[arms[1] + 3 ..][0..21].* };
    }
    pub fn shoulders(s: Skeleton) [2]V {
        return .{ s.rest[arms[0] + 1], s.rest[arms[1] + 1] };
    }
    pub fn elbows(s: Skeleton) [2]V {
        return .{ s.rest[arms[0] + 2], s.rest[arms[1] + 2] };
    }

    /// Each foot's ankle and its ball.
    pub fn feet(s: Skeleton) [2][2]V {
        return .{ s.rest[legs[0] + 2 ..][0..2].*, s.rest[legs[1] + 2 ..][0..2].* };
    }

    /// Joint `j` turned by `t` from how it stands.
    fn set(s: *Skeleton, j: usize, t: Turn) void {
        s.turns[j] = t;
        const p = s.parents[j];
        if (p < 0) return;
        const from: usize = @intCast(p);
        s.places[j] = s.places[from] + on(s.turns[from], s.rest[j] - s.rest[from]);
    }
    fn follow(s: *Skeleton, j: usize) void {
        s.set(j, s.turns[@intCast(s.parents[j])]);
    }

    /// The hips at `at`, and all on them up to the eyes.
    fn trunk(s: *Skeleton, pose: Pose, at: V) void {
        const x = V{ 1, 0, 0 };
        s.set(hips, about(x, pose.lean));
        s.places[hips] = at;
        for (spine..spine + 3, 1..) |j, k| {
            const share = @as(f32, @floatFromInt(k)) / 3;
            s.set(j, after(about(.{ 0, 1, 0 }, pose.twist * share), after(about(.{ 0, 0, 1 }, -pose.aside * share), about(x, pose.lean + pose.bend * share))));
        }
        const looks = if (pose.face) |way| carrying(.{ 0, 0, 1 }, .{ 0, 1, 0 }, way, .{ 0, 1, 0 }) else about(x, pose.nod);
        const facing = after(looks, about(.{ 0, 0, 1 }, -pose.tilt));
        s.set(neck, halfway(s.turns[spine + 2], facing));
        for (head..head + 3) |j| s.set(j, facing);
    }

    /// Bends the arm or leg whose first joint is `a` so that its end lies at `target`, its middle joint towards `hint`; `crook` is
    /// the way it bends as it stands.
    fn reach(s: *Skeleton, a: usize, target: V, hint: V, crook: V) void {
        const upper = s.rest[a + 1] - s.rest[a];
        const lower = s.rest[a + 2] - s.rest[a + 1];
        s.follow(a);
        const root = s.places[a];
        const long = [2]f32{ vec.length(upper), vec.length(lower) };
        const far = vec.length(target - root);
        const d = @min(far, 0.998 * (long[0] + long[1]));
        if (far - d > 0.01) std.log.warn("a limb is {d:.0} mm too short for its place", .{1000 * (far - d)});
        const way = unit(target - root);
        const share = (long[0] * long[0] - long[1] * long[1] + d * d) / (2 * d);
        const aside = unit((hint - root) - way * splat(dot(hint - root, way)));
        const middle = root + way * splat(share) + aside * splat(@sqrt(@max(long[0] * long[0] - share * share, 0)));
        const end = root + way * splat(d);
        s.set(a, carrying(upper, crook, middle - root, end - middle));
        s.set(a + 1, carrying(lower, crook, end - middle, root - middle));
        s.follow(a + 2);
    }

    /// Of a hand as it stands: the way from its first knuckle to its last, and the way it points.
    fn flat(j: *const [21]V) [2]V {
        const a = unit(j[17] - j[5]);
        const way = (j[5] + j[9] + j[13] + j[17]) * splat(0.25) - j[0];
        return .{ a, unit(way - a * splat(dot(way, a))) };
    }

    /// Has the fingers of the hand at joint `h` hang a little bent, the last most and `together` as far as said, and its thumb come to them.
    fn loosen(s: *Skeleton, h: usize, much: f32, together: f32) void {
        const j = s.rest[h..][0..21];
        const a, const f = flat(j);
        const n = palm(j.*, a, f);
        const bend: f32 = if (dot(cross(a, f), n) > 0) 1 else -1;
        for (1..5) |finger| for ([_]f32{ 16, 42, 58, 58 }, 0..) |degrees, bone| {
            const by = degrees + 5 * @as(f32, @floatFromInt(finger - 1));
            // Together, too: they stand spread as the model was made.
            const way = j[2 + finger * 4] - j[1 + finger * 4];
            const fan = between(way, way - a * splat(together * dot(way, a)));
            s.set(h + 1 + finger * 4 + bone, after(s.turns[h], after(about(a, much * bend * by), fan)));
        };
        const thumb = j[4] - j[1];
        const to_them: f32 = if (dot(cross(n, thumb), f) > 0) 1 else -1;
        for (1..5) |k| s.set(h + k, after(s.turns[h], after(about(n, much * to_them * 24), about(f, much * bend * 12))));
    }

    /// Closes hand `side` round what it holds; the finger joints as if the hand itself stood still.
    fn close(s: *Skeleton, side: usize, hand: Pose.Hand, skin: f32) Fist {
        const h = arms[side] + 3;
        const j = s.rest[h..][0..21];
        // Its thumb's four joints come first, then four for each finger.
        const a, const f = flat(j);
        const mid = (j[5] + j[9] + j[13] + j[17]) * splat(0.25);
        const n = palm(j.*, a, f);
        const at = mid + f * splat(0.004) + n * splat(hand.radius + skin + 0.0135);
        const bend: f32 = if (dot(cross(a, f), n) > 0) 1 else -1;
        const Flat = struct {
            fn near(from: V, to: V, middle: V, along: V) f32 {
                const p = from - middle - along * splat(dot(from - middle, along));
                const d = (to - from) - along * splat(dot(to - from, along));
                return vec.length(p + d * splat(std.math.clamp(-dot(p, d) / dot(d, d), 0, 1)));
            }
        };
        for (1..5) |finger| {
            const k = 1 + finger * 4;
            const way = j[k + 1] - j[k];
            const fan = between(way, way - a * splat(dot(way, a)));
            var p = j[k];
            var total: f32 = 0;
            for (0..3, [_]f32{ 0.0105, 0.0095, 0.0085 }) |bone, thick| {
                const d = on(fan, j[k + bone + 1] - j[k + bone]);
                var by: f32 = 0;
                while (by < 100 and Flat.near(p, p + on(about(a, bend * (total + by)), d), at, a) > hand.radius + skin + thick) by += 1;
                total += by;
                const t = after(about(a, bend * total), fan);
                p += on(about(a, bend * total), d);
                s.turns[h + k + bone] = t;
            }
            s.turns[h + k + 3] = s.turns[h + k + 2];
        }
        // The thumb goes round the other way, beside the first finger, bent as little as will do.
        const index = dot(j[5] - at, a);
        const goals = [2]V{
            at + unit(n * splat(0.66) - f * splat(0.75)) * splat(hand.radius + skin + 0.013) + a * splat(index - 0.008),
            at + unit(n * splat(0.9) + f * splat(0.35)) * splat(hand.radius + skin + 0.0095) + a * splat(index - 0.004),
        };
        const Thumb = struct {
            fn cost(q: [6]f32, bones: *const [21]V, ways: [2]V, to: [2]V) struct { f32, [3]Turn } {
                var t: [3]Turn = undefined;
                var r = still;
                var p = bones[1];
                var sum: f32 = 0;
                for (&t, 0..) |*o, k| {
                    r = after(r, after(about(ways[0], q[2 * k]), about(ways[1], q[2 * k + 1])));
                    o.* = r;
                    p += on(r, bones[k + 2] - bones[k + 1]);
                    if (k > 0) sum += 1e4 * @as(f32, @floatFromInt(k)) * dot(p - to[k - 1], p - to[k - 1]);
                    sum += 2e-4 * (q[2 * k] * q[2 * k] + q[2 * k + 1] * q[2 * k + 1]) + if (k > 0) 1e-3 * q[2 * k + 1] * q[2 * k + 1] else 0;
                }
                return .{ sum, t };
            }
        };
        var random: std.Random.DefaultPrng = .init(1);
        const luck = random.random();
        var q: [6]f32 = @splat(0);
        var best = Thumb.cost(q, j, .{ a, f }, goals);
        var step: f32 = 25;
        for (0..9000) |i| {
            var new = q;
            const by = step * luck.float(f32);
            for (&new) |*x| x.* += by * luck.floatNorm(f32);
            const got = Thumb.cost(new, j, .{ a, f }, goals);
            if (got[0] < best[0]) {
                best = got;
                q = new;
            }
            if (i % 900 == 899) step *= 0.6;
        }
        for (best[1], h + 1..) |t, k| s.turns[k] = t;
        s.turns[h + 4] = best[1][2];
        return .{ .at = at, .along = a, .ahead = f };
    }
};
/// The way the palm of a standing hand faces, to his side; `across` runs to its little finger and `ahead` to its fingertips.
pub fn palm(hand: [21]V, across: V, ahead: V) V {
    const n = unit(cross(across, ahead));
    return if (n[0] * hand[0][0] > 0) -n else n;
}
/// In the hand as it stands: the middle of what it holds, the way that runs to the little finger, and the way the knuckles lie.
const Fist = struct { at: V, along: V, ahead: V };

/// How each of the body's points goes from standing into a pose, and the head as a whole; and the joints there.
pub const Moves = struct { points: []Move, head: Move, stands: Skeleton };
/// `glove` is how thick what his hands
/// wear is.
pub fn moves(gpa: std.mem.Allocator, body: model.Npz, standing: Skeleton, pose: Pose, glove: f32) !Moves {
    var s = standing;
    const at_hips: V = pose.hips orelse s.rest[hips];
    s.trunk(pose, at_hips);
    if (pose.eyes) |at| s.trunk(pose, at_hips + @as(V, at) - (s.places[head + 1] + s.places[head + 2]) * splat(0.5));
    for (pose.hands, arms, 0..) |held, shoulder, side| {
        s.follow(shoulder);
        const a = shoulder + 1;
        const h = shoulder + 3;
        const hand = held orelse {
            const side_of: f32 = if (side == 0) -1 else 1;
            // The collar bone gives a little, the forearm hangs forward, and the thumbs turn to the front.
            const down = pose.drop / 34;
            const in = V{ 0, 1, 0 };
            s.set(shoulder, after(about(.{ 0, 0, 1 }, 0.12 * side_of * pose.drop), s.turns[shoulder]));
            s.set(a, after(about(.{ 0, 0, 1 }, 0.88 * side_of * pose.drop), s.turns[shoulder]));
            s.set(a + 1, after(about(in, 18 * side_of * down), after(about(.{ 1, 0, 0 }, -0.5 * pose.drop), s.turns[a])));
            s.set(a + 2, after(about(in, 12 * side_of * down), s.turns[a + 1]));
            for (a + 3..shoulder + 24) |j| s.follow(j);
            if (pose.drop > 0) s.loosen(h, down, 0.7);
            continue;
        };
        const lower = s.rest[h] - s.rest[a + 1];
        const upper = s.rest[a + 1] - s.rest[a];
        const crook = lower - upper * splat(dot(lower, upper) / dot(upper, upper));
        if (hand.open) |open| {
            s.reach(a, hand.at, hand.elbow, crook);
            const across, const ahead = Skeleton.flat(s.rest[h..][0..21]);
            s.set(h, carrying(ahead, across, open.ahead, hand.along));
            s.loosen(h, open.bend, 1 - open.apart);
            continue;
        }
        const fist = s.close(side, hand, glove);
        const fingers = s.turns[h + 1 ..][0..20].*;
        const along = unit(hand.along);
        var wrist = @as(V, hand.at);
        var t: Turn = undefined;
        for (0..12) |_| {
            s.reach(a, wrist, hand.elbow, crook);
            const arm = s.places[h] - s.places[a + 1];
            t = carrying(fist.along, fist.ahead, along, arm);
            // Its palm is below: tip the knuckles up from there.
            const lift = about(along, hand.lift);
            const up = after(lift, t);
            t = if (on(up, fist.ahead)[1] > on(t, fist.ahead)[1]) up else after(back(lift), t);
            wrist = hand.at + on(t, s.rest[h] - fist.at);
        }
        s.set(h, t);
        for (fingers, h + 1..) |f, j| s.set(j, after(t, f));
    }
    for (pose.feet, legs) |stood, a| {
        const foot = stood orelse {
            for (a..a + 4) |j| s.follow(j);
            continue;
        };
        s.reach(a, foot.at, foot.knee, .{ 0, 0, -1 });
        const shin = s.turns[a + 1];
        const t = after(between(on(shin, .{ 0, 0, 1 }), foot.toes), shin);
        s.set(a + 2, t);
        s.set(a + 3, t);
    }

    // The skin hangs on more bones than there are joints: along a limb they share its twist out.
    const controls = try body.array(i32, "deformation_rig/control_joint_indices");
    const drivers = try body.array(i32, "deformation_rig/twist_driver_indices");
    const shares = try body.array(f32, "deformation_rig/twist_fractions");
    const weights = try body.array(f32, "deformation_rig/skinning_weights");
    if (drivers.len != controls.len or shares.len != controls.len or weights.len != controls.len * model.body_vertices) return error.BadSkeleton;
    const points = try gpa.alloc(Move, model.body_vertices);
    @memset(points, @splat(0));
    for (controls, drivers, shares, 0..) |control, driver, share, r| {
        const c: usize = @intCast(control);
        var t = s.turns[c];
        if (driver >= 0) {
            const d: usize = @intCast(driver);
            const axis = s.rest[c + 1] - s.rest[c];
            const from = s.turns[if (d == c) @as(usize, @intCast(s.parents[c])) else c];
            const by = twist(after(back(from), s.turns[d]), axis);
            t = after(t, about(axis, by * if (d == c) share - 1 else share));
        }
        const m = asMove(t, s.places[c] - on(t, s.rest[c]));
        for (points, weights[r * model.body_vertices ..][0..model.body_vertices]) |*p, w| if (w > 0) for (p, m) |*to, v| {
            to.* += w * v;
        };
    }
    return .{ .points = points, .head = asMove(s.turns[head], s.places[head] - on(s.turns[head], s.rest[head])), .stands = s };
}

fn asMove(t: Turn, shift: V) Move {
    return .{ t[0][0], t[1][0], t[2][0], shift[0], t[0][1], t[1][1], t[2][1], shift[1], t[0][2], t[1][2], t[2][2], shift[2] };
}

test "turns add up, and a twist is found under a swing" {
    const swing = between(.{ 0, 1, 0 }, .{ 1, 0.2, 0.3 });
    const t = after(swing, about(.{ 0, 1, 0 }, 40));
    try std.testing.expectApproxEqAbs(40, twist(t, .{ 0, 1, 0 }), 1e-3);
    for (after(t, back(t)), still) |c, e| try std.testing.expect(vec.length(c - e) < 1e-5);
    const m = asMove(t, .{ 1, 2, 3 });
    try std.testing.expect(vec.length(moved(m, .{ 0.3, 0.4, 0.5 }) - on(t, .{ 0.3, 0.4, 0.5 }) - V{ 1, 2, 3 }) < 1e-5);
}

test "his eyes come where they are told, and his neck turns half as far as his head" {
    var s: Skeleton = .{ .rest = undefined, .parents = &.{ -1, 0, 1, 2, 3, 4, 5, 5 } };
    for (s.rest[0..6], 0..) |*r, i| r.* = .{ 0, @floatFromInt(i), 0 };
    s.rest[6..8].* = .{ .{ 0.03, 5.1, 0.1 }, .{ -0.03, 5.1, 0.1 } };
    const pose: Pose = .{ .lean = 20, .bend = 30, .aside = -15, .twist = 10, .face = .{ -1, -0.3, 1 }, .tilt = 5, .eyes = .{ 0.4, 3, 1 } };
    const at: V = .{ 0, 1, 0 };
    s.trunk(pose, at);
    const off = pose.eyes.? - (s.places[6] + s.places[7]) * splat(0.5);
    s.trunk(pose, at + off);
    try std.testing.expect(vec.length((s.places[6] + s.places[7]) * splat(0.5) - pose.eyes.?) < 1e-5);
    try std.testing.expect(vec.length(on(s.turns[head], .{ 0, 0, 1 }) - unit(pose.face.?)) < 1e-5);
    const first = after(s.turns[neck], back(s.turns[spine + 2]));
    const second = after(s.turns[head], back(s.turns[neck]));
    for (first, second) |a, b| try std.testing.expect(vec.length(a - b) < 1e-5);
}

test "a limb ends where it is told, keeps its length and bends to its side" {
    var s: Skeleton = .{ .rest = @splat(@splat(0)), .parents = &.{ -1, 0, 1, 2 } };
    s.rest[1..4].* = .{ .{ 0, 1, 0 }, .{ 0.02, 0.6, 0 }, .{ 0.02, 0.2, 0.01 } };
    s.places[0] = @splat(0);
    s.reach(1, .{ 0.1, 0.5, 0.4 }, .{ 0, 1, 1 }, .{ 0, 0, -1 });
    try std.testing.expect(vec.length(s.places[3] - V{ 0.1, 0.5, 0.4 }) < 1e-4);
    try std.testing.expectApproxEqAbs(vec.length(s.rest[2] - s.rest[1]), vec.length(s.places[2] - s.places[1]), 1e-5);
    try std.testing.expect(s.places[2][2] > 0.2);
}
