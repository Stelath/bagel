//! How the squirrel moves. Its feet cling to whatever `layout.distance` says is solid, whichever way that faces, until it
//! leaps, and cling again to what it lands on. Its body rides on them: it bounds, sinks where it lands and never turns or
//! stops at once; and its head keeps its gaze.

const std = @import("std");
const layout = @import("layout.zig");
const Paws = @import("paws.zig");
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const dot = layout.dot;
const cross = layout.cross;

/// How far its middle is from what it stands on.
pub const eye = 0.04;
/// Metres a second, and how many times that when it hurries.
const speed = 1.35;
pub const hurry = 1.6;
/// How quickly its pace, its body over its feet and its head's tilt follow, a second: each eases in and out.
const pace = 18;
const legs = 20;
const tilt = 13;
/// Seconds it gathers itself before a leap.
const gather = 0.09;

/// Where its feet hold it, or its middle in the air.
at: V,
/// Away from what it stands on.
up: V = .{ 0, 1, 0 },
velocity: V = @splat(0),
/// How its velocity changes.
push: V = @splat(0),
airborne: bool = false,
/// Where it last leapt from.
from: V = @splat(0),
/// The leap it gathers itself for, and in how many seconds it comes.
aim: V = @splat(0),
coil: f32 = 0,
/// Its bounds so far, two to a turn: each starts as its left paw lands.
phase: f32 = 0,
/// How high it bounds, metres either way: most on open ground.
spring: f32 = 0,
/// Seconds it has breathed.
clock: f32 = 0,
/// Its head, but for the bounds; where its feet would have that, and how it moves.
rides: V,
over: V,
moves: V = @splat(0),
/// What is up to its head, how that tips, and where it looks: unit, and it tips with the head.
crown: V = .{ 0, 1, 0 },
tips: V = @splat(0),
ahead: V = .{ 1, 0, 0 },
/// The way its body points: where it runs, else where it looks once that is well to the side.
front: V = .{ 1, 0, 0 },

const Squirrel = @This();

pub fn init(at: V) Squirrel {
    var s: Squirrel = .{ .at = at, .rides = at, .over = at };
    s.hold();
    s.rides = s.stands();
    s.over = s.rides;
    return s;
}

/// At rest where it is, its head to the wood, looking `ahead`.
pub fn settle(s: *Squirrel, ahead: V) void {
    s.crown = s.levelled();
    s.ahead = unit(ahead);
    s.front = s.ahead;
    s.rides = s.stands();
    s.over = s.rides;
}

/// Looks further to the right and up, radians, though never straight over its head.
pub fn look(s: *Squirrel, right: f32, rise: f32) void {
    const pitch = std.math.asin(std.math.clamp(dot(s.ahead, s.crown), -1, 1));
    const level = unit(s.ahead - s.crown * splat(dot(s.ahead, s.crown)));
    const front = level * splat(@cos(right)) + cross(level, s.crown) * splat(@sin(right));
    const to = std.math.clamp(pitch + rise, -1.45, 1.45);
    s.ahead = front * splat(@cos(to)) + s.crown * splat(@sin(to));
}

pub fn leap(s: *Squirrel, ahead: V) void {
    if (s.airborne or s.coil > 0) return;
    s.aim = ahead;
    s.coil = gather;
}

/// `want` is where it wants to go, of any length; zero to stay.
pub fn move(s: *Squirrel, want: V, fast: f32, dt: f32) void {
    if (dt == 0) return;
    // Steps short beside its height over the wood, so that it cannot pass through.
    const steps = 8;
    const step = dt / steps;
    for (0..steps) |_| {
        if (s.airborne) s.fall(step) else s.run(want, fast, step);
        s.carry(step);
    }
    s.clock += dt;
}

fn fall(s: *Squirrel, step: f32) void {
    s.velocity[1] -= 9.81 * step;
    // It reaches for wood it would just miss, once clear of what it left.
    if (s.velocity[1] < 0 and layout.length(s.at - s.from) > 1 and layout.distance(s.at) < 0.45) {
        s.velocity += (layout.normal(s.at) * splat(-4) - s.velocity) * splat(@min(20 * step, 1));
    }
    s.at += s.velocity * splat(step);
    if (layout.distance(s.at) > eye or dot(s.velocity, layout.normal(s.at)) > 0) return;
    s.airborne = false;
    s.hold();
    // It slides on a little, though not down the side of what it lands on.
    s.velocity[1] = 0;
    s.velocity = (s.velocity - s.up * splat(dot(s.velocity, s.up))) * splat(0.4);
    s.push = @splat(0);
    s.phase = @floor(s.phase) + 0.1;
}

fn run(s: *Squirrel, want: V, fast: f32, step: f32) void {
    // At rest it rights itself on a limb that it hangs from the side of.
    const top = keepOn(s.at, s.up);
    const wish = if (dot(want, want) > 0.01) along(s.at, unit(want + top), s.up) * splat(speed * fast) else top * splat(0.3 * layout.smooth(0.3, 0.8, layout.length(top)));
    s.push += ((wish - s.velocity) * splat(pace * pace) - s.push * splat(2 * pace)) * splat(step);
    s.velocity += s.push * splat(step);
    s.at += s.velocity * splat(step);
    const was = s.up;
    s.hold();
    s.velocity = layout.turned(s.velocity, was, s.up);
    s.push = layout.turned(s.push, was, s.up);
    s.phase = @mod(s.phase + s.bounds() * step, 2);
    if (s.coil == 0) return;
    s.coil -= step;
    if (s.coil > 0) return;
    s.coil = 0;
    // Not into what it stands on, when it looks down at where it wants to land.
    const way = s.aim - s.up * splat(@min(dot(s.aim, s.up), 0));
    s.velocity = way * splat(3.9) + s.crown * splat(0.7) + V{ 0, 1.3, 0 };
    s.airborne = true;
    s.from = s.at;
}

/// Its feet on the wood.
fn hold(s: *Squirrel) void {
    for (0..2) |_| s.at += layout.normal(s.at) * splat(eye - layout.distance(s.at));
    s.up = layout.normal(s.at);
}

/// Where its feet would have its head: higher than `at` where there is room, to see over fallen leaves.
fn stands(s: Squirrel) V {
    return s.at + s.crown * splat(0.035 * s.room() - 0.02 * layout.smooth(0, 0.4 * gather, s.coil));
}
/// 0 where it must keep low, 1 in the open.
fn room(s: Squirrel) f32 {
    return layout.smooth(0, 0.05, layout.distance(s.at + s.up * splat(0.06)) - eye);
}

/// What its head would have up: it tips with the wood it comes to, but keeps level where it can.
fn levelled(s: Squirrel) V {
    if (s.airborne) return .{ 0, 1, 0 };
    const faces = layout.facing(s.at + s.velocity * splat(0.08), 0.05);
    const level = 0.9 * layout.smooth(0.25, 0.65, faces[1]);
    return unit(faces * splat(1 - level) + V{ 0, level, 0 });
}

/// The body after the feet.
fn carry(s: *Squirrel, step: f32) void {
    const quick: f32 = if (s.airborne) 0.4 * tilt else tilt;
    s.tips += ((s.levelled() - s.crown) * splat(quick * quick) - s.tips * splat(2 * quick)) * splat(step);
    const was = s.crown;
    s.crown = unit(s.crown + s.tips * splat(step));
    s.ahead = unit(layout.turned(s.ahead, was, s.crown));
    s.front = layout.turned(s.front, was, s.crown);
    const runs = layout.length(s.velocity) > 0.3 and dot(s.velocity, s.ahead) > 0;
    if (runs or dot(s.front, s.ahead) < 0.6) s.front += (unit(if (runs) s.velocity else s.ahead) - s.front) * splat(@min(12 * step, 1));
    s.front = unit(s.front - s.crown * splat(dot(s.front, s.crown)));

    // A spring that keeps up with the feet at a steady pace, and gives where they stop short.
    const to = s.stands();
    s.moves += ((to - s.rides) * splat(legs * legs) + ((to - s.over) / splat(step) - s.moves) * splat(2 * legs)) * splat(step);
    s.rides += s.moves * splat(step);
    s.over = to;

    const ground = s.at[1] - layout.ground(s.at[0], s.at[2]) < 0.4 and s.up[1] > 0.7;
    const high = if (s.airborne) 0 else s.room() * if (ground) @as(f32, 0.026) else 0.008 + 0.0035 * @max(s.up[1], 0);
    s.spring += (high * layout.smooth(0, 1.1, layout.length(s.velocity)) - s.spring) * @min(9 * step, 1);
}

/// Bounds a second: about four, further each time the faster and the higher it goes.
fn bounds(s: Squirrel) f32 {
    const v = layout.length(s.velocity);
    return v / (0.15 + 0.1 * v + 4 * s.spring);
}

/// What its arms go by.
pub fn body(s: Squirrel) Paws.Body {
    const e = s.sees();
    return .{ .eye = e.at, .ahead = e.ahead, .over = e.up, .front = s.front, .up = if (s.airborne) s.crown else s.up, .velocity = s.velocity, .phase = s.phase, .pace = if (s.airborne) 0 else s.bounds(), .airborne = s.airborne };
}

/// Where its eye is, which way it looks and what is up to it.
pub const Eye = struct { at: V, ahead: V, up: V };
pub fn sees(s: Squirrel) Eye {
    const turn = std.math.tau * s.phase;
    const much = @min(s.spring / 0.0115, 1);
    const breath = 0.0011 * (1 - much) * @sin(5.7 * s.clock);
    var at = s.rides + s.crown * splat(s.spring * (0.5 - @cos(turn - 0.15 * std.math.tau)) + breath);
    // However low it sinks, it stays out of the wood.
    const d = layout.distance(at);
    if (d < 0.05) at += layout.normal(at) * splat(0.028 + 0.022 * @exp((d - 0.05) / 0.022) - d);
    // It nods and rolls a little with each bound, and dips its nose where it lands.
    const side = unit(cross(s.ahead, s.crown));
    const nod = 0.023 * much * @sin(turn - 0.05 * std.math.tau) - 1.2 * dot(s.over - s.rides, s.crown);
    const roll = 0.016 * much * @sin(0.5 * turn) + 0.004 * std.math.clamp(dot(s.push, side), -8, 8);
    const over = cross(side, s.ahead);
    const ahead = s.ahead * splat(@cos(nod)) + over * splat(@sin(nod));
    return .{ .at = at, .ahead = ahead, .up = cross(side, ahead) * splat(@cos(roll)) + side * splat(@sin(roll)) };
}

/// On a limb, though not on a trunk, it keeps to the top: the way there, stronger the further round it is.
fn keepOn(at: V, n: V) V {
    // Not at the ground, where it would hold it back from stepping off a root or the log.
    if (n[1] < 0 or at[1] - layout.ground(at[0], at[2]) < 0.4) return @splat(0);
    const over = layout.distance(at + V{ 0, 0.16, 0 }) - layout.distance(at);
    return (V{ 0, 1, 0 } - n * splat(n[1])) * splat(2 * layout.smooth(0.03, 0.09, over));
}

/// Where a wish to go `want` leads from `at` on a surface that faces `n`: along it, and head on into a wall means in at a
/// hole that opens close by, else up it, or down it for one that looks down; off a wall means down it.
fn along(at: V, want: V, n: V) V {
    const slide = want - n * splat(dot(want, n));
    const presses = -dot(want, n) * layout.smooth(0.8, 0.3, layout.length(slide));
    var climb = V{ 0, 1, 0 } - n * splat(n[1]);
    if (presses <= 0) return towards(slide + climb * splat(presses));
    climb *= splat(1 - 2 * layout.smooth(0.05, 0.25, -slide[1]));
    // Behind bark the way out of the wood is back again, but behind a hole's rim it is into the hole.
    const out = layout.facing(at + want * splat(0.1), 0.06);
    const opens = out - n * splat(dot(out, n));
    return towards(slide + (climb * splat(@max(1 - 4 * layout.length(opens), 0)) + opens * splat(4)) * splat(presses));
}
fn towards(way: V) V {
    return if (layout.length(way) < 1e-3) @splat(0) else unit(way);
}

test "it leaps the gap, runs down the limb it lands on and climbs the trunk" {
    var s: Squirrel = .init(layout.limb(4.7) + V{ 0, 0.06, 0 });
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
    var s: Squirrel = .init(.{ 4.45, 6.86, 0 });
    s.move(@splat(0), 1, 0.02);
    s.leap(unit(.{ 2.15, -0.66, 0.05 }));
    for (0..90) |_| s.move(@splat(0), 1, 1.0 / 60.0);
    try std.testing.expect(!s.airborne and s.at[0] > layout.landing_start and s.at[1] > 5.5);
}

test "it stays on top of the limb without steering, and out of the lip of the door" {
    var s: Squirrel = .init(layout.hole.room - V{ 0.07, 0, 0 });
    for (0..200) |_| {
        s.move(.{ 1, 0.02, 0 }, 1, 1.0 / 60.0);
        try std.testing.expect(layout.distance(s.at) > 0.03);
        if (s.at[0] > 0.6 and s.at[0] < 4.5) try std.testing.expect(s.up[1] > 0.5);
    }
    try std.testing.expect(s.at[0] > 3);
}

test "it comes out of its hole and down to the ground, from any way in" {
    var s: Squirrel = .init(layout.hole.room - V{ 0.07, 0.08, 0 });
    for (0..60) |_| s.move(.{ 1, 0.1, 0 }, 1, 1.0 / 60.0);
    try std.testing.expect(s.at[0] > 0.35);
    s = .init(.{ -0.36, 3, 0 });
    for (0..240) |_| s.move(.{ -0.2, -1, 0 }, 1, 1.0 / 60.0);
    try std.testing.expect(s.at[1] < 0.2 and s.up[1] > 0.7);
}

test "it goes in at its door from the limb and from the trunk all round it, at any frame rate" {
    const door = layout.axis(layout.hole.y);
    for ([_]V{ .{ 0.5, 0, 0 }, .{ 0.28, 0.2, 0 }, .{ 0.28, 0.12, 0.14 }, .{ 0.28, 0, 0.2 }, .{ 0.28, 0, -0.2 } }) |from| {
        for ([_]f32{ 24, 60, 144 }) |rate| {
            var s: Squirrel = .init(door + from);
            var t: f32 = 0;
            while (s.at[0] > door[0] + 0.1) : (t += 1 / rate) {
                try std.testing.expect(t < 2);
                s.move(door - V{ 0, 0.03, 0 } - s.sees().at, 1, 1 / rate);
            }
        }
    }
}

test "it runs over the log, both ways" {
    for ([_]f32{ 1, -1 }) |way| {
        const middle = (layout.log.from + layout.log.to) * splat(0.5);
        const over = unit(layout.cross(layout.log.to - layout.log.from, .{ 0, way, 0 }));
        const start = middle - over * splat(0.5);
        var s: Squirrel = .init(.{ start[0], layout.ground(start[0], start[2]) + eye, start[2] });
        for (0..60) |_| s.move(over, 1, 1.0 / 60.0);
        try std.testing.expect(dot(s.at - middle, over) > 0.4);
    }
}

test "its eye starts, runs and stops without a jolt, and at once" {
    var s: Squirrel = .init(layout.limb(0.8) + V{ 0, 0.1, 0 });
    const dt = 1.0 / 60.0;
    for (0..60) |_| s.move(@splat(0), 1, dt);
    var was: [3]V = @splat(s.sees().at);
    for (0..180) |i| {
        s.move(.{ if (i < 120) 1 else 0, 0, 0 }, 1, dt);
        const now = s.sees().at;
        // How fast its push changes, metres a second cubed: a squirrel's own is some 600 at the most.
        const jolt = layout.length(now - (was[2] - was[1]) * splat(3) - was[0]) / (dt * dt * dt);
        try std.testing.expect(jolt < 700);
        was = .{ was[1], was[2], now };
        if (i == 15) try std.testing.expect(layout.length(s.velocity) > 0.9 * speed);
    }
    try std.testing.expect(layout.length(s.velocity) < 0.05 and s.at[0] > 3);
}
