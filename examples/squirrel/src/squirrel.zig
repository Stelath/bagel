//! How the squirrel moves: it clings to whatever `layout.distance` says is solid, whichever way that faces, until it
//! leaps, and clings again to what it lands on.

const std = @import("std");
const layout = @import("layout.zig");
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const dot = layout.dot;

/// How far its eye is from what it stands on.
pub const eye = 0.04;
const speed = 1.3;

at: V,
/// Away from what it stands on.
up: V = .{ 0, 1, 0 },
velocity: V = @splat(0),
airborne: bool = false,
/// Where it last leapt from.
from: V = @splat(0),
/// Radians of its stride, for the bob of its head.
stride: f32 = 0,

const Squirrel = @This();

pub fn leap(s: *Squirrel, ahead: V) void {
    if (s.airborne) return;
    // Not into what it stands on, when it looks down at where it wants to land.
    const way = ahead - s.up * splat(@min(dot(ahead, s.up), 0));
    s.velocity = way * splat(3.6) + s.up * splat(0.7) + V{ 0, 1.2, 0 };
    s.airborne = true;
    s.from = s.at;
}

/// `want` is where it wants to go, of any length; zero to stay.
pub fn move(s: *Squirrel, want: V, fast: f32, dt: f32) void {
    // Steps short beside its height over the wood, so that it cannot pass through.
    const steps = 8;
    const step = dt / steps;
    for (0..steps) |_| {
        if (s.airborne) {
            s.velocity[1] -= 9.81 * step;
            // It reaches for wood it would just miss, once clear of what it left.
            if (s.velocity[1] < 0 and layout.length(s.at - s.from) > 1 and layout.distance(s.at) < 0.45) {
                s.velocity += (layout.normal(s.at) * splat(-4) - s.velocity) * splat(@min(20 * step, 1));
            }
            s.at += s.velocity * splat(step);
            if (layout.distance(s.at) > eye or dot(s.velocity, layout.normal(s.at)) > 0) continue;
            s.airborne = false;
        } else if (dot(want, want) > 0.01) {
            s.at += along(unit(want + keepOn(s.at, s.up)), s.up) * splat(speed * fast * step);
            s.stride += 11 * fast * step;
        }
        for (0..2) |_| s.at += layout.normal(s.at) * splat(eye - layout.distance(s.at));
        s.up = layout.normal(s.at);
    }
}

/// Where the eye is: held higher than `at` where there is room, to see over fallen leaves.
pub fn head(s: Squirrel) V {
    const room = layout.distance(s.at + s.up * splat(0.06)) - eye;
    return s.at + s.up * splat(0.035 * layout.smooth(0, 0.05, room) + 0.006 * @abs(@sin(s.stride)));
}

/// On a limb, though not on a trunk, it keeps to the top: the way there, stronger the further round it is.
fn keepOn(at: V, n: V) V {
    // Not at the ground, where it would hold it back from stepping off a root or the log.
    if (n[1] < 0 or at[1] - layout.ground(at[0], at[2]) < 0.4) return @splat(0);
    const over = layout.distance(at + V{ 0, 0.16, 0 }) - layout.distance(at);
    return (V{ 0, 1, 0 } - n * splat(n[1])) * splat(2 * layout.smooth(0.03, 0.09, over));
}

/// Where a wish to go `want` leads on a surface that faces `n`: along it, and head on into a wall means up it, or down
/// one that leans over, which is where a hole's opening is.
fn along(want: V, n: V) V {
    const slide = want - n * splat(dot(want, n));
    const climb = (V{ 0, 1, 0 } - n * splat(n[1])) * splat(if (n[1] < -0.2) -1 else 1);
    const way = slide - climb * splat(dot(want, n) * layout.smooth(0.8, 0.3, layout.length(slide)));
    return if (layout.length(way) < 1e-3) @splat(0) else unit(way);
}

test "it leaps the gap, runs down the limb it lands on and climbs the trunk" {
    var s: Squirrel = .{ .at = layout.limb(4.7) + V{ 0, 0.06, 0 } };
    s.move(@splat(0), 1, 0.02);
    try std.testing.expectApproxEqAbs(eye, layout.distance(s.at), 0.003);
    s.leap(unit(.{ 1, 0.12, 0.03 }));
    for (0..90) |_| s.move(@splat(0), 1, 1.0 / 60.0);
    try std.testing.expect(!s.airborne and s.at[0] > layout.landing_start and s.at[1] > 5.5);
    for (0..140) |_| s.move(.{ 1, 0, 0 }, 1, 1.0 / 60.0);
    try std.testing.expect(s.at[0] > 8.5);
    const before = s.at[1];
    for (0..180) |_| s.move(.{ 0.3, 1, 0 }, 1, 1.0 / 60.0);
    try std.testing.expect(s.at[1] > before + 1);
    try std.testing.expectApproxEqAbs(eye, layout.distance(s.at), 0.005);
}

test "it makes the leap looking down at where it will land, too" {
    var s: Squirrel = .{ .at = .{ 4.45, 6.86, 0 } };
    s.move(@splat(0), 1, 0.02);
    s.leap(unit(.{ 2.15, -0.66, 0.05 }));
    for (0..90) |_| s.move(@splat(0), 1, 1.0 / 60.0);
    try std.testing.expect(!s.airborne and s.at[0] > layout.landing_start and s.at[1] > 5.5);
}

test "it stays on top of the limb without steering, and out of the lip of the door" {
    var s: Squirrel = .{ .at = layout.hole.room - V{ 0.07, 0, 0 } };
    for (0..200) |_| {
        s.move(.{ 1, 0.02, 0 }, 1, 1.0 / 60.0);
        try std.testing.expect(layout.distance(s.at) > 0.03);
        if (s.at[0] > 0.6 and s.at[0] < 4.5) try std.testing.expect(s.up[1] > 0.5);
    }
    try std.testing.expect(s.at[0] > 3);
}

test "it comes out of its hole and down to the ground, from any way in" {
    var s: Squirrel = .{ .at = layout.hole.room - V{ 0.07, 0.08, 0 } };
    for (0..60) |_| s.move(.{ 1, 0.1, 0 }, 1, 1.0 / 60.0);
    try std.testing.expect(s.at[0] > 0.35);
    s = .{ .at = .{ -0.36, 3, 0 } };
    for (0..240) |_| s.move(.{ -0.2, -1, 0 }, 1, 1.0 / 60.0);
    try std.testing.expect(s.at[1] < 0.2 and s.up[1] > 0.7);
}

test "it runs over the log, both ways" {
    for ([_]f32{ 1, -1 }) |way| {
        const middle = (layout.log.from + layout.log.to) * splat(0.5);
        const over = unit(layout.cross(layout.log.to - layout.log.from, .{ 0, way, 0 }));
        const start = middle - over * splat(0.5);
        var s: Squirrel = .{ .at = .{ start[0], layout.ground(start[0], start[2]) + eye, start[2] } };
        for (0..60) |_| s.move(over, 1, 1.0 / 60.0);
        try std.testing.expect(dot(s.at - middle, over) > 0.4);
    }
}
