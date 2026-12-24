//! A walk down the beach along the water's edge, looking about: `--walk SECOND`, or the key F.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;

pub const seconds = 40;
pub const fov = 42 * std.math.rad_per_deg;

/// Where the walker is and looks at a second: metres right of the photo's camera and ahead, degrees right and up from its way.
const Key = struct { t: f32, right: f32, ahead: f32, yaw: f32, pitch: f32 };
const keys = [_]Key{
    // Along the beach, the sun low over the water to the left.
    .{ .t = 0, .right = -7.0, .ahead = 7, .yaw = 2, .pitch = -5 },
    .{ .t = 5, .right = -6.4, .ahead = 12.6, .yaw = -6, .pitch = -6 },
    // Out at the waves as one runs in.
    .{ .t = 9, .right = -5.9, .ahead = 17.2, .yaw = -58, .pitch = -8 },
    .{ .t = 13, .right = -5.3, .ahead = 21.6, .yaw = -66, .pitch = -11 },
    // Down at the wet sand and the edge of the wash, then on.
    .{ .t = 17, .right = -3.6, .ahead = 26.4, .yaw = -28, .pitch = -27 },
    .{ .t = 21, .right = -1.3, .ahead = 31.2, .yaw = 0, .pitch = -9 },
    .{ .t = 25, .right = 0.6, .ahead = 35.9, .yaw = 14, .pitch = -5 },
    // Over the sand to the dune and back.
    .{ .t = 28, .right = 2.0, .ahead = 39.3, .yaw = 10, .pitch = -7 },
    .{ .t = 32, .right = 3.2, .ahead = 44.0, .yaw = -34, .pitch = -5 },
    // Slower, to a stand facing the sun on the sea.
    .{ .t = 36, .right = 3.5, .ahead = 47.8, .yaw = -62, .pitch = -5 },
    .{ .t = 40, .right = 3.5, .ahead = 48.8, .yaw = -56, .pitch = -3.5 },
};

pub const Pose = struct { eye: math.Vec3, yaw: f32, pitch: f32, roll: f32 };

/// `from` is the photo's camera: its x, z and yaw.
pub fn at(world: *const bagel.World, from: [3]f32, time: f32) Pose {
    const t = std.math.clamp(time, 0, seconds);
    const here = along(t);
    // A step takes as long as its share of the way: the head rises with each foot and leans over it, a centimetre or so.
    const before = along(@max(t - 0.1, 0));
    const pace = std.math.hypot(here[0] - before[0], here[1] - before[1]) / 0.1;
    const steps = std.math.pi * walked(t) / 0.68;
    const lively = std.math.clamp(pace / 1.2, 0, 1);
    const sway = 0.008 * lively * @sin(steps);
    const bob = 0.011 * lively * -@cos(2 * steps);
    const right = here[0] + sway;
    const x = from[0] + here[1] * @cos(from[2]) - right * @sin(from[2]);
    const z = from[1] + here[1] * @sin(from[2]) + right * @cos(from[2]);
    var floor: f32 = 0;
    for ([_][2]f32{ .{ -0.4, 0 }, .{ 0.4, 0 }, .{ 0, -0.4 }, .{ 0, 0.4 } }) |d| floor += 0.25 * @max(world.ground.height(x + d[0], z + d[1]), 0);
    // A head is never quite still.
    const drift = [2]f32{ 0.35 * @sin(0.9 * t) + 0.2 * @sin(2.3 * t + 1), 0.25 * @sin(1.1 * t + 2) + 0.15 * @sin(2.9 * t) };
    const degree = std.math.rad_per_deg;
    return .{
        .eye = .{ x, floor + 1.66 + bob, z },
        .yaw = from[2] + (here[2] + drift[0]) * degree,
        .pitch = (here[3] + drift[1]) * degree,
        .roll = 0.12 * degree * lively * @sin(steps),
    };
}

/// Metres gone by `t`, for the feet to keep up with.
fn walked(t: f32) f32 {
    var sum: f32 = 0;
    var last = along(0);
    var s: f32 = 0;
    while (s < t) {
        s = @min(s + 0.25, t);
        const next = along(s);
        sum += std.math.hypot(next[0] - last[0], next[1] - last[1]);
        last = next;
    }
    return sum;
}

/// The keys joined smoothly: a cubic through each with the slope of its neighbours' line, held at both ends.
fn along(t: f32) [4]f32 {
    var i: usize = 0;
    while (i + 2 < keys.len and t > keys[i + 1].t) i += 1;
    const span = keys[i + 1].t - keys[i].t;
    const u = std.math.clamp((t - keys[i].t) / span, 0, 1);
    var out: [4]f32 = undefined;
    inline for (.{ "right", "ahead", "yaw", "pitch" }, 0..) |name, c| {
        const slope = struct {
            fn at(k: usize) f32 {
                // Already walking at the start; at a stand, looking still, at the end.
                const a = if (k == 0) 0 else k - 1;
                const b = @min(k + 1, keys.len - 1);
                if (k == keys.len - 1 or (k == 0 and c > 1)) return 0;
                return (@field(keys[b], name) - @field(keys[a], name)) / (keys[b].t - keys[a].t);
            }
        }.at;
        const p = @field(keys[i], name);
        const q = @field(keys[i + 1], name);
        const v = 3 * u * u - 2 * u * u * u;
        out[c] = p + (q - p) * v + span * (slope(i) * u * (1 - u) * (1 - u) - slope(i + 1) * u * u * (1 - u));
    }
    return out;
}

test "the walk passes through its keys at a walker's pace, without a jolt" {
    for (keys) |k| {
        const p = along(k.t);
        for (p, [_]f32{ k.right, k.ahead, k.yaw, k.pitch }) |a, b| try std.testing.expectApproxEqAbs(b, a, 1e-3);
    }
    var last = along(0);
    var turn: f32 = 0;
    for (1..60 * seconds) |n| {
        const p = along(@as(f32, @floatFromInt(n)) / 60);
        try std.testing.expect(std.math.hypot(p[0] - last[0], p[1] - last[1]) * 60 < 1.6);
        const now = (p[2] - last[2]) * 60;
        try std.testing.expect(@abs(now) < 30 and @abs(now - turn) < 1.5);
        turn = now;
        last = p;
    }
}
