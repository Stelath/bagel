//! What more than one shot needs, in plain shapes until its models are made: people, bikes, skis, arms, trees.
const std = @import("std");
const bagel = @import("bagel");
const stage = @import("stage.zig");
const Stage = stage.Stage;
const Shape = stage.Shape;
const V = stage.V;
const Colour = stage.Colour;
const splat = stage.splat;
const turned = stage.turned;

pub const black: Colour = .{ 0.012, 0.012, 0.014 };
pub const skin: Colour = .{ 0.42, 0.24, 0.16 };
pub const snow: Colour = .{ 0.86, 0.88, 0.92 };
pub const rock: Colour = .{ 0.17, 0.14, 0.11 };
pub const steel: Colour = .{ 0.3, 0.31, 0.33 };
pub const pine: Colour = .{ 0.025, 0.045, 0.02 };

/// Joints of someone who faces +z, metres from the ground between the feet; left and right are his own.
pub const Pose = struct {
    hip: V = .{ 0, 0.95, 0 },
    neck: V = .{ 0, 1.5, 0 },
    elbow: [2]V = .{ .{ 0.28, 1.2, 0 }, .{ -0.28, 1.2, 0 } },
    hand: [2]V = .{ .{ 0.32, 0.92, 0.1 }, .{ -0.32, 0.92, 0.1 } },
    knee: [2]V = .{ .{ 0.12, 0.5, 0.03 }, .{ -0.12, 0.5, 0.03 } },
    foot: [2]V = .{ .{ 0.14, 0.06, 0 }, .{ -0.14, 0.06, 0 } },

    pub const standing: Pose = .{};
    pub const crouched: Pose = .{ .hip = .{ 0, 0.62, -0.25 }, .neck = .{ 0, 1.1, 0.05 }, .elbow = .{ .{ 0.42, 0.95, 0.15 }, .{ -0.42, 0.95, 0.1 } }, .hand = .{ .{ 0.6, 0.85, 0.35 }, .{ -0.65, 0.95, 0.15 } }, .knee = .{ .{ 0.2, 0.48, 0.2 }, .{ -0.2, 0.48, 0.15 } }, .foot = .{ .{ 0.18, 0.05, -0.05 }, .{ -0.18, 0.05, -0.1 } } };
    /// On a bike's saddle, a hand's breadth over it, holding bars 0.62 ahead.
    pub const riding: Pose = .{ .hip = .{ 0, 1.0, -0.35 }, .neck = .{ 0, 1.45, 0.02 }, .elbow = .{ .{ 0.36, 1.2, 0.2 }, .{ -0.36, 1.2, 0.2 } }, .hand = .{ .{ 0.34, 1.03, 0.45 }, .{ -0.34, 1.03, 0.45 } }, .knee = .{ .{ 0.14, 0.72, 0.08 }, .{ -0.14, 0.66, 0.02 } }, .foot = .{ .{ 0.12, 0.3, 0.05 }, .{ -0.12, 0.26, -0.1 } } };
    pub const seated: Pose = .{ .hip = .{ 0, 0.5, 0 }, .neck = .{ 0, 1.05, -0.05 }, .elbow = .{ .{ 0.3, 0.75, 0.1 }, .{ -0.3, 0.75, 0.1 } }, .hand = .{ .{ 0.15, 0.62, 0.38 }, .{ -0.15, 0.62, 0.38 } }, .knee = .{ .{ 0.18, 0.55, 0.45 }, .{ -0.18, 0.55, 0.45 } }, .foot = .{ .{ 0.18, 0.1, 0.5 }, .{ -0.18, 0.1, 0.5 } } };
    /// Arms and legs out, as one falls through the air.
    pub const spread: Pose = .{ .elbow = .{ .{ 0.45, 1.42, 0.1 }, .{ -0.45, 1.42, 0.1 } }, .hand = .{ .{ 0.68, 1.7, 0.15 }, .{ -0.68, 1.7, 0.15 } }, .knee = .{ .{ 0.25, 0.55, 0.05 }, .{ -0.25, 0.55, 0.05 } }, .foot = .{ .{ 0.4, 0.15, -0.25 }, .{ -0.4, 0.15, -0.25 } } };
    pub const folded: Pose = .{ .elbow = .{ .{ 0.33, 1.15, 0.05 }, .{ -0.33, 1.15, 0.05 } }, .hand = .{ .{ -0.1, 1.2, 0.25 }, .{ 0.1, 1.15, 0.25 } } };
    /// Arms along the sides and out, as in a suit with wings.
    pub const winged: Pose = .{ .elbow = .{ .{ 0.42, 1.25, 0 }, .{ -0.42, 1.25, 0 } }, .hand = .{ .{ 0.75, 1.0, 0 }, .{ -0.75, 1.0, 0 } }, .knee = .{ .{ 0.2, 0.5, 0 }, .{ -0.2, 0.5, 0 } }, .foot = .{ .{ 0.36, 0.06, 0 }, .{ -0.36, 0.06, 0 } } };
};

pub const Look = struct { top: Colour, legs: Colour = black, head: Colour = black, bare: bool = false };

/// The three parts of a person: `put` moves them together.
pub const Person = struct {
    parts: [4]usize,
    pub fn put(p: Person, s: *Stage, at: bagel.Instance) !void {
        for (p.parts) |part| try s.put(part, at);
    }
};

pub fn person(s: *Stage, look: Look, pose: Pose) !Person {
    var top = s.shape();
    try top.tube(&.{ pose.hip + V{ 0, 0.05, 0 }, (pose.hip + pose.neck) * splat(0.5), pose.neck - V{ 0, 0.12, 0 } }, &.{ 0.155, 0.16, 0.17 });
    var bare = s.shape();
    var legs = s.shape();
    try legs.tube(&.{ pose.hip + V{ 0.05, 0, 0 }, pose.hip - V{ 0.05, 0, 0 } }, &.{0.16});
    for (0..2) |i| {
        const side: f32 = if (i == 0) 1 else -1;
        const shoulder = pose.neck + V{ 0.19 * side, -0.1, 0 };
        if (look.bare) try bare.tube(&.{ shoulder, pose.elbow[i], pose.hand[i] }, &.{ 0.06, 0.045, 0.032 }) else try top.tube(&.{ shoulder, pose.elbow[i], pose.hand[i] }, &.{ 0.075, 0.06, 0.05 });
        try bare.ball(pose.hand[i] + onward(pose.hand[i] - pose.elbow[i], 0.06), .{ 0.05, 0.065, 0.045 });
        try legs.tube(&.{ pose.hip + V{ 0.1 * side, -0.02, 0 }, pose.knee[i], pose.foot[i] }, &.{ 0.095, 0.07, 0.05 });
        try legs.tube(&.{ pose.foot[i] + V{ 0, -0.02, -0.05 }, pose.foot[i] + V{ 0.02 * side, -0.03, 0.17 } }, &.{0.045});
    }
    var head = s.shape();
    try head.ball(pose.neck + V{ 0, 0.17, 0.03 }, .{ 0.115, 0.145, 0.135 });
    return .{ .parts = .{ try s.add(look.top, top), try s.add(look.legs, legs), try s.add(if (look.bare) skin else black, bare), try s.add(look.head, head) } };
}

fn onward(v: V, length: f32) V {
    return bagel.math.normalize(v) * splat(length);
}

/// A bike that faces +z over the middle between its wheels, `fat` for one with an engine.
pub fn bike(s: *Stage, colour: Colour, fat: bool) !Person {
    const r: f32 = if (fat) 0.34 else 0.36;
    var wheels = s.shape();
    for ([_]f32{ 0.6, -0.55 }) |z| try wheels.ring(.{ 0, r, z }, .{ 1, 0, 0 }, r - 0.03, if (fat) 0.055 else 0.028);
    var frame = s.shape();
    const thick: f32 = if (fat) 0.07 else 0.022;
    try frame.tube(&.{ .{ 0, r, -0.55 }, .{ 0, 0.42, -0.05 }, .{ 0, 0.86, 0.42 }, .{ 0, 0.88, -0.2 }, .{ 0, r, -0.55 } }, &.{thick});
    if (fat) try frame.ball(.{ 0, 0.55, 0 }, .{ 0.13, 0.22, 0.26 });
    var bits = s.shape();
    try bits.tube(&.{ .{ 0, r, 0.6 }, .{ 0, 0.98, 0.4 } }, &.{if (fat) 0.05 else 0.03});
    try bits.tube(&.{ .{ 0.37, 1.02, 0.42 }, .{ -0.37, 1.02, 0.42 } }, &.{0.016});
    try bits.tube(&.{ .{ 0, 0.92, -0.4 }, .{ 0, 0.94, -0.1 } }, &.{0.05});
    return .{ .parts = .{ try s.add(black, wheels), try s.add(colour, frame), try s.add(steel, bits), try s.add(black, try nothing(s)) } };
}

fn nothing(s: *Stage) !Shape {
    var it = s.shape();
    try it.ball(.{ 0, 0.5, 0 }, splat(0.001));
    return it;
}

/// The bars, front wheel and both arms of a bike's rider as he sees them, `drop` below and `ahead` of his eye.
pub fn bars(s: *Stage, sleeve: Colour, glove: Colour, colour: Colour, drop: f32, ahead: f32, wide: f32) !void {
    var dark = s.shape();
    try dark.tube(&.{ .{ -wide, -drop, -ahead + 0.07 }, .{ -0.2, -drop - 0.01, -ahead }, .{ 0.2, -drop - 0.01, -ahead }, .{ wide, -drop, -ahead + 0.07 } }, &.{0.017});
    try dark.tube(&.{ .{ 0, -drop, -ahead + 0.02 }, .{ 0, -drop - 0.02, -ahead + 0.1 } }, &.{0.03});
    try dark.ring(.{ 0, -drop - 0.72, -ahead - 0.28 }, .{ 1, 0, 0 }, 0.33, 0.032);
    try s.hold(black, dark);
    var paint = s.shape();
    try paint.tube(&.{ .{ 0, -drop - 0.05, -ahead }, .{ 0, -drop - 0.7, -ahead - 0.26 } }, &.{0.03});
    try paint.tube(&.{ .{ 0, -drop - 0.07, -ahead + 0.06 }, .{ 0, -drop - 0.35, 0.25 - ahead } }, &.{0.035});
    try s.hold(colour, paint);
    try arms(s, sleeve, glove, .{ .{ -wide + 0.07, -drop + 0.02, -ahead + 0.07 }, .{ wide - 0.07, -drop + 0.02, -ahead + 0.07 } });
}

/// Arms from beside the eye to both `hands`.
pub fn arms(s: *Stage, sleeve: Colour, glove: Colour, hands: [2]V) !void {
    var cloth = s.shape();
    var fists = s.shape();
    for (hands, [_]f32{ -1, 1 }) |hand, side| {
        const elbow = V{ side * (0.12 + @abs(hand[0])), hand[1] - 0.06, hand[2] * 0.35 };
        try cloth.tube(&.{ .{ side * 0.2, -0.28, 0.05 }, elbow, hand + (elbow - hand) * splat(0.22) }, &.{ 0.065, 0.055, 0.04 });
        try fists.ball(hand, .{ 0.05, 0.045, 0.06 });
        for (0..4) |f| {
            const x = hand[0] + 0.024 * (@as(f32, @floatFromInt(f)) - 1.5);
            try fists.tube(&.{ .{ x, hand[1] + 0.025, hand[2] - 0.03 }, .{ x, hand[1] - 0.02, hand[2] - 0.065 } }, &.{0.013});
        }
    }
    try s.hold(sleeve, cloth);
    try s.hold(glove, fists);
}

/// Skis with tips `up` metres off the ground they lie on, side by side along -z from the feet.
pub fn skis(s: *Stage, colour: Colour, apart: f32) ![2]usize {
    var out: [2]usize = undefined;
    for (&out, [_]f32{ -1, 1 }) |*part, side| {
        var ski = s.shape();
        for (0..12) |i| {
            const a = @as(f32, @floatFromInt(i)) / 11;
            const z = 0.75 - 1.8 * a;
            const lift = 0.16 * stage.smooth(0.8, 1.05, a);
            try ski.box(.{ side * apart, 0.02 + lift, z }, .{ 0.1 + 0.02 * @abs(a - 0.45), 0.012, 0.17 }, turned(0, 60 * stage.smooth(0.8, 1.15, a), 0));
        }
        part.* = try s.add(colour, ski);
    }
    return out;
}

/// Knees and boots of one who skis as he sees them, and his poles' hands.
pub fn skier(s: *Stage, trousers: Colour, jacket: Colour, glove: Colour, ski: Colour, hands: [2]V) !void {
    var legs = s.shape();
    var boots = s.shape();
    var planks = s.shape();
    for ([_]f32{ -1, 1 }) |side| {
        try legs.tube(&.{ .{ side * 0.12, -0.78, 0.0 }, .{ side * 0.14, -0.98, -0.42 }, .{ side * 0.13, -1.38, -0.22 } }, &.{ 0.1, 0.085, 0.08 });
        try boots.tube(&.{ .{ side * 0.13, -1.38, -0.2 }, .{ side * 0.13, -1.58, -0.24 }, .{ side * 0.13, -1.6, -0.36 } }, &.{0.065});
        for (0..14) |i| {
            const a = @as(f32, @floatFromInt(i)) / 13;
            try planks.box(.{ side * 0.13, -1.66 + 0.17 * stage.smooth(0.82, 1.05, a), 0.5 - 1.75 * a }, .{ 0.1 + 0.03 * @abs(a - 0.45), 0.014, 0.15 }, turned(0, 55 * stage.smooth(0.82, 1.15, a), 0));
        }
    }
    try s.hold(trousers, legs);
    try s.hold(black, boots);
    try s.hold(ski, planks);
    try arms(s, jacket, glove, hands);
    var poles = s.shape();
    for (hands, [_]f32{ -1, 1 }) |hand, side| try poles.tube(&.{ hand + V{ 0, 0.06, 0 }, hand + V{ side * 0.25, -0.75, 0.75 } }, &.{0.009});
    try s.hold(steel, poles);
}

/// A conifer 1 m tall.
fn conifer(s: *Stage) !Shape {
    var it = s.shape();
    for (0..7) |i| {
        const y = 0.12 + 0.125 * @as(f32, @floatFromInt(i));
        const c = [3]f32{ y, 0.17 * (1.08 - y), 0.2 };
        try it.sheet(9, 1, c, struct {
            fn at(k: [3]f32, u: f32, v: f32) V {
                const r = k[1] * (1 - v) * (1 + 0.25 * @sin(5 * std.math.tau * u));
                return .{ r * @cos(std.math.tau * u), k[0] + k[2] * v, -r * @sin(std.math.tau * u) };
            }
        }.at);
    }
    return it;
}

fn crown(s: *Stage) !Shape {
    var it = s.shape();
    for (0..7) |i| {
        const a: i32 = @intCast(i);
        try it.ball(.{ 0.22 * stage.hash(a, 1), 0.6 + 0.2 * stage.hash(a, 2), 0.22 * stage.hash(a, 3) }, .{ 0.24, 0.2, 0.24 });
    }
    return it;
}

/// `count` trees about (x, z) within `reach`, where `height` has the ground and `grows` allows one; `tall` metres, give or take.
pub fn trees(s: *Stage, kind: enum { conifer, broad }, colour: Colour, count: i32, x: f32, z: f32, reach: f32, tall: f32, comptime height: fn (f32, f32) f32, comptime grows: fn (f32, f32) bool) !void {
    const one = if (kind == .conifer) try conifer(s) else try crown(s);
    var all = s.shape();
    var i: i32 = 0;
    while (i < count) : (i += 1) {
        const px = x + reach * stage.hash(i, 11);
        const pz = z + reach * stage.hash(i, 23);
        if (!grows(px, pz)) continue;
        try all.copy(one, .{ .position = .{ px, height(px, pz) - 0.05 * tall, pz }, .scale = tall * (1 + 0.45 * stage.hash(i, 37)), .rotation = turned(180 * stage.hash(i, 41), 0, 0) });
    }
    if (all.indices.items.len > 0) _ = try s.add(colour, all);
}
pub fn anywhere(_: f32, _: f32) bool {
    return true;
}
