//! Keeps somebody made by tools/person alive: he breathes, blinks, looks at things or about, sways a little and shows a mood.
//! `advance` says once a frame what his joints and his face do then, for `App.stand`.

const std = @import("std");
const math = @import("../math/math.zig");
const bend = @import("../render/bend.zig");
const rigged = @import("baked").rigged;
const V = math.Vec3;
const Move = bend.Move;
const Shape = rigged.Shape;
const Bone = rigged.Bone;

pub const Mood = struct {
    /// 0 to 1; from a third on the lips part and the teeth show.
    smile: f32 = 0,
    /// Eyes narrowed, 0 to 1, as in hard sun.
    squint: f32 = 0,
    /// 0 at rest, 1 out of breath.
    effort: f32 = 0,
    /// Radians his head turns to his left, bows, and tilts to his left shoulder, away from how he was made.
    head: [3]f32 = @splat(0),
    /// What he looks at, in the space of his mesh. Without it he looks about before him.
    at: ?V = null,
};

pub const Life = struct {
    luck: std.Random.DefaultPrng,
    seconds: f32 = 0,
    /// Of a breath, 0 to 1 from the start of taking it.
    breath: f32 = 0,
    /// Seconds into the blink, below 0 until it begins.
    blink: f32 = -1.5,
    /// How far each eye has turned to his left and down in his head, radians.
    eyes: [2][2]f32 = @splat(@splat(0)),
    /// Where from what he looks at his eyes rest just now, and for how much longer.
    aside: [2]f32 = @splat(0),
    rests: f32 = 0,

    pub fn init(seed: u64) Life {
        return .{ .luck = .init(seed) };
    }

    pub fn advance(l: *Life, rig: *const rigged.Header, mood: Mood, dt: f32) bend.Stance {
        const luck = l.luck.random();
        l.seconds += dt;
        l.rests -= dt;
        l.blink += dt;
        const leaps = l.rests < 0;
        if (leaps) {
            // At something his eyes go from one point of it to the next, and before him from one thing to another.
            const wide: [2]f32 = if (mood.at == null) .{ 0.14, 0.06 } else .{ 0.022, 0.016 };
            for (&l.aside, wide) |*a, w| a.* = w * std.math.clamp(luck.floatNorm(f32), -2.2, 2.2);
            l.rests = 0.25 + (if (mood.at == null) @as(f32, 1.3) else 0.7) * luck.floatExp(f32);
        }

        var out: bend.Stance = .{};
        // 14 breaths a minute at rest, over twice as many and deeper after a climb; in for two fifths of each.
        l.breath += dt * (14 + 20 * mood.effort) / 60;
        l.breath -= @floor(l.breath);
        const air = (0.5 + 0.7 * mood.effort) * if (l.breath < 0.4) smooth(l.breath / 0.4) else 1 - smooth((l.breath - 0.4) / 0.6);
        set(&out, .breath, air);

        // A chain from the hips up, each joint turning what hangs on it.
        var moves: [rigged.joints]Move = undefined;
        for (&moves, rig.joint, 0..) |*m, joint, i| {
            const parent = if (joint.parent < 0) bend.still else moves[@intCast(joint.parent)];
            const bone: Bone = @fromBackingInt(@as(u32, @intCast(i)));
            if (bone == .left_eye or bone == .right_eye) {
                m.* = after(parent, l.look(rig, parent, i - @backingInt(Bone.left_eye), mood.at, leaps, dt));
                continue;
            }
            const sway = [2]f32{ wander(l.seconds * 0.31, 0) + wander(l.seconds * 0.13, 1), wander(l.seconds * 0.27, 2) };
            // To the left, down, and to the left shoulder.
            const by: [3]f32 = switch (bone) {
                .chest => .{ 0.004 * sway[0], 0.003 * sway[1] - 0.012 * air, 0.003 * sway[0] },
                .left_arm => .{ 0, 0, -0.014 * air },
                .right_arm => .{ 0, 0, 0.014 * air },
                .neck => .{ 0.4 * mood.head[0], 0.4 * mood.head[1] + 0.006 * air, 0.5 * mood.head[2] + 0.004 * sway[1] },
                .head => .{ 0.6 * mood.head[0] + 0.008 * sway[1], 0.6 * mood.head[1] + 0.006 * air + 0.007 * sway[0], 0.5 * mood.head[2] },
                else => @splat(0),
            };
            m.* = if (by[0] == 0 and by[1] == 0 and by[2] == 0) parent else after(parent, about(joint.place, joint.turn, by));
        }
        out.joints = moves;

        // Shut in 70 ms, open again in 170.
        const shut = if (l.blink < 0) 0 else if (l.blink < 0.07) smooth(l.blink / 0.07) else 1 - smooth((l.blink - 0.09) / 0.17);
        if (l.blink > 0.26) l.blink = -(0.6 + 3.2 * luck.floatExp(f32));
        const open = 1 - shut;
        const sides = [2][2]Shape{ .{ .eyes_closed_l, .eyes_closed_r }, .{ .eyes_look_down_l, .eyes_look_down_r } };
        for (0..2) |s| {
            const e = l.eyes[s];
            set(&out, sides[0][s], shut);
            // Lids go with the eye.
            set(&out, sides[1][s], open * std.math.clamp(e[1] / 0.52, 0, 1));
            set(&out, ([2]Shape{ .eyes_look_up_l, .eyes_look_up_r })[s], open * std.math.clamp(-e[1] / 0.44, 0, 1));
            set(&out, ([2]Shape{ .eyes_look_left_l, .eyes_look_left_r })[s], open * std.math.clamp(e[0] / 0.6, 0, 1));
            set(&out, ([2]Shape{ .eyes_look_right_l, .eyes_look_right_r })[s], open * std.math.clamp(-e[0] / 0.6, 0, 1));
            // No face is the same on both sides, nor ever quite still.
            const smile = mood.smile * ([2]f32{ 1, 0.88 })[s] * (1 + 0.05 * wander(l.seconds * 0.6, 3 + @as(f32, @floatFromInt(s))));
            const narrow = mood.squint * (1 + 0.12 * wander(l.seconds * 0.5, 5));
            set(&out, ([2]Shape{ .lip_corner_puller_l, .lip_corner_puller_r })[s], 0.8 * smile);
            set(&out, ([2]Shape{ .dimpler_l, .dimpler_r })[s], 0.12 * smile);
            const parted = smooth((mood.smile - 0.3) / 0.7);
            // Whoever means it smiles with cheeks and lids too.
            set(&out, ([2]Shape{ .upper_lip_raiser_l, .upper_lip_raiser_r })[s], 0.10 * smile + 0.24 * parted);
            set(&out, ([2]Shape{ .lower_lip_depressor_l, .lower_lip_depressor_r })[s], 0.55 * parted);
            set(&out, ([2]Shape{ .cheek_raiser_l, .cheek_raiser_r })[s], (0.4 + 0.6 * open) * @min(1, smile + 0.3 * narrow));
            set(&out, ([2]Shape{ .lid_tightener_l, .lid_tightener_r })[s], open * @min(1, 0.3 * smile + 0.5 * narrow));
            set(&out, ([2]Shape{ .brow_lowerer_l, .brow_lowerer_r })[s], 0.4 * narrow + 0.02 * (1 + wander(l.seconds * 0.4, 6)));
            set(&out, ([2]Shape{ .outer_brow_raiser_l, .outer_brow_raiser_r })[s], 0.03 * (1 + wander(l.seconds * 0.35, 7)));
        }
        return out;
    }

    /// Turns eye `e` in his head, which `head` has moved, on towards what he looks at.
    fn look(l: *Life, rig: *const rigged.Header, head: Move, e: usize, at: ?V, leaps: bool, dt: f32) Move {
        const goal = l.aim(rig, head, e, at);
        const now = &l.eyes[e];
        const degrees = std.math.radiansToDegrees(std.math.hypot(goal[0] - now[0], goal[1] - now[1]));
        // A leap of 10 degrees takes 43 ms, one of 20 takes 65.
        const share = @min(1, dt * (degrees + 2) / (@max(degrees, 1e-3) * (0.021 + 0.0022 * degrees)));
        for (now, goal) |*n, g| n.* += share * (g - n.*);
        // People blink as they look elsewhere.
        if (leaps and degrees > 9 and l.blink < 0 and l.luck.random().float(f32) < 0.35) l.blink = 0;
        return about(rig.eyes[e][0..3].*, rig.joint[@backingInt(Bone.head)].turn, .{ now[0], now[1], 0 });
    }

    /// How far eye `e` must turn to his left and down to see it.
    fn aim(l: *const Life, rig: *const rigged.Header, head: Move, e: usize, at: ?V) [2]f32 {
        const joint = rig.joint[@backingInt(Bone.head)];
        const between = (xyz(rig.eyes[0]) + xyz(rig.eyes[1])) * @as(V, @splat(0.5));
        const seen = at orelse between + turned(joint.turn, .{ 0, 0, 4 });
        const way = seen - moved(head, xyz(rig.eyes[e]));
        // Back into his head as he stands: both are turns alone.
        const t = joint.turn;
        const h = [9]f32{ head[0], head[1], head[2], head[4], head[5], head[6], head[8], head[9], head[10] };
        const in = unturned(t, unturned(h, way));
        return .{
            std.math.clamp(std.math.atan2(in[0], in[2]) + l.aside[0], -0.6, 0.6),
            std.math.clamp(std.math.atan2(-in[1], std.math.hypot(in[0], in[2])) + l.aside[1], -0.44, 0.52),
        };
    }
};

fn set(s: *bend.Stance, shape: Shape, much: f32) void {
    s.shapes[@backingInt(shape)] = much;
}
fn smooth(t: f32) f32 {
    const x = std.math.clamp(t, 0, 1);
    return x * x * (3 - 2 * x);
}
/// Goes about between -1 and 1 and never the same way twice.
fn wander(t: f32, seed: f32) f32 {
    return 0.5 * (@sin(std.math.tau * t + 2.4 * seed) + @sin(std.math.tau * 0.618 * t + 5.1 * seed + 1));
}

fn xyz(v: [4]f32) V {
    return v[0..3].*;
}
fn turned(t: [9]f32, v: V) V {
    return .{ t[0] * v[0] + t[1] * v[1] + t[2] * v[2], t[3] * v[0] + t[4] * v[1] + t[5] * v[2], t[6] * v[0] + t[7] * v[1] + t[8] * v[2] };
}
fn unturned(t: [9]f32, v: V) V {
    return .{ t[0] * v[0] + t[3] * v[1] + t[6] * v[2], t[1] * v[0] + t[4] * v[1] + t[7] * v[2], t[2] * v[0] + t[5] * v[1] + t[8] * v[2] };
}
fn moved(m: Move, p: V) V {
    return turned(.{ m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10] }, p) + V{ m[3], m[7], m[11] };
}
/// `first` and then `a`.
fn after(a: Move, first: Move) Move {
    var out: Move = undefined;
    for (0..3) |r| for (0..4) |c| {
        var sum: f32 = if (c == 3) a[r * 4 + 3] else 0;
        for (0..3) |k| sum += a[r * 4 + k] * first[k * 4 + c];
        out[r * 4 + c] = sum;
    };
    return out;
}
/// A turn about `place` by radians to his left, down and to his left shoulder, by his own axes there, which `axes` has turned.
fn about(place: [3]f32, axes: [9]f32, by: [3]f32) Move {
    const left = math.axisAngle(turned(axes, .{ 0, 1, 0 }), by[0]);
    const down = math.axisAngle(turned(axes, .{ 1, 0, 0 }), by[1]);
    const tilt = math.axisAngle(turned(axes, .{ 0, 0, 1 }), -by[2]);
    var out: Move = undefined;
    inline for (0..3) |c| {
        var v: V = @splat(0);
        v[c] = 1;
        v = math.rotate(left, math.rotate(down, math.rotate(tilt, v)));
        inline for (0..3) |r| out[r * 4 + c] = v[r];
    }
    const p: V = place;
    const goes = turned(.{ out[0], out[1], out[2], out[4], out[5], out[6], out[8], out[9], out[10] }, p);
    inline for (0..3) |r| out[r * 4 + 3] = p[r] - goes[r];
    return out;
}

test "somebody alive blinks some times a minute, stays whole, and his eyes find what he looks at though his head is turned" {
    var rig = rigged.tiny.header;
    rig.eyes = .{ .{ 0.03, 1.6, 0.09, 0.0146 }, .{ -0.03, 1.6, 0.09, 0.0146 } };
    for (rig.joint[1..], 0..) |*j, i| j.parent = @min(@as(i32, @intCast(i)), 5);
    for (6..8) |i| rig.joint[i].place = rig.eyes[i - 6][0..3].*;
    var life: Life = .init(3);
    const at = V{ 0.5, 1.4, 2 };
    var blinks: u32 = 0;
    var was: f32 = 0;
    for (0..60 * 60) |_| {
        const s = life.advance(&rig, .{ .head = .{ -0.2, 0.05, 0.03 }, .at = at, .smile = 0.6 }, 1.0 / 60.0);
        const shut = s.shapes[@backingInt(Shape.eyes_closed_l)];
        if (shut > 0.5 and was <= 0.5) blinks += 1;
        was = shut;
        for (s.shapes) |x| try std.testing.expect(x >= 0 and x <= 1.3);
        for (0..2) |e| {
            const m = s.joints[6 + e];
            const eye = moved(m, xyz(rig.eyes[e]));
            const ahead = moved(m, xyz(rig.eyes[e]) + V{ 0, 0, 1 }) - eye;
            try std.testing.expectApproxEqAbs(@as(f32, 1), math.length(ahead), 1e-4);
            // Within his small leaps about it, at most 3 degrees each way.
            if (life.seconds > 1) try std.testing.expect(math.dot(ahead, math.normalize(at - eye)) > @cos(0.08));
        }
    }
    try std.testing.expect(blinks > 7 and blinks < 35);
}
