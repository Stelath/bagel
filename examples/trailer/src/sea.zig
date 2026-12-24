//! Shots on the sea, in its waves and under it.
const std = @import("std");
const bagel = @import("bagel");
const kit = @import("kit.zig");
const stage = @import("stage.zig");
const Stage = stage.Stage;
const V = stage.V;
const Colour = stage.Colour;
const smooth = stage.smooth;
const turned = stage.turned;
const splat = stage.splat;

/// The inside of a wave that breaks over the eye, its face at the left, its lip coming down at the right, open ahead.
fn barrel(s: *Stage, colour: Colour, foam: Colour) !void {
    const Tube = struct {
        fn at(_: void, u: f32, v: f32) V {
            const z = 4 - 13 * v;
            const a = (-385 + 235 * u) * std.math.rad_per_deg;
            const r = (1.75 + 0.5 * smooth(0.2, 0, v)) * (1 + 0.012 * @sin(60 * u + 9 * v));
            // It turns to the right as it runs, and its lip hangs lower the nearer it is.
            const bend = 0.012 * (z - 4) * (z - 4);
            return .{ bend * 0.4 - 0.2 + 1.35 * r * @cos(a), 0.35 + r * @sin(a) + 0.03 * stage.hills(9 * u, 14 * v), z };
        }
    };
    var wall = s.shape();
    try wall.sheet(120, 90, {}, Tube.at);
    _ = try s.add(colour, wall);
    var out = s.shape();
    try out.ground(0, -120, 1200, 160, struct {
        fn at(x: f32, z: f32) f32 {
            return -1.25 + 0.12 * stage.hills(x / 2, z / 2) + 0.5 * stage.noise(x / 30, z / 14);
        }
    }.at);
    _ = try s.add(colour, out);
    var white = s.shape();
    var i: i32 = 0;
    while (i < 160) : (i += 1) {
        const z = 1.5 - 9 * (1 + stage.hash(i, 1));
        try white.ball(.{ 1.7 + 0.5 * stage.hash(i, 2) - 0.02 * z, -1.15 + 0.3 * (1 + stage.hash(i, 3)), z }, splat(0.1 + 0.08 * stage.hash(i, 4)));
    }
    _ = try s.add(foam, white);
}

/// A surfer's board seen from on it: nose at `nose` in the camera's frame.
fn board(s: *Stage, nose: V, colour: Colour) !void {
    var it = s.shape();
    try it.sheet(10, 24, nose, struct {
        fn at(n: V, u: f32, v: f32) V {
            const half = 0.25 * @sqrt(std.math.clamp(v, 0, 1)) * (1.1 - 0.25 * v);
            const a = std.math.tau * u;
            return n + V{ half * @cos(a), 0.03 * @sin(a) - 0.16 * v, 1.5 * v };
        }
    }.at);
    try s.hold(colour, it);
}

pub fn duskBarrel(s: *Stage) !void {
    s.sun(4, 9, .{ .cirrus = 0.6 });
    s.environment.exposure_compensation = -1.2;
    s.environment.grade.white = .{ 0.55, 0.85, 1.5 };
    s.keys = &.{ .{ .at = .{ 0.1, 0, 0 }, .yaw = -2, .pitch = -2 }, .{ .frame = 55, .at = .{ 0.1, 0, -0.6 }, .yaw = -2, .pitch = -2 } };
    try barrel(s, .{ 0.02, 0.05, 0.09 }, .{ 0.5, 0.55, 0.6 });
    const surfer = try kit.person(s, .{ .top = kit.black, .legs = kit.black, .bare = true }, .crouched);
    const at = s.seen(0, 0.385, 0.62, 5.5);
    try surfer.put(s, .{ .position = at, .scale = 0.95, .rotation = turned(150, 0, 0) });
    var land = s.shape();
    try land.ball(.{ 90, -20, -700 }, .{ 330, 120, 60 });
    _ = try s.add(.{ 0.02, 0.03, 0.035 }, land);
}

pub fn brightBarrel(s: *Stage) !void {
    s.sun(150, 50, .{ .cloud_cover = 0.4, .cloud_depth = 6, .cloud_height = 1800, .cloud_size = 0.5 });
    s.keys = &.{ .{ .at = .{ 0, 0.2, 0 }, .yaw = -4, .pitch = -8 }, .{ .frame = 67, .at = .{ 0, 0.2, -1.5 }, .yaw = -4, .pitch = -8 } };
    try barrel(s, .{ 0.03, 0.36, 0.34 }, .{ 0.7, 0.8, 0.8 });
    try board(s, .{ -0.02, -0.75, -1.35 }, .{ 0.75, 0.85, 0.82 });
    try kit.arms(s, .{ 0.28, 0.15, 0.09 }, .{ 0.28, 0.15, 0.09 }, .{ .{ -0.75, 0.1, -0.7 }, .{ 0.05, -0.72, -0.7 } });
}

const low_sun: bagel.Weather = .{ .cloud_cover = 0.12, .cloud_depth = 6, .cloud_height = 900, .cloud_size = 0.4, .cirrus = 0.3 };

/// A dolphin about 2.4 m long along +z, arched.
fn dolphin(s: *Stage, arch: f32) !stage.Shape {
    var it = s.shape();
    try fish(&it, 2.4, 0.27, arch);
    return it;
}

/// A body `long` with a tail fin across (as whales have) and one on its back.
fn fish(it: *stage.Shape, comptime long: f32, comptime thick: f32, arch: f32) !void {
    try it.sheet(24, 40, arch, struct {
        fn at(bend: f32, u: f32, v: f32) V {
            const w = std.math.clamp(v, 0, 1);
            const z = long * (0.5 - w);
            const r = thick * @sqrt(@max(0, smooth(-0.02, 0.3, w))) * (1 - 0.88 * smooth(0.3, 0.95, w));
            const a = -std.math.tau * u;
            return .{ r * @cos(a), r * 1.08 * @sin(a) - bend * z * z / long, z };
        }
    }.at);
    const tail: V = .{ 0, -arch * long / 4, -long / 2 };
    try it.box(tail, .{ thick * 2.6, thick * 0.12, thick * 0.8 }, turned(0, -20 * arch, 0));
    try it.box(.{ 0, thick * 1.15, -0.05 * long }, .{ thick * 0.12, thick * 0.9, thick * 0.7 }, turned(0, 30, 0));
    for ([_]f32{ -1, 1 }) |side| try it.box(.{ side * thick * 1.2, -thick * 0.6, long * 0.2 - 0.2 * thick }, .{ thick * 1.3, thick * 0.1, thick * 0.55 }, turned(side * 30, 0, side * 28));
}

pub fn dolphinSurf(s: *Stage) !void {
    s.sun(22, 9, low_sun);
    s.environment.exposure_compensation = -0.8;
    s.sea = .{ .wind_speed = 7, .fetch = 9000, .swell = 0 };
    s.keys = &.{ .{ .at = .{ 0, 1.0, 0 }, .roll = -4 }, .{ .frame = 60, .at = .{ 0, 0.9, -0.7 }, .roll = 7, .yaw = -12, .pitch = 3 }, .{ .frame = 127, .at = .{ 0, 0.8, -1.5 }, .roll = 3, .yaw = -20, .pitch = 2 } };
    s.turns = &.{};
    var nose = s.shape();
    try nose.sheet(8, 12, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const half = 0.26 * std.math.clamp(v, 0, 1);
            const a = std.math.tau * u;
            return .{ 0.03 + half * @cos(a), -0.12 - 0.30 * v + 0.03 * @sin(a), -0.62 + 0.5 * v };
        }
    }.at);
    s.movers[0] = try s.add(.{ 0.6, 0.6, 0.62 }, nose);
    const one = try dolphin(s, 0.6);
    s.movers[1] = try s.add(.{ 0.05, 0.055, 0.065 }, one);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            // He slides off the board as it goes on.
            const gone = smooth(16, 44, t);
            try st.put(st.movers[0], .{ .position = e.at + bagel.math.rotate(e.turn, V{ 0.3 * gone, -0.9 * gone, 0 }), .scale = 1, .rotation = e.turn });
            // Two leaps, a second apart.
            const u = @mod(t - 74, 26) / 26;
            const up = t > 74 and t < 120;
            const from = st.seen(82, 0.37, 0.5, 26);
            try st.put(st.movers[1], .{ .position = .{ from[0] + 5 * u + (if (t > 100) @as(f32, 6) else 0), -1.6 + 9.6 * u * (1 - u), from[2] }, .scale = if (up) 1 else 0, .rotation = turned(-90, 60 - 120 * u, 0) });
        }
    }.move;
}

/// Water all about the eye, lit from above: its colour, metres one sees, and the sea floor's height if there is one.
fn below(s: *Stage, colour: Colour, clear: f32) void {
    s.sun(10, 62, .clear);
    const w = &s.environment.weather;
    w.fog_density = 1.1 / clear;
    w.fog_falloff = 4000;
    w.fog_tint = colour;
    s.environment.exposure = 15.3;
    s.environment.lens.shutter = 0;
    // shortcut: water's own colour laid over the picture, until the engine has light under water.
    s.environment.grade.white = colour * splat(1.5 / colour[2]);
}

pub fn sharkSchool(s: *Stage) !void {
    below(s, .{ 0.02, 0.5, 0.75 }, 34);
    s.keys = &.{ .{ .pitch = 24 }, .{ .frame = 61, .at = .{ 0.4, 0, -0.6 }, .pitch = 24 } };
    var one = s.shape();
    try shark(&one);
    const mesh = try s.app.addMesh(.{ .vertices = one.vertices.items, .indices = one.indices.items, .color = .{ 0.02, 0.05, 0.07 } });
    for (0..40) |i| s.movers[i] = try s.addAt(mesh, .{ .position = @splat(0), .scale = 1, .rotation = stage.no_turn });
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            for (st.movers, 0..) |part, i| {
                const n: i32 = @intCast(i);
                const at = V{ 15 * stage.hash(n, 1), 8 + 5.5 * stage.hash(n, 2), -17 + 8 * stage.hash(n, 3) };
                const way: f32 = if (stage.hash(n, 4) > -0.3) 1 else -1;
                const sway = 6 * @sin(0.18 * t + @as(f32, @floatFromInt(i)));
                try st.put(part, .{ .position = at + V{ 0.02 * way * t, 0, 0 }, .scale = 0.9 + 0.2 * stage.hash(n, 5), .rotation = turned(way * -80 + sway + 14 * stage.hash(n, 6), 0, 0) });
            }
        }
    }.move;
}

/// A hammerhead 3 m long that swims along +z.
fn shark(it: *stage.Shape) !void {
    const long = 3.0;
    try it.sheet(16, 30, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const w = std.math.clamp(v, 0, 1);
            const r = 0.27 * @sqrt(@max(0, smooth(-0.03, 0.35, w))) * (1 - 0.92 * smooth(0.3, 1, w));
            const a = -std.math.tau * u;
            return .{ r * 0.85 * @cos(a), r * @sin(a), long * (0.5 - w) };
        }
    }.at);
    try it.box(.{ 0, 0, 1.45 }, .{ 0.9, 0.07, 0.2 }, stage.no_turn);
    try it.box(.{ 0, 0.42, 0.45 }, .{ 0.03, 0.62, 0.26 }, turned(0, 28, 0));
    try it.box(.{ 0, 0.28, -1.62 }, .{ 0.03, 0.7, 0.2 }, turned(0, 35, 0));
    try it.box(.{ 0, -0.1, -1.5 }, .{ 0.03, 0.3, 0.16 }, turned(0, -35, 0));
    for ([_]f32{ -1, 1 }) |side| try it.box(.{ side * 0.42, -0.14, 0.62 }, .{ 0.6, 0.03, 0.24 }, turned(side * 25, 0, side * 18));
}

pub fn orca(s: *Stage) !void {
    below(s, .{ 0.05, 0.75, 0.75 }, 16);
    s.keys = &.{ .{ .pitch = 2 }, .{ .frame = 119, .at = .{ 0.6, 0.1, -0.6 }, .pitch = 4 } };
    // Head to the right.
    var i: usize = 0;
    for (0..2) |_| {
        var body = s.shape();
        try fish(&body, 6.2, 0.95, 0.12);
        var white = s.shape();
        for ([_]f32{ -1, 1 }) |side| {
            try white.ball(.{ side * 0.62, 0.42, 1.95 }, .{ 0.12, 0.13, 0.36 });
            try white.ball(.{ side * 0.3, -0.48, 1.9 }, .{ 0.48, 0.42, 1.15 });
        }
        s.movers[i] = try s.add(.{ 0.012, 0.014, 0.018 }, body);
        s.movers[i + 1] = try s.add(.{ 0.75, 0.78, 0.76 }, white);
        i += 2;
    }
    var weed = s.shape();
    var n: i32 = 0;
    while (n < 90) : (n += 1) {
        const x = 3.4 * stage.hash(n, 1);
        const z = -3.4 + 1.1 * stage.hash(n, 2);
        const lean = 0.25 * stage.hash(n, 3);
        try weed.tube(&.{ .{ x, -2.0, z }, .{ x + lean, -1.55, z }, .{ x + 2.4 * lean, -1.2 + 0.2 * stage.hash(n, 4), z } }, &.{ 0.05, 0.07, 0.02 });
    }
    _ = try s.add(.{ 0.16, 0.11, 0.015 }, weed);
    var glove = s.shape();
    const palm: V = .{ 0.22, -0.42, -0.62 };
    try glove.ball(palm, .{ 0.055, 0.07, 0.03 });
    for (0..4) |f| {
        const x = (@as(f32, @floatFromInt(f)) - 1.5) * 0.03;
        try glove.tube(&.{ palm + V{ x, 0.05, 0 }, palm + V{ 1.5 * x, 0.15, 0 } }, &.{0.014});
    }
    try glove.tube(&.{ palm + V{ 0.04, 0, 0 }, palm + V{ 0.11, 0.03, 0 } }, &.{0.015});
    s.movers[10] = try s.add(kit.black, glove);
    var sleeve = s.shape();
    try sleeve.tube(&.{ palm - V{ 0.02, 0.06, 0 }, palm - V{ 0.1, 0.4, -0.2 } }, &.{ 0.04, 0.06 });
    s.movers[11] = try s.add(.{ 0.6, 0.08, 0.04 }, sleeve);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            for ([_]f32{ 1, 0.42 }, 0..) |size, k| {
                const far: f32 = if (k == 0) 5.4 else 5.0;
                const at = if (k == 0) V{ -1.0 + 0.012 * t, 0.75 - 0.001 * t, -far } else V{ -2.3 + 0.012 * t, -0.55 - 0.003 * t, -far };
                for (0..2) |j| try st.put(st.movers[2 * k + j], .{ .position = at, .scale = size * 0.55, .rotation = turned(-102, 2 * @sin(t / 14), 6) });
            }
            // A hand comes up into the picture and goes.
            const e = st.eye(t);
            const up = smooth(38, 66, t) * smooth(86, 74, t);
            for (st.movers[10..12]) |part| try st.put(part, .{ .position = e.at + bagel.math.rotate(e.turn, V{ -0.05, 0.42 * up - 0.42, 0 }), .scale = 1, .rotation = e.turn });
        }
    }.move;
}

/// A humpback 13 m long, head along +z.
fn humpback(s: *Stage, dark: usize, white: usize) !void {
    var body = s.shape();
    try fish(&body, 13, 1.6, 0.25);
    for ([_]f32{ -1, 1 }) |side| try body.tube(&.{ .{ side * 1.2, -0.6, 2.6 }, .{ side * 2.8, -1.4, 1.6 }, .{ side * 4.2, -1.9, 0.2 } }, &.{ 0.3, 0.38, 0.12 });
    s.movers[dark] = try s.add(.{ 0.03, 0.035, 0.042 }, body);
    var throat = s.shape();
    try throat.ball(.{ 0, -0.75, 3.0 }, .{ 1.15, 0.85, 2.9 });
    s.movers[white] = try s.add(.{ 0.5, 0.52, 0.54 }, throat);
}

pub fn whaleBelow(s: *Stage) !void {
    below(s, .{ 0.015, 0.16, 0.85 }, 42);
    s.environment.exposure = 12.6;
    s.keys = &.{ .{ .pitch = 6 }, .{ .frame = 48, .at = .{ 0, 0.4, -2 }, .pitch = 6 } };
    try humpback(s, 0, 1);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const u = t / 48;
            const at = V{ 0.5 - 0.6 * u, 0.6 + 1.2 * u, -19 + 7.5 * u };
            for (st.movers[0..2]) |part| try st.put(part, .{ .position = at, .scale = 0.62, .rotation = turned(40, 48 + 26 * u, 0) });
        }
    }.move;
}

const grey: bagel.Weather = .{ .cloud_cover = 0.92, .cloud_depth = 22, .cloud_height = 900, .cloud_thickness = 400, .cloud_size = 0.7, .fog_density = 0.0009, .fog_falloff = 200 };

pub fn whaleBreach(s: *Stage) !void {
    s.sun(15, 38, grey);
    s.environment.grade.saturation = 0.35;
    s.sea = .{ .wind_speed = 9, .fetch = 12000, .swell = 0 };
    s.keys = &.{ .{ .at = .{ 0, 0.35, 0 }, .pitch = 4 }, .{ .frame = 60, .at = .{ 0.2, 0.4, -0.4 }, .pitch = 5, .roll = -2 }, .{ .frame = 193, .at = .{ 0.5, 0.45, -1 }, .pitch = 4, .roll = 3 } };
    s.turns = &.{};
    try humpback(s, 0, 1);
    try humpback(s, 2, 3);
    var burst = s.shape();
    var i: i32 = 0;
    while (i < 90) : (i += 1) {
        const a = 3.14159 * (0.5 + 0.5 * stage.hash(i, 1));
        const r = 3.2 + 2.6 * stage.hash(i, 2);
        try burst.ball(.{ 1.6 * r * @cos(a), 0.9 * r * @sin(a), 1.4 * stage.hash(i, 3) }, splat(0.7 + 0.4 * stage.hash(i, 4)));
    }
    s.movers[4] = try s.add(.{ 0.8, 0.82, 0.84 }, burst);
    s.move = struct {
        /// Out of the water and over on its back, `long` frames in all, seen `far` away towards `x` of the picture at `when`.
        fn leap(st: *Stage, first: usize, t: f32, when: f32, x: f32, far: f32) !void {
            const u = (t - when) / 90;
            const foot = st.seen(when + 20, x, 0.5, far);
            const out = u > -0.05 and u < 1.05;
            for (st.movers[first .. first + 2]) |part| try st.put(part, .{ .position = .{ foot[0] + 7 * u, -5.5 + 34 * u * (1 - u), foot[2] }, .scale = if (out) 1 else 0, .rotation = turned(-90, 62 - 78 * u, 70 * u) });
        }
        fn move(st: *Stage, t: f32) !void {
            try leap(st, 0, t, -10, 0.45, 17);
            try leap(st, 2, t, 76, 0.13, 40);
            const u = std.math.clamp((t - 52) / 46, 0, 1);
            const at = st.seen(60, 0.55, 0.55, 17);
            try st.put(st.movers[4], .{ .position = .{ at[0], -1.5 + 2.2 * u - 2 * u * u, at[2] }, .scale = if (u > 0 and u < 1) 0.3 + 1.0 * @sqrt(u) else 0, .rotation = stage.no_turn });
        }
    }.move;
}

pub fn dolphinPod(s: *Stage) !void {
    s.sun(8, 38, .clear);
    s.sea = .{ .wind_speed = 3.5, .fetch = 5000, .swell = 0 };
    s.keys = &.{ .{ .at = .{ 0, 2.1, 0 }, .pitch = -8 }, .{ .frame = 123, .at = .{ 0.5, 1.6, -26 }, .pitch = -8 } };
    const rider = try kit.person(s, .{ .top = .{ 0.02, 0.02, 0.025 }, .legs = .{ 0.06, 0.07, 0.1 }, .head = .{ 0.05, 0.06, 0.1 } }, .crouched);
    @memcpy(s.movers[0..4], &rider.parts);
    var deck = s.shape();
    try deck.ball(.{ 0, 0, 0 }, .{ 0.27, 0.05, 0.85 });
    s.movers[4] = try s.add(.{ 0.8, 0.82, 0.8 }, deck);
    for (5..11) |i| s.movers[i] = try s.add(.{ 0.06, 0.07, 0.09 }, try dolphin(s, 0.5));
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            const away = smooth(10, 50, t);
            // Beside the eye, then left behind.
            const at = V{ e.at[0] - 1.55 - 2.2 * away, 0.55, e.at[2] - 1.75 + 1.9 * away };
            for (st.movers[0..4]) |part| try st.put(part, .{ .position = at, .scale = 1, .rotation = turned(160, 0, -6) });
            try st.put(st.movers[4], .{ .position = at - V{ 0, 0.02, 0 }, .scale = 1, .rotation = turned(20, 4, -6) });
            for (st.movers[5..11], 0..) |part, i| {
                const n: i32 = @intCast(i);
                const u = @mod(t / 30 + 0.5 + 0.5 * stage.hash(n, 1), 1);
                const x = 0.5 + 4.2 * stage.hash(n, 2);
                try st.put(part, .{ .position = .{ x, -1.0 + 5.2 * u * (1 - u), e.at[2] - 10 - 3.5 * stage.hash(n, 3) - 3 * u }, .scale = 0.8, .rotation = turned(180 + 10 * stage.hash(n, 4), 38 - 76 * u, 0) });
            }
        }
    }.move;
}

pub fn seabed(s: *Stage) !void {
    below(s, .{ 0.04, 0.8, 0.72 }, 15);
    s.keys = &.{ .{ .pitch = 3 }, .{ .frame = 56, .at = .{ 0.1, 0.05, 0.1 }, .pitch = 3 } };
    var sand = s.shape();
    try sand.ground(0, -10, 120, 160, struct {
        fn at(x: f32, z: f32) f32 {
            return -1.25 + 0.05 * stage.hills(x / 1.2, z / 0.7);
        }
    }.at);
    _ = try s.add(.{ 0.5, 0.46, 0.36 }, sand);
    var fishes = s.shape();
    var i: i32 = 0;
    while (i < 26) : (i += 1) {
        const at = s.seen(0, 0.5 + 0.48 * stage.hash(i, 1), 0.4 + 0.33 * stage.hash(i, 2), 2.6 + 1.6 * stage.hash(i, 3));
        var one = s.shape();
        try one.ball(.{ 0, 0, 0.02 }, .{ 0.035, 0.05, 0.11 });
        try one.box(.{ 0, 0, -0.12 }, .{ 0.008, 0.07, 0.05 }, stage.no_turn);
        try fishes.copy(one, .{ .position = at, .scale = 1.1, .rotation = turned(90 + 60 * stage.hash(i, 4), 0, 0) });
    }
    _ = try s.add(.{ 0.05, 0.05, 0.04 }, fishes);
    const diver = try kit.person(s, .{ .top = .{ 0.55, 0.6, 0.6 }, .legs = .{ 0.5, 0.55, 0.55 }, .head = .{ 0.05, 0.04, 0.04 } }, .{ .hand = .{ .{ 0.1, 1.25, 0.7 }, .{ -0.5, 1.0, 0.1 } }, .elbow = .{ .{ 0.25, 1.25, 0.35 }, .{ -0.42, 1.2, 0 } } });
    try diver.put(s, .{ .position = s.seen(0, 0.54, 0.98, 1.9) - V{ 0, 0.35, 0.3 }, .scale = 0.95, .rotation = turned(0, 24, 0) });
    try s.hold(.{ 0.02, 0.02, 0.02 }, try stick(s, .{ 0.03, -0.5, -0.45 }, .{ 0.08, -0.3, -1.4 }));
}

fn stick(s: *Stage, a: V, b: V) !stage.Shape {
    var it = s.shape();
    try it.tube(&.{ a, b }, &.{ 0.03, 0.012 });
    return it;
}

pub fn surfLaugh(s: *Stage) !void {
    s.sun(-60, 40, .{ .cirrus = 0.3 });
    s.sea = .{ .wind_speed = 6, .fetch = 6000, .swell = 0 };
    s.keys = &.{ .{ .at = .{ 0, 0.75, 0 }, .roll = 14, .pitch = 2 }, .{ .frame = 24, .at = .{ 0, 0.7, 0.2 }, .roll = 10, .pitch = 2 } };
    const man = try kit.person(s, .{ .top = kit.skin, .legs = kit.black, .head = kit.skin, .bare = true }, .{ .elbow = .{ .{ 0.45, 1.25, 0.15 }, .{ -0.3, 1.2, 0.2 } }, .hand = .{ .{ 0.42, 1.6, 0.45 }, .{ -0.3, 1.1, 0.7 } } });
    try man.put(s, .{ .position = .{ 0.0, -0.95, -0.85 }, .scale = 1, .rotation = turned(0, 6, 0) });
}

pub fn kayak(s: *Stage) !void {
    s.sun(20, 40, .{ .cloud_cover = 0.8, .cloud_depth = 14, .cloud_height = 900, .cloud_thickness = 500 });
    s.keys = &.{ .{ .at = .{ 0, 0, 0 }, .pitch = -12, .yaw = 6 }, .{ .frame = 26, .at = .{ 0.4, -0.6, -4.5 }, .pitch = -12, .yaw = 6 }, .{ .frame = 48, .at = .{ 0.6, -1.9, -8.5 }, .pitch = -24, .yaw = 6 } };
    const H = struct {
        fn water(x: f32, z: f32) f32 {
            return -0.85 + 0.16 * z * smooth(0, 20, -z) + 0.3 * stage.hills(x / 1.6, z / 1.6);
        }
        fn banks(x: f32, z: f32) f32 {
            const side = @max(-x - 2.8, x - 5.5);
            // Rock in level layers.
            const step = @floor(1.4 * side) + smooth(0.6, 1, 1.4 * side - @floor(1.4 * side));
            return -2.4 + 0.10 * z + @min(1.0 * step, 5) + 0.35 * @max(side - 6, 0) + 0.12 * stage.hills(x / 4, z);
        }
        fn grows(x: f32, z: f32) bool {
            return @max(-x - 2.8, x - 5.5) > 6 and z < 5;
        }
    };
    var foam = s.shape();
    try foam.ground(0, -8, 90, 200, H.water);
    _ = try s.add(.{ 0.72, 0.76, 0.76 }, foam);
    var stone = s.shape();
    try stone.ground(0, -20, 220, 240, H.banks);
    _ = try s.add(.{ 0.07, 0.05, 0.035 }, stone);
    try kit.trees(s, .conifer, kit.pine, 420, 0, -40, 60, 8, H.banks, H.grows);
    var boat = s.shape();
    try boat.sheet(20, 24, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const w = std.math.clamp(v, 0, 1);
            const a = std.math.tau * u;
            const half = 0.33 * smooth(-0.15, 0.75, w);
            return .{ 0.18 + half * @cos(a), -0.62 + 0.13 * @sin(a) + 0.12 * (1 - w) * (1 - w), -1.75 + 1.9 * w };
        }
    }.at);
    try s.hold(.{ 0.65, 0.4, 0.005 }, boat);
    var apron = s.shape();
    try apron.ball(.{ 0.18, -0.52, -0.45 }, .{ 0.27, 0.06, 0.6 });
    var shaft = s.shape();
    try shaft.tube(&.{ .{ -0.62, -0.3, -0.75 }, .{ 0.7, -0.62, -0.35 } }, &.{0.016});
    try s.hold(kit.black, apron);
    try s.hold(kit.black, shaft);
    var blade = s.shape();
    try blade.ball(.{ -0.74, -0.24, -0.78 }, .{ 0.17, 0.09, 0.02 });
    try s.hold(.{ 0.05, 0.3, 0.03 }, blade);
    try kit.arms(s, .{ 0.02, 0.02, 0.02 }, .{ 0.4, 0.12, 0.05 }, .{ .{ -0.3, -0.4, -0.62 }, .{ 0.48, -0.55, -0.4 } });
}

pub fn greatFalls(s: *Stage) !void {
    s.sun(-140, 48, .{ .cloud_cover = 0.35, .cloud_depth = 8, .cloud_height = 1400, .cloud_thickness = 300, .cloud_size = 0.7 });
    s.keys = &.{ .{ .pitch = 6, .yaw = 4 }, .{ .frame = 63, .at = .{ -1, 0.5, -7 }, .pitch = 6, .yaw = 4 } };
    // A horseshoe of falling water round the right and the far end, mist below.
    const Curtain = struct {
        fn at(_: void, u: f32, v: f32) V {
            const a = (-95 + 200 * u) * std.math.rad_per_deg;
            const rib = 0.35 * stage.hills(60 * u, 1.5 * v) + 0.2 * stage.noise(200 * u, 4 * v);
            const fall = 1.8 * @sqrt(std.math.clamp(v, 0, 1));
            const r = 78 - fall - rib;
            return .{ -65 + r * @cos(a), 9 - 42 * v, -34 + r * @sin(a) };
        }
    };
    var sheet = s.shape();
    try sheet.sheet(600, 60, {}, Curtain.at);
    try sheet.sheet(200, 6, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const a = (-95 + 200 * (1 - u)) * std.math.rad_per_deg;
            const r = 78 + 160 * v;
            return .{ -65 + r * @cos(a), 9 + 0.25 * stage.hills(r / 6, 40 * u), -34 + r * @sin(a) };
        }
    }.at);
    _ = try s.add(.{ 0.22, 0.5, 0.44 }, sheet);
    var mist = s.shape();
    try mist.ground(-40, -40, 400, 200, struct {
        fn at(x: f32, z: f32) f32 {
            return -5.5 + 3.2 * @abs(stage.hills(x / 14, z / 14)) + 1.2 * stage.hills(x / 4, z / 4);
        }
    }.at);
    _ = try s.add(.{ 0.85, 0.87, 0.87 }, mist);
}

pub fn forestPool(s: *Stage) !void {
    s.sun(120, 55, .clear);
    s.keys = &.{ .{ .pitch = -10, .yaw = 4 }, .{ .frame = 26, .at = .{ 0, 0.4, -2.4 }, .pitch = -20, .yaw = 4 }, .{ .frame = 61, .at = .{ 0, 0.2, -2.8 }, .pitch = -30, .yaw = 4 } };
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const d = @sqrt((x - 0.6) * (x - 0.6) + (z + 8.5) * (z + 8.5));
            const wall = smooth(5.2, 7.2, d + 0.5 * stage.noise(x / 2, z / 2));
            return -9.3 + wall * (6 + 7 * smooth(0, -10, z) + 1.5 * stage.hills(x / 5, z / 5));
        }
        fn grows(x: f32, z: f32) bool {
            const d = @sqrt((x - 0.6) * (x - 0.6) + (z + 8.5) * (z + 8.5));
            return d > 8.5 and (x * x + z * z) > 9;
        }
    };
    var bank = s.shape();
    try bank.ground(0, -6, 80, 240, H.at);
    _ = try s.add(.{ 0.13, 0.1, 0.07 }, bank);
    var pool = s.shape();
    try pool.ground(0.6, -8.5, 13, 60, struct {
        fn at(x: f32, z: f32) f32 {
            return -8.3 + 0.03 * stage.hills(x * 2, z * 2);
        }
    }.at);
    _ = try s.add(.{ 0.012, 0.035, 0.04 }, pool);
    var ledge = s.shape();
    try ledge.ball(.{ -0.3, -2.4, 0.1 }, .{ 1.5, 0.75, 1.1 });
    _ = try s.add(.{ 0.2, 0.17, 0.12 }, ledge);
    try kit.trees(s, .broad, .{ 0.035, 0.085, 0.015 }, 900, 0, -8, 26, 3, H.at, H.grows);
    var fall = s.shape();
    try fall.tube(&.{ .{ 2.8, -2.2, -2.4 }, .{ 2.3, -4, -4.2 }, .{ 1.6, -8.2, -6 } }, &.{ 0.35, 0.5, 0.9 });
    _ = try s.add(.{ 0.8, 0.84, 0.86 }, fall);
    const boy = try kit.person(s, .{ .top = kit.skin, .legs = .{ 0.03, 0.03, 0.035 }, .head = .{ 0.25, 0.15, 0.08 }, .bare = true }, .spread);
    @memcpy(s.movers[0..4], &boy.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const u = @max(0, t - 8) / 30;
            const at = V{ -1.05 + 0.6 * u, -1.65 + 0.9 * u - 1.55 * u * u, -1.9 - 3.0 * u };
            for (st.movers[0..4]) |part| try st.put(part, .{ .position = at, .scale = 0.92, .rotation = turned(-20 + 25 * u, -6 * u, 0) });
        }
    }.move;
}
