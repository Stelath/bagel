//! A capsule that parts from its service module above the Earth, seen from the module.
const std = @import("std");
const stage = @import("stage.zig");
const air = @import("air.zig");
const Stage = stage.Stage;
const V = stage.V;
const smooth = stage.smooth;
const turned = stage.turned;

/// A capsule and what it parts from: white ring and tank to the left, dark cone to the right.
fn craft(s: *Stage, near: f32) !void {
    const Turned = struct {
        fn at(c: [4]f32, u: f32, v: f32) V {
            const a = std.math.tau * u;
            const r = std.math.lerp(c[2], c[3], v);
            return .{ std.math.lerp(c[0], c[1], v), r * @cos(a), r * @sin(a) };
        }
    };
    var white = s.shape();
    try white.sheet(96, 1, [4]f32{ -9, -2.1, 2.5, 2.5 }, Turned.at);
    try white.sheet(96, 1, [4]f32{ -2.0, -0.1, 2.58, 2.58 }, Turned.at);
    try white.sheet(96, 1, [4]f32{ -2.1, -2.0, 2.45, 2.58 }, Turned.at);
    try white.sheet(96, 1, [4]f32{ -0.1, -0.08, 2.58, 2.2 }, Turned.at);
    for (0..24) |i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 24;
        try white.box(.{ -3.5, 2.54 * @cos(a), 2.54 * @sin(a) }, .{ 2.4, 0.03, 0.06 }, stage.no_turn);
    }
    s.movers[0] = try s.add(.{ 0.72, 0.72, 0.7 }, white);
    var cone = s.shape();
    try cone.sheet(96, 1, [4]f32{ 0.5, 2.9, 2.5, 0.95 }, Turned.at);
    try cone.sheet(96, 1, [4]f32{ 0.3, 0.5, 2.35, 2.5 }, Turned.at);
    try cone.sheet(48, 1, [4]f32{ 2.9, 3.4, 0.95, 0.75 }, Turned.at);
    try cone.sheet(48, 1, [4]f32{ 3.4, 3.41, 0.75, 0.0 }, Turned.at);
    s.movers[1] = try s.add(.{ 0.03, 0.04, 0.065 }, cone);
    var base = s.shape();
    try base.sheet(96, 12, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const a = std.math.tau * u;
            const r = 2.36 * v;
            return .{ 0.0 + 0.32 * v * v, r * @cos(a), r * @sin(a) };
        }
    }.at);
    s.movers[2] = try s.add(.{ 0.3, 0.29, 0.28 }, base);
    s.movers[3] = @intFromFloat(near);
}

pub fn capsuleJoint(s: *Stage) !void {
    air.airless(s);
    s.sun(60, 12, .clear);
    s.keys = &.{.{ .at = .{ 0.9, 0.4, 7.0 }, .yaw = 4, .roll = 38, .pitch = -2 }};
    try craft(s, 0);
}

pub fn capsuleParting(s: *Stage) !void {
    air.airless(s);
    s.sun(-120, 34, .clear);
    s.environment.exposure = 14.6;
    s.keys = &.{.{ .at = .{ 0.4, 0.2, 7.4 }, .yaw = -8 }};
    try air.earth(s, .{ 0.8, 0.8 }, .{ -0.25, -0.95, 0 });
    try craft(s, 0);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const out = smooth(0, 60, t) * 0.75 + 0.35;
            for (st.movers[1..3]) |part| try st.put(part, .{ .position = .{ out, 0, 0 }, .scale = 1, .rotation = turned(-9 * smooth(0, 60, t), 0, 0) });
        }
    }.move;
}
