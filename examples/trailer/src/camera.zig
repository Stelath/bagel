//! The film's camera: keys to go along, the way the reel's own turned, the lens, and where the sun stands; and the take-off it rides up.
const std = @import("std");
const math = @import("bagel").math;
const V = math.Vec3;
const Quat = math.Quat;
const rad = std.math.rad_per_deg;

fn splat(x: f32) V {
    return @splat(x);
}

/// Degrees to the right, up, and clockwise.
pub fn turned(yaw: f32, pitch: f32, roll: f32) Quat {
    return times(math.axisAngle(.{ 0, 1, 0 }, -yaw * rad), times(math.axisAngle(.{ 1, 0, 0 }, pitch * rad), math.axisAngle(.{ 0, 0, 1 }, -roll * rad)));
}

/// `b`, then `a`.
pub fn times(a: Quat, b: Quat) Quat {
    const av: V = .{ a[0], a[1], a[2] };
    const bv: V = .{ b[0], b[1], b[2] };
    const v = av * splat(b[3]) + bv * splat(a[3]) + math.cross(av, bv);
    return .{ v[0], v[1], v[2], a[3] * b[3] - math.dot(av, bv) };
}

/// Where the camera is `frame` frames into a shot, and the way it looks in degrees. Between keys it goes smoothly.
pub const Key = struct { frame: f32 = 0, at: V = @splat(0), yaw: f32 = 0, pitch: f32 = 0, roll: f32 = 0 };
pub const Eye = struct { at: V, turn: Quat };

/// `t` frames in, on top of what `turns` holds, frame by frame, if anything.
pub fn eye(k: []const Key, turns: []const [4]f32, t: f32) Eye {
    if (t < 0) {
        // It comes into the shot as fast as it goes on, from a frame before it, where it waits.
        const first = eye(k, turns, 0);
        const next = eye(k, turns, @min(-t, 1));
        return .{ .at = first.at + first.at - next.at, .turn = times(times(first.turn, next.turn * Quat{ -1, -1, -1, 1 }), first.turn) };
    }
    var i: usize = 0;
    while (i + 2 < k.len and t >= k[i + 1].frame) i += 1;
    const j = @min(i + 1, k.len - 1);
    const u = if (j == i) 0 else std.math.clamp((t - k[i].frame) / (k[j].frame - k[i].frame), 0, 1);
    const before = k[i -| 1];
    const after = k[@min(j + 1, k.len - 1)];
    var turn = turned(cubic(before.yaw, k[i].yaw, k[j].yaw, after.yaw, u), cubic(before.pitch, k[i].pitch, k[j].pitch, after.pitch, u), cubic(before.roll, k[i].roll, k[j].roll, after.roll, u));
    if (turns.len > 0) {
        const f = std.math.clamp(t, 0, @as(f32, @floatFromInt(turns.len - 1)));
        const n: usize = @intFromFloat(f);
        const a: Quat = turns[n];
        var b: Quat = turns[@min(n + 1, turns.len - 1)];
        if (@reduce(.Add, a * b) < 0) b = -b;
        const q = a + (b - a) * @as(Quat, @splat(f - @floor(f)));
        turn = times(turn, q / @as(Quat, @splat(@sqrt(@reduce(.Add, q * q)))));
    }
    var at: V = undefined;
    inline for (0..3) |c| at[c] = cubic(before.at[c], k[i].at[c], k[j].at[c], after.at[c], u);
    return .{ .at = at, .turn = turn };
}

/// The `i`th of `k`, and before its first and past its last as it goes on there: `eye` slows down at the ends of its keys, so what must not
/// needs two more at each.
pub fn onwards(k: []const Key, i: isize) Key {
    const end = std.math.clamp(i, 0, @as(isize, @intCast(k.len - 1)));
    var key = k[@intCast(end)];
    const before = k[@intCast(if (i < 0) 1 else @max(end - 1, 0))];
    const n: f32 = @floatFromInt(@abs(i - end));
    key.at += splat(n) * (key.at - before.at);
    inline for (.{ "frame", "yaw", "pitch", "roll" }) |f| @field(key, f) += n * (@field(key, f) - @field(before, f));
    return key;
}

/// Catmull-Rom's curve between `b` and `c`.
pub fn cubic(a: f32, b: f32, c: f32, d: f32, u: f32) f32 {
    return b + 0.5 * u * (c - a + u * (2 * a - 5 * b + 4 * c - d + u * (3 * (b - c) + d - a)));
}

/// The way, in the camera's own frame, to what the picture shows `x` of its width from the left and `y` of its height
/// from the top, through a lens of `fov` degrees that bends by `bend` as shaders/tone.slang does, or is as `wide` as `Lens.wide` says.
pub fn towards(fov: f32, bend: f32, wide: f32, x: f32, y: f32) V {
    const aspect = 16.0 / 9.0;
    const nx = 2 * x - 1;
    const ny = 1 - 2 * y;
    const by = 1 + bend * ((nx * nx * aspect * aspect + ny * ny) / (1 + aspect * aspect) - 1);
    if (wide != 0) {
        const c = 1 - wide;
        const half = fov * rad / 2;
        const top = if (c > 1e-3) @tan(c * half) / c else if (c < -1e-3) @sin(-c * half) / -c else half;
        const r = top * @sqrt(nx * nx * aspect * aspect + ny * ny);
        const angle = if (c > 1e-3) std.math.atan(c * r) / c else if (c < -1e-3) std.math.asin(@min(-c * r, 1)) / -c else r;
        const out = @sin(angle) * top / @max(r, 1e-6);
        return .{ nx * aspect * out, ny * out, -@cos(angle) };
    }
    const t = @tan(fov * rad / 2);
    return math.normalize(V{ nx * by * t * aspect, ny * by * t, -1 });
}

/// The latitude and hour at which an equinox's sun stands `right` degrees from -z and `up` degrees high, or below the horizon.
pub fn sunAt(right: f32, up: f32) struct { latitude: f32, hour: f32 } {
    const turn = -std.math.asin(@cos(up * rad) * @sin(right * rad));
    const north = @cos(up * rad) * @cos(right * rad);
    const latitude = -std.math.asin(std.math.clamp(north / @cos(turn), -1, 1)) / rad;
    return if (up < 0) .{ .latitude = -latitude, .hour = 24 - turn / rad / 15 } else .{ .latitude = latitude, .hour = 12 + turn / rad / 15 };
}

/// Seconds an action camera (f/2.8 at ISO 100) opens for at exposure value `ev`: next to nothing in the sun, and where it is dark
/// no more than 1/60, for which it turns up its gain.
pub fn shutter(ev: f32) f32 {
    return @min(2.8 * 2.8 * @exp2(-ev), 1.0 / 60.0);
}

test "the camera passes through its keys and looks where they say" {
    const keys = [_]Key{ .{ .at = .{ 1, 2, 3 }, .yaw = 90 }, .{ .frame = 10, .at = .{ 4, 5, 6 }, .pitch = 90 } };
    const a = eye(&keys, &.{}, 0);
    try std.testing.expectEqual(V{ 1, 2, 3 }, a.at);
    try expectNear(.{ 1, 0, 0 }, math.rotate(a.turn, V{ 0, 0, -1 }));
    const b = eye(&keys, &.{}, 99);
    try std.testing.expectEqual(V{ 4, 5, 6 }, b.at);
    try expectNear(.{ 0, 1, 0 }, math.rotate(b.turn, V{ 0, 0, -1 }));
    // Before the shot it is on its way already, a frame's way back.
    const d = eye(&keys, &.{}, 1);
    try expectNear(a.at + a.at - d.at, eye(&keys, &.{}, -1).at);
    try expectNear(eye(&keys, &.{}, -1).at, eye(&keys, &.{}, -7).at);
    try std.testing.expect(math.rotate(eye(&keys, &.{}, -1).turn, V{ 0, 0, -1 })[1] < 0);
    // A quarter turn to the left on top of the right one.
    const left = [_][4]f32{ .{ 0, 0, 0, 1 }, turned(-90, 0, 0) };
    try expectNear(.{ 0, 0, -1 }, math.rotate(eye(keys[0..1], &left, 1).turn, V{ 0, 0, -1 }));
}

test "a camera with keys past its ends goes at one speed from its first to its last" {
    const keys = [_]Key{ .{ .frame = 2, .at = .{ 1, 0, 0 }, .yaw = 5 }, .{ .frame = 12, .at = .{ 11, 0, 0 }, .yaw = 25 } };
    var more: [6]Key = undefined;
    for (&more, 0..) |*m, i| m.* = onwards(&keys, @as(isize, @intCast(i)) - 2);
    for ([_]f32{ 0, 2, 4.5, 12, 14 }) |t| {
        const e = eye(&more, &.{}, t);
        try expectNear(.{ t - 1, 0, 0 }, e.at);
        try expectNear(math.rotate(turned(1 + 2 * t, 0, 0), V{ 0, 0, -1 }), math.rotate(e.turn, V{ 0, 0, -1 }));
    }
}

test "the picture's middle is straight ahead and its corner where the lens has it" {
    try expectNear(.{ 0, 0, -1 }, towards(97, 0.5, 0, 0.5, 0.5));
    const corner = towards(90, 0.5, 0, 1, 0);
    try expectNear(math.normalize(V{ 16.0 / 9.0, 1, -1 }), corner);
}

test "a sun asked for is where it was asked" {
    for ([_][2]f32{ .{ 0, 10 }, .{ 35, 40 }, .{ -120, 20 }, .{ 170, 60 }, .{ 28, -2 }, .{ -100, -30 } }) |to| {
        const s = sunAt(to[0], to[1]);
        // As Environment.sunDirection has it at an equinox.
        const turn = (s.hour - 12) * 15 * rad;
        const got: V = .{ -@sin(turn), @cos(s.latitude * rad) * @cos(turn), @sin(s.latitude * rad) * @cos(turn) };
        try expectNear(.{ @cos(to[1] * rad) * @sin(to[0] * rad), @sin(to[1] * rad), -@cos(to[1] * rad) * @cos(to[0] * rad) }, got);
    }
}

test "a sunlit shot is sharp and a dark one smears" {
    try std.testing.expect(shutter(15) < 1.0 / 2000.0);
    try std.testing.expectEqual(@as(f32, 1.0 / 60.0), shutter(5));
}

fn expectNear(want: V, got: V) !void {
    inline for (0..3) |i| try std.testing.expectApproxEqAbs(want[i], got[i], 1e-4);
}

/// The place `up` metres along the take-off's curve from its foot at the origin, towards -z (BEND of assets/lot.py), and how steep it is
/// there in degrees; below 0 on the level before it.
pub fn takeoff(up: f32) struct { at: V, slope: f32 } {
    const steps = 64;
    const step = @max(up, 0) / steps;
    var at: V = .{ 0, 0, -@min(up, 0) };
    for (0..steps) |i| {
        const s = (@as(f32, @floatFromInt(i)) + 0.5) * step;
        const a = 0.1366 * s - 0.0039 * s * s;
        at += V{ 0, @sin(a), -@cos(a) } * splat(step);
    }
    const s = @max(up, 0);
    return .{ .at = at, .slope = (0.1366 * s - 0.0039 * s * s) / rad };
}

test takeoff {
    // Its lip as assets/lot.py makes it: 11.33 m up and 11.23 m on.
    const lip = takeoff(17).at;
    try std.testing.expectApproxEqAbs(@as(f32, 11.33), lip[1], 0.03);
    try std.testing.expectApproxEqAbs(@as(f32, -11.23), lip[2], 0.03);
    try std.testing.expectEqual(V{ 0, 0, 2 }, takeoff(-2).at);
}
