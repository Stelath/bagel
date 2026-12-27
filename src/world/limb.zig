//! Turns the arm of somebody made by tools/person as the game runs, so that it points where the game says: for a hand that trails
//! in the water, holds on or waves. What else he does stays as his stance has it.

const std = @import("std");
const math = @import("../math/math.zig");
const bend = @import("../render/bend.zig");
const rigged = @import("baked").rigged;
const V = math.Vec3;
const Move = bend.Move;
/// By columns: where it takes x, y and z.
const Turn = [3]V;

/// The ways his upper arm, forearm and open hand point, in the space of his mesh. They keep their lengths, so ways are all it takes.
pub const Arm = struct {
    upper: V,
    lower: V,
    hand: V,
    /// About the way his forearm bends at the elbow, for where the arm is nearly straight.
    bends: V,
    /// About the way from his little finger to his thumb.
    thumb: V,
};

/// `side` is 0 for his left arm and 1 for his right.
pub fn pointArm(rig: *const rigged.Header, stance: *bend.Stance, side: u1, to: Arm) void {
    // The collar bone, then shoulder, elbow, wrist and four for each finger.
    const first: usize = @backingInt(if (side == 0) rigged.Bone.left_arm else .right_arm);
    const j = rig.joint[first..][0..24];
    const at = struct {
        fn at(joint: rigged.Joint) V {
            return joint.place;
        }
    }.at;
    const upper = at(j[2]) - at(j[1]);
    const lower = at(j[3]) - at(j[2]);
    // As he stands an arm is a little bent, and his shoulder has taken that along to where he was baked.
    const stands = unturned(j[2].turn, lower) - math.normalize(unturned(j[1].turn, upper)) * splat(math.dot(unturned(j[2].turn, lower), math.normalize(unturned(j[1].turn, upper))));
    const shoulder = carrying(upper, turned(j[1].turn, stands), to.upper, to.bends);
    const wrist = carrying(at(j[12]) - at(j[3]), at(j[8]) - at(j[20]), to.hand, to.thumb);
    // The forearm goes half the way from how the one is turned to how the other is.
    const way = math.normalize(to.lower);
    const x = across(way);
    const a = level(apply(shoulder, across(math.normalize(lower))), way);
    const b = level(apply(wrist, across(math.normalize(lower))), way);
    const from = std.math.atan2(math.dot(a, math.cross(way, x)), math.dot(a, x));
    var by = std.math.atan2(math.dot(b, math.cross(way, x)), math.dot(b, x)) - from;
    by -= std.math.tau * @round(by / std.math.tau);
    const half = math.rotate(math.axisAngle(way, from + 0.5 * by), x);
    const elbow = carrying(lower, across(math.normalize(lower)), way, half);

    const s = about(shoulder, at(j[1]), moved(stance.joints[first], at(j[1])));
    const e = about(elbow, at(j[2]), moved(s, at(j[2])));
    const w = about(wrist, at(j[3]), moved(e, at(j[3])));
    stance.joints[first + 1] = s;
    stance.joints[first + 2] = e;
    for (stance.joints[first + 3 ..][0..21]) |*m| m.* = w;
}

fn splat(x: f32) V {
    return @splat(x);
}
/// Some way across `v`, which is one long.
fn across(v: V) V {
    return level(if (@abs(v[1]) < 0.7) .{ 0, 1, 0 } else .{ 1, 0, 0 }, v);
}
fn level(v: V, on: V) V {
    return math.normalize(v - on * splat(math.dot(v, on)));
}
fn square(a: V, b: V) Turn {
    const x = math.normalize(a);
    const y = level(b, x);
    return .{ x, y, math.cross(x, y) };
}
/// Takes `a` to `to_a`, and `b` as near to `to_b` as that lets it.
fn carrying(a: V, b: V, to_a: V, to_b: V) Turn {
    const from = square(a, b);
    const to = square(to_a, to_b);
    var out: Turn = undefined;
    inline for (0..3) |c| out[c] = to[0] * splat(from[0][c]) + to[1] * splat(from[1][c]) + to[2] * splat(from[2][c]);
    return out;
}
fn apply(t: Turn, v: V) V {
    return t[0] * splat(v[0]) + t[1] * splat(v[1]) + t[2] * splat(v[2]);
}
fn about(t: Turn, place: V, now: V) Move {
    const shift = now - apply(t, place);
    return .{ t[0][0], t[1][0], t[2][0], shift[0], t[0][1], t[1][1], t[2][1], shift[1], t[0][2], t[1][2], t[2][2], shift[2] };
}
fn moved(m: Move, p: V) V {
    return .{ m[0] * p[0] + m[1] * p[1] + m[2] * p[2] + m[3], m[4] * p[0] + m[5] * p[1] + m[6] * p[2] + m[7], m[8] * p[0] + m[9] * p[1] + m[10] * p[2] + m[11] };
}
fn turned(t: [9]f32, v: V) V {
    return .{ t[0] * v[0] + t[1] * v[1] + t[2] * v[2], t[3] * v[0] + t[4] * v[1] + t[5] * v[2], t[6] * v[0] + t[7] * v[1] + t[8] * v[2] };
}
fn unturned(t: [9]f32, v: V) V {
    return .{ t[0] * v[0] + t[3] * v[1] + t[6] * v[2], t[1] * v[0] + t[4] * v[1] + t[7] * v[2], t[2] * v[0] + t[5] * v[1] + t[8] * v[2] };
}

test "an arm points where it is told, as long as it was and in one piece" {
    var rig = rigged.tiny.header;
    const places = [_]V{ .{ 0.02, 1.4, 0 }, .{ 0.19, 1.4, 0 }, .{ 0.45, 1.38, -0.02 }, .{ 0.7, 1.38, 0.02 } };
    const j = rig.joint[32..56];
    for (j, 0..) |*x, i| x.* = .{ .place = if (i < 4) places[i] else V{ 0.79, 1.38, 0.05 - 0.02 * @as(f32, @floatFromInt(i / 4)) }, .parent = 3, .turn = .{ 1, 0, 0, 0, 1, 0, 0, 0, 1 } };
    var stance: bend.Stance = .{};
    const to: Arm = .{ .upper = .{ 0, -0.1, 1 }, .lower = .{ 0.3, -0.6, 0.7 }, .hand = .{ 0, 0, 1 }, .bends = .{ 0, -1, 0 }, .thumb = .{ 1, 0, 0 } };
    pointArm(&rig, &stance, 0, to);
    const s = stance.joints[32..56];
    const elbow = moved(s[1], places[2]);
    const wrist = moved(s[2], places[3]);
    // Each joint is where both parts that meet there take it.
    try std.testing.expect(math.length(elbow - moved(s[2], places[2])) < 1e-5 and math.length(wrist - moved(s[3], places[3])) < 1e-5);
    try std.testing.expect(math.length(places[1] - moved(s[1], places[1])) < 1e-5);
    try std.testing.expect(math.dot(math.normalize(elbow - places[1]), math.normalize(to.upper)) > 0.9999);
    try std.testing.expect(math.dot(math.normalize(wrist - elbow), math.normalize(to.lower)) > 0.9999);
    try std.testing.expectApproxEqAbs(math.length(places[3] - places[2]), math.length(wrist - elbow), 1e-5);
    // The hand goes just where it is told, and its thumb as far as fingers that are not square to it allow.
    const hand = math.normalize(moved(s[3], j[12].place) - wrist);
    try std.testing.expect(math.dot(hand, to.hand) > 0.9999);
    const thumb = moved(s[3], j[8].place) - moved(s[3], j[20].place);
    try std.testing.expect(math.dot(level(thumb, hand), to.thumb) > 0.9999);
}
