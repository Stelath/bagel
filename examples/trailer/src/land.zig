//! Shots on dirt, roads and trails, and in towns.
const std = @import("std");
const bagel = @import("bagel");
const kit = @import("kit.zig");
const stage = @import("stage.zig");
const Stage = stage.Stage;
const Key = stage.Key;
const V = stage.V;
const Colour = stage.Colour;
const smooth = stage.smooth;
const turned = stage.turned;
const splat = stage.splat;

const ochre: Colour = .{ 0.36, 0.17, 0.05 };
const dirt: Colour = .{ 0.24, 0.15, 0.09 };
const grass: Colour = .{ 0.09, 0.14, 0.03 };
const leaf: Colour = .{ 0.04, 0.09, 0.02 };
const red_earth: Colour = .{ 0.3, 0.11, 0.05 };
const tarmac: Colour = .{ 0.12, 0.115, 0.11 };
const broken: bagel.Weather = .{ .cloud_cover = 0.35, .cloud_depth = 9, .cloud_height = 1500, .cloud_thickness = 400, .cloud_size = 0.6, .cirrus = 0.3 };

const Height = fn (f32, f32) f32;

fn lay(s: *Stage, colour: Colour, x: f32, z: f32, size: f32, n: u32, comptime height: Height) !void {
    var it = s.shape();
    try it.ground(x, z, size, n, height);
    _ = try s.add(colour, it);
}

/// Keys that follow `height` along -z, `eye` over it, at `pace` metres a frame, bending as `aside` says.
fn ride(s: *Stage, comptime height: Height, comptime aside: fn (f32) f32, count: usize, pace: f32, eye: f32, pitch: f32) !void {
    const keys = try s.a.alloc(Key, count);
    for (keys, 0..) |*k, i| {
        const f = 10 * @as(f32, @floatFromInt(i));
        const z = -pace * f;
        k.* = .{ .frame = f, .at = .{ aside(z), height(aside(z), z) + eye, z }, .pitch = pitch };
    }
    s.keys = keys;
}
fn straight(_: f32) f32 {
    return 0;
}

pub fn dirtEdge(s: *Stage) !void {
    s.sun(100, 22, .clear);
    s.keys = &.{ .{ .pitch = -32 }, .{ .frame = 71, .at = .{ 0, 0, -0.35 }, .pitch = -34 } };
    const H = struct {
        fn edge(x: f32, z: f32) f32 {
            const d = @max(0, -z - 1.1 - 0.35 * stage.noise(x, 2) + 0.35 * @max(x, 0));
            return -1.7 - 1.6 * d * smooth(0, 1.2, d) + 0.35 * @max(x - 0.5, 0) + 0.12 * stage.hills(x * 1.2, z * 1.2);
        }
        fn floor(x: f32, z: f32) f32 {
            return -26 + 0.5 * stage.hills(x / 12, z / 12) + 5 * smooth(120, 260, -z);
        }
        fn field(x: f32, z: f32) f32 {
            return floor(x, z) - 1 + 2 * smooth(95, 110, -z + 25 * stage.noise(x / 50, z / 50));
        }
        fn grows(_: f32, z: f32) bool {
            return z < -110;
        }
        fn brush(x: f32, z: f32) bool {
            return z < 0 and z > -3.4 and (x < -1.3 or x > 2.2);
        }
    };
    try lay(s, .{ 0.27, 0.1, 0.04 }, 0, 0, 90, 220, H.edge);
    try lay(s, .{ 0.3, 0.19, 0.11 }, 0, -80, 700, 200, H.floor);
    try lay(s, grass, 0, -80, 700, 200, H.field);
    try kit.trees(s, .broad, leaf, 500, 0, -200, 150, 8, H.field, H.grows);
    try kit.trees(s, .broad, .{ 0.09, 0.11, 0.03 }, 160, 0, -1.5, 4.5, 0.5, H.edge, H.brush);
    var legs = s.shape();
    for ([_]f32{ -0.13, 0.13 }) |x| try legs.tube(&.{ .{ x, -0.75, 0.02 }, .{ x * 1.1, -1.1, -0.22 }, .{ x, -1.5, -0.12 } }, &.{ 0.11, 0.09, 0.07 });
    try s.hold(.{ 0.7, 0.69, 0.66 }, legs);
    var boots = s.shape();
    for ([_]f32{ -0.13, 0.13 }) |x| try boots.tube(&.{ .{ x, -1.6, -0.12 }, .{ x, -1.6, -0.36 } }, &.{0.055});
    try s.hold(kit.black, boots);
    try kit.arms(s, .{ 0.7, 0.69, 0.66 }, .{ 0.7, 0.69, 0.66 }, .{ .{ -0.5, -0.62, -0.32 }, .{ 0.5, -0.8, -0.1 } });
}

pub fn ropeSwing(s: *Stage) !void {
    s.sun(-75, 26, .clear);
    s.keys = &.{ .{ .pitch = -8 }, .{ .frame = 58, .at = .{ 0, 0, -0.1 }, .pitch = -8 } };
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return -150 + 230 * smooth(400, 2600, -z) + 40 * stage.hills(x / 300, z / 300) + 110 * smooth(60, 0, -z);
        }
        fn grows(x: f32, z: f32) bool {
            return stage.noise(x / 60, z / 60) > 0;
        }
        fn near(x: f32, z: f32) f32 {
            return -5.5 + 0.5 * z + 0.3 * stage.hills(x, z);
        }
        fn close(_: f32, z: f32) bool {
            return z < -4;
        }
    };
    try lay(s, .{ 0.055, 0.1, 0.03 }, 0, -1200, 6000, 240, H.at);
    try kit.trees(s, .broad, leaf, 1400, 0, -520, 460, 14, H.at, H.grows);
    try kit.trees(s, .broad, leaf, 160, 0, -9, 9, 2.6, H.near, H.close);
    var trunk = s.shape();
    try trunk.tube(&.{ s.seen(0, 0.02, 1.0, 3.2), s.seen(0, 0.14, 0.5, 3), s.seen(0, 0.33, -0.1, 3) }, &.{ 0.22, 0.2, 0.16 });
    try trunk.tube(&.{ s.seen(0, 0.72, 0.35, 3), s.seen(0, 1.05, 0.2, 2.8) }, &.{ 0.03, 0.07 });
    _ = try s.add(.{ 0.2, 0.13, 0.08 }, trunk);
    var leaves = s.shape();
    var i: i32 = 0;
    while (i < 60) : (i += 1) try leaves.ball(s.seen(0, 0.84 + 0.17 * stage.hash(i, 1), 0.18 + 0.28 * stage.hash(i, 2), 3 + 0.8 * stage.hash(i, 3)), .{ 0.16, 0.05, 0.14 });
    _ = try s.add(leaf, leaves);
    var bar = s.shape();
    try bar.tube(&.{ .{ -0.3, 0.02, -0.72 }, .{ 0.32, -0.04, -0.72 } }, &.{0.017});
    try s.hold(kit.black, bar);
    var rope = s.shape();
    try rope.tube(&.{ .{ -0.28, 0.02, -0.72 }, .{ 0.02, 0.34, -0.74 }, .{ 0.3, -0.03, -0.72 } }, &.{0.011});
    try rope.tube(&.{ .{ 0.02, 0.34, -0.74 }, .{ 0.03, 1.6, -0.8 } }, &.{0.013});
    try s.hold(.{ 0.4, 0.33, 0.22 }, rope);
    var arm = s.shape();
    try arm.tube(&.{ .{ 0.34, -0.7, -0.1 }, .{ 0.32, -0.36, -0.42 }, .{ 0.18, -0.02, -0.7 } }, &.{ 0.075, 0.055, 0.035 });
    try arm.ball(.{ 0.17, -0.01, -0.71 }, .{ 0.05, 0.05, 0.045 });
    try s.hold(kit.skin, arm);
    var other = s.shape();
    try other.tube(&.{ .{ -0.34, -0.7, -0.1 }, .{ -0.32, -0.36, -0.42 }, .{ -0.12, 0.0, -0.7 } }, &.{ 0.075, 0.055, 0.035 });
    try other.ball(.{ -0.12, 0.01, -0.71 }, .{ 0.05, 0.05, 0.045 });
    s.movers[0] = try s.add(kit.skin, other);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            const off = V{ -0.35, -0.9, 0.2 } * splat(1 - smooth(6, 36, t));
            try st.put(st.movers[0], .{ .position = e.at + bagel.math.rotate(e.turn, off), .scale = 1, .rotation = e.turn });
        }
    }.move;
}

pub fn eagle(s: *Stage) !void {
    s.sun(70, 40, .{ .cloud_cover = 0.2, .cloud_depth = 4, .cloud_height = 2200, .cirrus = 0.7 });
    s.keys = &.{.{ .pitch = 5 }};
    const H = struct {
        fn far(x: f32, z: f32) f32 {
            const e = smooth(-400, 1200, x);
            return -700 + smooth(200, 1700, -z) * (650 + 1000 * e) * (0.5 + 0.3 * stage.ridges(x / 700, z / 700));
        }
        fn white(x: f32, z: f32) f32 {
            return far(x, z) - 40 + 0.19 * @max(0, far(x, z) - 60 + 60 * stage.hills(x / 90, z / 90));
        }
        fn grows(x: f32, z: f32) bool {
            return far(x, z) < 250 and z < -300;
        }
        fn slab(x: f32, z: f32) f32 {
            return -0.62 - 0.17 * x + 0.10 * stage.hills(x, z) - 1.5 * smooth(2.6, 4.0, -z) - 1.4 * smooth(1.6, 2.6, x);
        }
    };
    try lay(s, .{ 0.09, 0.09, 0.085 }, 0, -1500, 5000, 240, H.far);
    try lay(s, kit.snow, 0, -1500, 5000, 240, H.white);
    try kit.trees(s, .conifer, kit.pine, 5000, 200, -1100, 900, 26, H.far, H.grows);
    try lay(s, .{ 0.3, 0.25, 0.2 }, 0, 0, 24, 200, H.slab);
    var body = s.shape();
    try body.tube(&.{ .{ 0, 0.15, -0.28 }, .{ 0, 0.3, 0 }, .{ 0, 0.52, 0.12 } }, &.{ 0.07, 0.125, 0.06 });
    try body.ball(.{ 0, 0.6, 0.17 }, .{ 0.045, 0.05, 0.06 });
    try body.box(.{ 0, 0.06, -0.42 }, .{ 0.24, 0.02, 0.3 }, turned(0, 20, 0));
    s.movers[0] = try s.add(.{ 0.05, 0.028, 0.015 }, body);
    for (1..3) |k| {
        const side: f32 = if (k == 1) 1 else -1;
        var wing = s.shape();
        for (0..14) |i| {
            const a = @as(f32, @floatFromInt(i)) / 13;
            // Pinions, longest at the tip.
            const root = V{ side * (0.05 + 0.72 * a), 0.02, 0.05 };
            const out = V{ side * (0.15 + 0.5 * a), 0, -0.42 + 0.12 * a };
            try wing.box(root + out * splat(0.5), .{ 0.075, 0.008, bagel.math.length(out) }, turned(side * std.math.atan2(@abs(out[0]), -out[2]) / std.math.rad_per_deg, 0, 0));
        }
        try wing.tube(&.{ .{ 0, 0, 0.05 }, .{ side * 0.4, 0.02, 0.1 }, .{ side * 0.8, 0, 0.04 } }, &.{ 0.06, 0.04, 0.02 });
        s.movers[k] = try s.add(.{ 0.075, 0.045, 0.025 }, wing);
    }
    var feet = s.shape();
    for ([_]f32{ -0.06, 0.06 }) |x| try feet.tube(&.{ .{ x, 0.18, 0.02 }, .{ x, 0.02, 0.06 }, .{ x, 0.0, 0.14 } }, &.{0.014});
    s.movers[3] = try s.add(.{ 0.5, 0.33, 0.03 }, feet);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            // He comes down on the rock in the first third, then folds his wings.
            const in = 1 - smooth(0, 20, t);
            const at = V{ 0.18 + 0.15 * smooth(18, 60, t), -0.68, -1.25 } + V{ -0.1, 0.18, -0.1 } * splat(in);
            const body_turn = turned(155, -25 * in - 5, 0);
            for ([_]usize{ 0, 3 }) |k| try st.put(st.movers[k], .{ .position = at, .scale = 0.95, .rotation = body_turn });
            const beat = 38 - 40 * smooth(4, 22, t) + 45 * smooth(24, 36, t);
            for (1..3) |k| {
                const side: f32 = if (k == 1) 1 else -1;
                try st.put(st.movers[k], .{ .position = at + bagel.math.rotate(body_turn, V{ side * 0.08, 0.42, 0.05 }) * splat(0.95), .scale = 0.95, .rotation = stage.times(body_turn, stage.turned(0, 62, side * -beat)) });
            }
        }
    }.move;
}

pub fn flowerTrail(s: *Stage) !void {
    s.sun(110, 45, broken);
    const H = struct {
        fn aside(z: f32) f32 {
            return 3.2 * @sin(z / 13);
        }
        fn at(x: f32, z: f32) f32 {
            const d = x - aside(z);
            return 0.08 * z + 0.35 * d * smooth(1, 8, @abs(d)) + 0.25 * smooth(0.8, 2.5, @abs(d)) * (1 + stage.hills(x, z)) - 90 * smooth(60, 260, -x - 0.2 * z);
        }
        fn path(x: f32, z: f32) f32 {
            return at(x, z) + 0.06 - 0.35 * smooth(0.7, 1.4, @abs(x - aside(z)));
        }
        fn grows(x: f32, z: f32) bool {
            return @abs(x - aside(z)) > 4;
        }
        fn beside(x: f32, z: f32) bool {
            return @abs(x - aside(z)) > 1.7;
        }
        fn far(x: f32, z: f32) f32 {
            return -260 + 420 * smooth(500, 2600, @sqrt(x * x + z * z)) * (0.3 + 0.5 * stage.ridges(x / 900, z / 900));
        }
    };
    try ride(s, H.at, H.aside, 13, 0.32, 1.45, -8);
    try lay(s, grass, 0, -30, 420, 260, H.at);
    var way = s.shape();
    try way.sheet(8, 240, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const z = 5 - 80 * v;
            const x = H.aside(z) + 1.7 * (u - 0.5);
            return .{ x, H.path(x, z), z };
        }
    }.at);
    _ = try s.add(.{ 0.3, 0.25, 0.19 }, way);
    try lay(s, .{ 0.09, 0.12, 0.07 }, 0, 0, 6000, 200, H.far);
    try kit.trees(s, .conifer, kit.pine, 260, 0, -45, 55, 4.5, H.at, H.grows);
    try kit.trees(s, .broad, leaf, 900, 0, -35, 40, 0.8, H.at, H.beside);
    try kit.trees(s, .conifer, .{ 0.45, 0.08, 0.3 }, 1600, 0, -35, 40, 0.9, H.at, H.beside);
    try kit.bars(s, kit.skin, kit.skin, .{ 0.3, 0.31, 0.33 }, 0.36, 0.47, 0.38);
    const rider = try kit.person(s, .{ .top = .{ 0.7, 0.66, 0.58 }, .legs = kit.black, .head = .{ 0.6, 0.6, 0.58 } }, .riding);
    const bike = try kit.bike(s, .{ 0.03, 0.03, 0.035 }, false);
    @memcpy(s.movers[0..4], &rider.parts);
    @memcpy(s.movers[4..8], &bike.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const z = -0.32 * t - 6.5;
            const x = H.aside(z);
            const way_ = std.math.atan((H.aside(z - 0.5) - x) / 0.5) / std.math.rad_per_deg;
            for (st.movers[0..8]) |part| try st.put(part, .{ .position = .{ x, H.at(x, z) + 0.05, z }, .scale = 1, .rotation = turned(180 + way_, 0, 0) });
        }
    }.move;
}

pub fn dogTrail(s: *Stage) !void {
    s.sun(40, 35, .{ .cloud_cover = 1, .cloud_depth = 16, .fog_density = 0.012, .fog_falloff = 80 });
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return 0.02 * z + 0.12 * smooth(0.6, 1.5, @abs(x)) + 0.12 * stage.hills(x / 2, z / 2) - 0.12 * @max(@abs(x) - 5, 0);
        }
        fn path(x: f32, z: f32) f32 {
            return at(x, z) + 0.05 - 0.2 * smooth(0.4, 0.8, @abs(x));
        }
        fn grows(x: f32, _: f32) bool {
            return @abs(x) > 2.6;
        }
    };
    try ride(s, H.at, straight, 8, 0.26, 1.5, -14);
    try lay(s, .{ 0.05, 0.085, 0.02 }, 0, -30, 160, 240, H.at);
    try lay(s, .{ 0.07, 0.045, 0.03 }, 0, -30, 160, 240, H.path);
    var trunks = s.shape();
    var i: i32 = 0;
    while (i < 420) : (i += 1) {
        const x = 40 * stage.hash(i, 1);
        const z = -45 + 50 * stage.hash(i, 2);
        if (!H.grows(x, z)) continue;
        const lean = 0.6 * stage.hash(i, 4);
        try trunks.tube(&.{ .{ x, H.at(x, z) - 0.2, z }, .{ x + lean, 16, z } }, &.{ 0.16 + 0.07 * stage.hash(i, 3), 0.08 });
    }
    _ = try s.add(.{ 0.06, 0.05, 0.04 }, trunks);
    try kit.bars(s, kit.black, .{ 0.45, 0.24, 0.17 }, kit.black, 0.6, 0.46, 0.4);
    try fourLegged(s, 0, .{ 0.42, 0.15, 0.035 }, 0.55);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const z = -0.26 * t - 3.1 - 0.5 * smooth(0, 60, t);
            const bound = @sin(t * 0.75);
            for (st.movers[0..2]) |part| try st.put(part, .{ .position = .{ 0.05 + 0.1 * @sin(t / 12), H.at(0, z) + 0.05 + 0.09 * @max(0, bound), z }, .scale = 1, .rotation = turned(180, 9 * bound, 0) });
        }
    }.move;
}

/// A dog or a horse `tall` at the shoulder that faces +z, its body in mover `at` and its legs in the next.
fn fourLegged(s: *Stage, at: usize, coat: Colour, tall: f32) !void {
    var body = s.shape();
    try body.tube(&.{ .{ 0, 0.9 * tall, -0.55 * tall }, .{ 0, 0.9 * tall, 0.3 * tall }, .{ 0, 1.25 * tall, 0.72 * tall } }, &.{ 0.2 * tall, 0.22 * tall, 0.1 * tall });
    try body.tube(&.{ .{ 0, 1.25 * tall, 0.7 * tall }, .{ 0, 1.12 * tall, 1.02 * tall } }, &.{ 0.11 * tall, 0.06 * tall });
    try body.tube(&.{ .{ 0, 0.98 * tall, -0.7 * tall }, .{ 0, 0.85 * tall, -1.15 * tall } }, &.{ 0.05 * tall, 0.07 * tall });
    s.movers[at] = try s.add(coat, body);
    var legs = s.shape();
    for ([_]f32{ -1, 1 }) |side| for ([_]f32{ -0.55, 0.3 }, [_]f32{ -0.3, 0.35 }) |z, reach| {
        try legs.tube(&.{ .{ 0.11 * side * tall, 0.8 * tall, z * tall }, .{ 0.11 * side * tall, 0.42 * tall, (z + 0.6 * reach) * tall }, .{ 0.11 * side * tall, 0.03 * tall, (z + reach) * tall } }, &.{ 0.08 * tall, 0.05 * tall, 0.035 * tall });
    };
    s.movers[at + 1] = try s.add(.{ coat[0] * 0.7, coat[1] * 0.7, coat[2] * 0.7 }, legs);
}

pub fn tower(s: *Stage) !void {
    s.sun(60, 26, .{ .fog_density = 0.0011, .fog_falloff = 260, .fog_base = -300, .fog_tint = .{ 1.25, 1.05, 0.85 } });
    s.keys = &.{ .{ .at = .{ 0, 1.2, 0 }, .pitch = 4 }, .{ .frame = 22, .at = .{ 0, 0.6, 3 }, .pitch = 2 }, .{ .frame = 45, .at = .{ 0, -4, 9 }, .pitch = 0 }, .{ .frame = 103, .at = .{ 0, -20, 15 }, .pitch = 4 } };
    var deck = s.shape();
    try deck.sheet(80, 1, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const r = 13 * (1 - v);
            return .{ r * @cos(std.math.tau * u), 0, -14 - r * @sin(std.math.tau * u) };
        }
    }.at);
    _ = try s.add(.{ 0.5, 0.015, 0.02 }, deck);
    // The bulb, the shaft and the mast, by their radii from the top down.
    const outline = [_][2]f32{ .{ 60, 0.1 }, .{ 34, 0.5 }, .{ 33, 2.4 }, .{ 14, 2.6 }, .{ 13, 6 }, .{ 9, 6.4 }, .{ 7, 9 }, .{ 5, 9.2 }, .{ 0.4, 9 }, .{ 0, 12.9 }, .{ -3, 13.1 }, .{ -3.4, 11.4 }, .{ -6, 12 }, .{ -6.4, 10.4 }, .{ -9, 11 }, .{ -9.4, 9 }, .{ -14, 8 }, .{ -20, 5 }, .{ -24, 4.2 }, .{ -300, 5.5 } };
    var white = s.shape();
    var dark = s.shape();
    for (outline[0 .. outline.len - 1], outline[1..], 0..) |a, b, i| {
        const c = .{ a, b };
        const band = i == 8 or i == 10 or i == 12 or i == 14;
        try (if (band) &dark else &white).sheet(64, 1, c, struct {
            fn at(e: @TypeOf(c), u: f32, v: f32) V {
                const r = std.math.lerp(e[0][1], e[1][1], v);
                return .{ r * @sin(std.math.tau * u), std.math.lerp(e[1][0], e[0][0], 1 - v), -14 + r * @cos(std.math.tau * u) };
            }
        }.at);
    }
    _ = try s.add(.{ 0.62, 0.6, 0.56 }, white);
    _ = try s.add(.{ 0.03, 0.03, 0.035 }, dark);
    var i: i32 = 0;
    var town = s.shape();
    var green = s.shape();
    while (i < 5200) : (i += 1) {
        const x = 1500 * stage.hash(i, 1);
        const z = -300 + 1500 * stage.hash(i, 2);
        const d = @sqrt(x * x + (z + 14) * (z + 14));
        if (d < 90) continue;
        const h = 22 + 18 * stage.hash(i, 3) + 150 * smooth(0.55, 1, stage.noise(x / 260, z / 260 + 4)) * (1 + stage.hash(i, 6));
        try town.box(.{ x, -300 + h / 2, z }, .{ 26 + 12 * stage.hash(i, 4), h, 26 + 12 * stage.hash(i, 5) }, turned(20 * @round(2 * stage.noise(x / 300, z / 300)), 0, 0));
    }
    _ = try s.add(.{ 0.32, 0.28, 0.25 }, town);
    try green.ground(0, 0, 9000, 60, struct {
        fn at(_: f32, _: f32) f32 {
            return -300;
        }
    }.at);
    _ = try s.add(.{ 0.1, 0.11, 0.07 }, green);
    var n: usize = 0;
    for ([_]V{ .{ 0, 0, -3.2 }, .{ -1.6, 0, -4 }, .{ 5, 0, -7 }, .{ 7, 0, -6 }, .{ 2.4, 0, -9 }, .{ -4, 0, -9 } }, [_]kit.Pose{ .standing, .spread, .standing, .standing, .standing, .standing }) |at, pose| {
        const one = try kit.person(s, .{ .top = .{ 0.02, 0.02, 0.025 }, .legs = if (n == 0) .{ 0.6, 0.6, 0.6 } else kit.black }, pose);
        try one.put(s, .{ .position = at, .scale = 1, .rotation = turned(0, 0, 0) });
        if (n < 2) @memcpy(s.movers[4 * n ..][0..4], &one.parts);
        n += 1;
    }
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            // Two run to the edge and leap after the eye.
            for (0..2) |k| {
                const late = 6 * @as(f32, @floatFromInt(k));
                const run = smooth(0, 26, t - late);
                const u = @max(0, t - late - 24) / 30;
                const side: f32 = if (k == 0) 0.3 else -3.2;
                const at = V{ side * smooth(0, 60, t) + 0.2, -4.9 * u * u * 0.9 + 0.6 * u, -3.4 + 1.6 * run + 5.5 * u };
                for (st.movers[4 * k ..][0..4]) |part| try st.put(part, .{ .position = at, .scale = 1, .rotation = turned(8, 62 * smooth(24, 50, t - late), 0) });
            }
        }
    }.move;
}

pub fn ochreRidge(s: *Stage) !void {
    s.sun(60, 50, .{ .cloud_cover = 0.65, .cloud_depth = 10, .cloud_height = 1300, .cloud_thickness = 500 });
    const H = struct {
        fn aside(z: f32) f32 {
            return 1.6 * @sin(z / 9);
        }
        fn at(x: f32, z: f32) f32 {
            const d = x - aside(z);
            const wall = 1.15 * @max(-d - 1.2, 0) * smooth(1, 3, -d);
            return 0.16 * z + @min(wall, 22) - 1.3 * @max(d - 1.4, 0) + 0.45 * stage.hills(x / 3, z / 3) * smooth(0.7, 3, @abs(d)) + 0.05 * stage.hills(x * 2, z * 2);
        }
    };
    try ride(s, H.at, H.aside, 9, 0.3, 1.45, -14);
    try lay(s, ochre, 0, -25, 260, 280, H.at);
    try kit.bars(s, .{ 0.65, 0.65, 0.66 }, .{ 0.65, 0.65, 0.66 }, .{ 0.5, 0.09, 0.02 }, 0.36, 0.47, 0.4);
}

/// The dirt hills in green country that three shots jump and ride on.
fn hillside(s: *Stage, comptime own: Height, x: f32, z: f32, size: f32) !void {
    const F = struct {
        fn at(px: f32, pz: f32) f32 {
            const r = @sqrt(px * px + pz * pz);
            return -28 + 90 * smooth(180, 900, r) * (0.35 + 0.55 * stage.ridges(px / 380 + 2, pz / 380)) + 3 * stage.hills(px / 40, pz / 40);
        }
        fn grows(px: f32, pz: f32) bool {
            return px * px + pz * pz > 90 * 90 and stage.noise(px / 60, pz / 60) > -0.1;
        }
        fn close(px: f32, pz: f32) bool {
            _ = pz;
            return @abs(px) > 9;
        }
    };
    try lay(s, dirt, x, z, size, 240, own);
    try lay(s, .{ 0.08, 0.12, 0.035 }, 0, 0, 3000, 240, F.at);
    try kit.trees(s, .broad, leaf, 1500, 0, 0, 420, 7, F.at, F.grows);
    try kit.trees(s, .broad, leaf, 260, x, z, size * 0.45, 3, own, F.close);
}

pub fn hillJump(s: *Stage) !void {
    s.sun(-40, 16, .{ .cirrus = 0.7 });
    s.environment.exposure_compensation = -0.7;
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ 0, 4, 0 }, .pitch = -4 }, .{ .frame = 35, .at = .{ 0, 7, -3 }, .pitch = -2, .yaw = 4 }, .{ .frame = 70, .at = .{ 0, 9, 0 }, .pitch = -12, .yaw = 8 }, .{ .frame = 100, .at = .{ 0, 9.5, 7 }, .pitch = -24, .yaw = 6 } };
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const lip = 7.5 * smooth(6, 21, -z) * smooth(26, 21.5, -z);
            return -1 + lip * smooth(7, 4, @abs(x)) - 12 * smooth(10, 24, @abs(x)) + 0.15 * stage.hills(x / 2, z / 2);
        }
    };
    try hillside(s, H.at, 0, -10, 90);
    const rider = try kit.person(s, .{ .top = .{ 0.05, 0.08, 0.3 }, .legs = .{ 0.05, 0.08, 0.3 }, .head = .{ 0.5, 0.5, 0.5 } }, .riding);
    const bike = try kit.bike(s, .{ 0.02, 0.05, 0.35 }, true);
    @memcpy(s.movers[0..4], &rider.parts);
    @memcpy(s.movers[4..8], &bike.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            // Up the far side, over backwards, down towards the eye.
            const u = std.math.clamp((t - 14) / 66, 0, 1);
            const z = if (t < 14) -13 - 0.6 * t else -21.4 + 22 * u + 0.2 * @max(0, t - 80);
            const y = if (t < 14) H.at(2, z) else if (u < 1) 6.6 + 26 * u * (1 - u) - 6.8 * u else H.at(2, z);
            const flip: f32 = if (t < 14) 28 else 28 - 388 * u;
            const at = V{ 1.8 - 1.6 * u, y, z };
            const turn = turned(180, if (t < 14) flip else -flip, 0);
            for (st.movers[0..8]) |part| try st.put(part, .{ .position = at, .scale = 1, .rotation = turn });
        }
    }.move;
}

pub fn bikeRidge(s: *Stage) !void {
    s.sun(30, 32, .{ .cirrus = 1, .cirrus_cover = 0.6 });
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const first = 2.6 * smooth(7, 13, -z) * smooth(19, 14, -z);
            const berm = 1.6 * smooth(22, 28, -z);
            return first + berm + 0.10 * z + 0.9 * @max(x - 2.4, 0) * smooth(2.4, 5, x) - 0.7 * @max(-x - 2.2, 0) + 0.09 * stage.hills(x, z);
        }
        fn eye(x: f32, z: f32) f32 {
            return @max(at(x, z), 2.6 + 0.09 * (z + 13) - 0.02 * (z + 13) * (z + 13));
        }
    };
    try ride(s, H.eye, straight, 9, 0.24, 1.5, -6);
    try hillside(s, H.at, 0, -20, 110);
    try kit.bars(s, .{ 0.6, 0.6, 0.6 }, kit.black, .{ 0.5, 0.01, 0.03 }, 0.36, 0.47, 0.38);
}

pub fn gardenTrain(s: *Stage) !void {
    s.sun(130, 48, .clear);
    s.keys = &.{ .{ .at = .{ 0, 0.32, 0 }, .pitch = -4 }, .{ .frame = 44, .at = .{ 0.03, 0.32, 0.02 }, .pitch = -4 } };
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return 0.10 * smooth(0.12, 0.4, @abs(z + 1.0 + 0.1 * x)) + 0.05 * stage.hills(x * 3, z * 3);
        }
        fn grows(x: f32, z: f32) bool {
            return @abs(z + 1.0) > 0.22 and z < -0.5 and !(x > 0.5 and z > -1.5);
        }
    };
    try lay(s, .{ 0.03, 0.02, 0.015 }, 0, -3, 16, 160, H.at);
    try kit.trees(s, .broad, .{ 0.07, 0.17, 0.05 }, 1300, 0, -2.4, 2.6, 0.22, H.at, H.grows);
    var fence = s.shape();
    var i: i32 = 0;
    while (i < 60) : (i += 1) try fence.box(.{ -4.5 + 0.15 * @as(f32, @floatFromInt(i)), 0.9, -4.6 }, .{ 0.14, 1.8, 0.02 }, turned(0, 0, 0.6 * stage.hash(i, 1)));
    _ = try s.add(.{ 0.2, 0.15, 0.11 }, fence);
    var oak = s.shape();
    for (0..90) |k| {
        const n: i32 = @intCast(k);
        try oak.ball(.{ 5.5 * stage.hash(n, 1), 2.6 + 0.9 * stage.hash(n, 2), -5 + 1.4 * stage.hash(n, 3) }, splat(0.42 + 0.15 * stage.hash(n, 4)));
    }
    try oak.ball(.{ 1.0, 1.35, -2.6 }, .{ 0.8, 0.5, 0.6 });
    _ = try s.add(leaf, oak);
    var house = s.shape();
    try house.box(.{ 0.98, 0.42, -1.25 }, .{ 0.5, 0.5, 0.4 }, turned(-18, 0, 0));
    _ = try s.add(.{ 0.5, 0.35, 0.12 }, house);
    var roof = s.shape();
    try roof.box(.{ 0.9, 0.72, -1.06 }, .{ 0.62, 0.03, 0.36 }, turned(-18, 35, 0));
    try roof.box(.{ 1.02, 0.72, -1.4 }, .{ 0.62, 0.03, 0.36 }, turned(-18, -35, 0));
    _ = try s.add(.{ 0.06, 0.05, 0.045 }, roof);
    // An engine with a round nose and what it pulls, 1 in 22.
    var body = s.shape();
    var under = s.shape();
    try body.tube(&.{ .{ 0, 0.13, -0.62 }, .{ 0, 0.13, 0.0 } }, &.{0.075});
    try body.tube(&.{ .{ 0, 0.10, -0.6 }, .{ 0, 0.10, 0.06 } }, &.{0.075});
    try body.box(.{ 0, 0.2, -0.17 }, .{ 0.13, 0.06, 0.12 }, turned(0, 0, 0));
    try under.box(.{ 0, 0.035, -0.28 }, .{ 0.11, 0.05, 0.6 }, stage.no_turn);
    for (1..5) |k| {
        const z = -0.72 * @as(f32, @floatFromInt(k)) - 0.3;
        try body.box(.{ 0, 0.14, z }, .{ 0.14, 0.15, 0.66 }, stage.no_turn);
        try under.box(.{ 0, 0.04, z }, .{ 0.1, 0.05, 0.6 }, stage.no_turn);
    }
    s.movers[0] = try s.add(.{ 0.7, 0.42, 0.01 }, body);
    s.movers[1] = try s.add(kit.black, under);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const at = V{ -0.16 + 0.004 * t, 0.06, -0.72 };
            for (st.movers[0..2]) |part| try st.put(part, .{ .position = at, .scale = 1, .rotation = turned(52 - 0.75 * t, 0, 0) });
        }
    }.move;
}

pub fn moorHorses(s: *Stage) !void {
    s.sun(-60, 24, .{ .cloud_cover = 0.9, .cloud_depth = 14, .cloud_height = 900, .cloud_thickness = 400 });
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return 0.12 * stage.hills(x / 4, z / 4) + 12 * smooth(60, 260, -z) * (0.7 + 0.3 * stage.noise(x / 70, 2));
        }
        fn track(x: f32, z: f32) f32 {
            const d = @min(@abs(x - 0.02 * z - 0.55), @abs(x - 0.02 * z + 0.75));
            return at(x, z) + 0.03 - 0.12 * smooth(0.16, 0.4, d);
        }
    };
    try ride(s, H.at, straight, 10, 0.18, 1.5, -5);
    try lay(s, .{ 0.09, 0.12, 0.03 }, 0, -40, 700, 280, H.at);
    try lay(s, .{ 0.13, 0.07, 0.04 }, 0, -40, 700, 280, H.track);
    try kit.bars(s, kit.black, kit.black, .{ 0.02, 0.06, 0.35 }, 0.36, 0.47, 0.4);
    var plate = s.shape();
    try plate.ball(.{ 0.02, -0.42, -0.62 }, .{ 0.1, 0.12, 0.04 });
    try s.hold(.{ 0.7, 0.7, 0.68 }, plate);
    const bike = try kit.bike(s, .{ 0.02, 0.07, 0.4 }, true);
    @memcpy(s.movers[36..40], &bike.parts);
    const coats = [_]Colour{ .{ 0.18, 0.07, 0.03 }, .{ 0.5, 0.48, 0.45 }, .{ 0.09, 0.04, 0.02 }, .{ 0.25, 0.12, 0.05 } };
    for (0..16) |i| try fourLegged(s, 2 * i, coats[i * 7 % 4], 1.35);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            for (0..16) |i| {
                const n: i32 = @intCast(i);
                const z = -19 - 5 * @as(f32, @floatFromInt(i % 3)) - 1.5 * stage.hash(n, 1);
                const x = 14 - 2.1 * @as(f32, @floatFromInt(i)) + 0.19 * t + stage.hash(n, 2);
                const gallop = @sin(0.6 * t + 2.4 * @as(f32, @floatFromInt(i)));
                for (st.movers[2 * i ..][0..2]) |part| try st.put(part, .{ .position = .{ x, H.at(x, z) + 0.12 * @max(0, gallop), z }, .scale = 1, .rotation = turned(-90, 5 * gallop, 0) });
            }
            const e = st.eye(t);
            for (st.movers[36..40]) |part| try st.put(part, .{ .position = .{ -2.3, H.at(-2.3, e.at[2] - 2), e.at[2] - 2.1 + 1.4 * smooth(60, 85, t) }, .scale = 1, .rotation = turned(180, 0, 0) });
        }
    }.move;
}

/// The lot with a take-off ramp, a landing and a pole across a crane between them; the ramp's foot at the origin, up it -z.
fn ramps(s: *Stage) !void {
    s.sun(150, 14, .clear);
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return 0.12 * stage.hills(x / 5, z / 5) + 4 * smooth(9, 16, -x) * smooth(-2, -12, z) * smooth(-40, -28, z);
        }
    };
    try lay(s, red_earth, 0, -20, 900, 260, H.at);
    const Ramp = struct {
        fn at(k: [4]f32, u: f32, v: f32) V {
            const a = v * k[3];
            return .{ k[0] + k[1] * (u - 0.5), k[2] * (1 - @cos(a)), -k[2] * @sin(a) };
        }
    };
    var board = s.shape();
    try board.sheet(4, 40, [4]f32{ 0, 5.5, 11, 1.18 }, Ramp.at);
    try board.box(.{ 0, 3.2, -10.6 }, .{ 5.5, 6.6, 0.2 }, stage.no_turn);
    _ = try s.add(.{ 0.1, 0.065, 0.045 }, board);
    var line = s.shape();
    try line.sheet(1, 40, [4]f32{ 0, 0.7, 10.98, 1.17 }, Ramp.at);
    _ = try s.add(.{ 0.62, 0.62, 0.56 }, line);
    var landing = s.shape();
    try landing.box(.{ -13, 3.2, -24 }, .{ 8.5, 10, 13 }, turned(0, -24, 0));
    _ = try s.add(.{ 0.09, 0.06, 0.045 }, landing);
    var crane = s.shape();
    try crane.tube(&.{ .{ 2.5, 0, -14.5 }, .{ -3.5, 12.5, -15 } }, &.{ 0.22, 0.12 });
    _ = try s.add(.{ 0.5, 0.02, 0.03 }, crane);
    var pole = s.shape();
    var other = s.shape();
    for (0..10) |i| try (if (i % 2 == 0) &pole else &other).tube(&.{ .{ -3.7, 9.0 + 0.8 * @as(f32, @floatFromInt(i)), -15 }, .{ -3.7, 9.75 + 0.8 * @as(f32, @floatFromInt(i)), -15 } }, &.{0.13});
    _ = try s.add(kit.black, pole);
    _ = try s.add(.{ 0.6, 0.6, 0.6 }, other);
    var sheds = s.shape();
    var i: i32 = 0;
    while (i < 260) : (i += 1) {
        const a = 3.2 * stage.hash(i, 1);
        const r = 75 + 45 * stage.hash(i, 2);
        try sheds.box(.{ r * @sin(a), 1.3, -20 + r * @cos(a) }, .{ 3 + 2 * stage.hash(i, 3), 2.6 + stage.hash(i, 4), 5 }, turned(180 * stage.hash(i, 5), 0, 0));
    }
    _ = try s.add(.{ 0.4, 0.4, 0.4 }, sheds);
}

pub fn rampRider(s: *Stage) !void {
    try ramps(s);
    s.sun(150, 50, .clear);
    s.keys = &.{ .{ .at = .{ 1.3, 1.5, -2.6 }, .yaw = -8, .pitch = -14, .roll = 8 }, .{ .frame = 38, .at = .{ 1.32, 1.5, -2.58 }, .yaw = -7, .pitch = -14, .roll = 8 } };
    const man = try kit.person(s, .{ .top = .{ 0.12, 0.12, 0.12 }, .legs = kit.black, .head = .{ 0.12, 0.12, 0.13 }, .bare = true }, .riding);
    try man.put(s, .{ .position = .{ 1.0, 0.32, -4.0 }, .scale = 1, .rotation = turned(-35, 0, 0) });
    const bike = try kit.bike(s, .{ 0.03, 0.03, 0.035 }, true);
    try bike.put(s, .{ .position = .{ 1.0, 0.30, -4.0 }, .scale = 1.1, .rotation = turned(-35, 0, 0) });
}

pub fn rampFoot(s: *Stage) !void {
    try ramps(s);
    s.keys = &.{ .{ .at = .{ 0.5, 1.9, 3.2 }, .pitch = 14, .yaw = -4 }, .{ .frame = 33, .at = .{ 0.5, 1.95, 3.0 }, .pitch = 14, .yaw = -4 } };
    try kit.arms(s, kit.black, .{ 0.5, 0.02, 0.03 }, .{ .{ -0.3, -0.62, -0.5 }, .{ 0.55, -0.6, -0.45 } });
}

pub fn rampWide(s: *Stage) !void {
    try ramps(s);
    s.sun(-110, 40, .clear);
    s.keys = &.{ .{ .at = .{ -22, 3, -62 }, .yaw = 160, .pitch = 3 }, .{ .frame = 52, .at = .{ -19, 3, -61 }, .yaw = 161, .pitch = 3 } };
}

pub fn rampLeap(s: *Stage) !void {
    try ramps(s);
    s.keys = &.{ .{ .at = .{ 0.6, 1.6, 32 }, .pitch = 4 }, .{ .frame = 20, .at = .{ 0.6, 1.7, 9 }, .pitch = 10 }, .{ .frame = 30, .at = .{ 0.4, 4.4, -4.8 }, .pitch = 34 }, .{ .frame = 38, .at = .{ 0.2, 9.5, -10.4 }, .pitch = 60 }, .{ .frame = 58, .at = .{ -3, 17, -14 }, .pitch = 20, .roll = -45, .yaw = -30 }, .{ .frame = 80, .at = .{ -6, 19, -17 }, .pitch = -25, .roll = -50, .yaw = -40 } };
    // Its own turn in the air is in the keys.
    s.turns = &.{};
    try kit.bars(s, kit.black, .{ 0.5, 0.02, 0.03 }, kit.black, 0.36, 0.47, 0.4);
}

pub fn rampSide(s: *Stage) !void {
    try ramps(s);
    s.keys = &.{ .{ .at = .{ 34, 1.7, -21 }, .yaw = -90, .pitch = 12 }, .{ .frame = 38, .at = .{ 34, 1.7, -21.6 }, .yaw = -90, .pitch = 13 } };
    s.sun(60, 16, .clear);
    const rider = try kit.person(s, .{ .top = kit.black }, .riding);
    const bike = try kit.bike(s, kit.black, true);
    @memcpy(s.movers[0..4], &rider.parts);
    @memcpy(s.movers[4..8], &bike.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const u = t / 40;
            for (st.movers[0..8]) |part| try st.put(part, .{ .position = .{ 0, 10.6 + 11 * u - 3.2 * u * u, -10.6 - 6 * u }, .scale = 1, .rotation = turned(180, 70 + 95 * u, 0) });
        }
    }.move;
}

pub fn rampFlip(s: *Stage) !void {
    try ramps(s);
    // High over the lot, the rider between the eye and the ground he hangs above.
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ -6, 26, -16 }, .pitch = -62, .yaw = 25, .roll = 20 }, .{ .frame = 57, .at = .{ -6, 24.5, -17 }, .pitch = -58, .yaw = 28, .roll = 16 } };
    const man = try kit.person(s, .{ .top = .{ 0.02, 0.03, 0.05 }, .legs = kit.black, .head = .{ 0.05, 0.06, 0.1 } }, .riding);
    @memcpy(s.movers[0..4], &man.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            for (st.movers[0..4]) |part| try st.put(part, .{ .position = e.at + bagel.math.rotate(e.turn, V{ -0.5, -0.75, -0.75 }), .scale = 0.9, .rotation = stage.times(e.turn, turned(-40, 24, -28)) });
        }
    }.move;
    try kit.bars(s, kit.black, .{ 0.5, 0.02, 0.03 }, kit.black, 0.35, 0.3, 0.4);
}

const fjord_rock: Colour = .{ 0.11, 0.1, 0.09 };
const moss: Colour = .{ 0.14, 0.13, 0.03 };

/// A road along the side of a great valley, its middle at x = 0, that runs along z; the drop is on the right.
const Pass = struct {
    fn at(x: f32, z: f32) f32 {
        const bank = smooth(3.4, 9, -x) * (2.2 + 10 * smooth(8, 60, -x) + 46 * smooth(40, 220, -x)) * (1 + 0.35 * stage.hills(x / 14, z / 14));
        const drop = -190 * smooth(6, 260, x) * (1 + 0.1 * stage.hills(x / 40, z / 40)) + 0.6 * smooth(4, 8, x) * stage.hills(x / 3, z / 3);
        return bank + drop - 0.12 + 0.02 * stage.hills(x, z);
    }
    fn green(x: f32, z: f32) f32 {
        return at(x, z) - 0.25 + 0.5 * stage.hills(x / 5, z / 5) * smooth(3.5, 6, @abs(x));
    }
    fn far(x: f32, z: f32) f32 {
        const r = smooth(330, 900, x + 0.12 * z) + smooth(500, 1500, -x + 0.3 * @abs(z)) + smooth(1500, 2600, -z) + smooth(1500, 2600, z);
        return -230 + 760 * r * (0.25 + 0.42 * stage.ridges(x / 620, z / 620));
    }
    fn far_green(x: f32, z: f32) f32 {
        const h = far(x, z);
        return h - 6 + 30 * stage.hills(x / 90, z / 90) - 0.25 * @max(0, h - 40);
    }
};
fn pass(s: *Stage) !void {
    s.sun(10, 34, broken);
    try lay(s, fjord_rock, 0, 0, 700, 280, Pass.at);
    try lay(s, moss, 0, 0, 700, 280, Pass.green);
    try lay(s, fjord_rock, 0, 0, 7000, 260, Pass.far);
    try lay(s, .{ 0.1, 0.13, 0.03 }, 0, 0, 7000, 260, Pass.far_green);
    var road = s.shape();
    try road.box(.{ 0, 0.0, 0 }, .{ 6.4, 0.1, 700 }, stage.no_turn);
    _ = try s.add(tarmac, road);
    var lines = s.shape();
    for ([_]f32{ -2.9, 2.9 }) |x| {
        for (0..120) |i| try lines.box(.{ x, 0.055, 180 - 3 * @as(f32, @floatFromInt(i)) }, .{ 0.1, 0.01, 1.6 }, stage.no_turn);
    }
    _ = try s.add(.{ 0.6, 0.6, 0.58 }, lines);
    var stones = s.shape();
    for (0..130) |i| {
        const n: i32 = @intCast(i);
        try stones.box(.{ 3.75 + 0.05 * stage.hash(n, 1), 0.32, 180 - 2.8 * @as(f32, @floatFromInt(i)) }, .{ 0.45, 0.75, 2.4 }, turned(3 * stage.hash(n, 2), 2 * stage.hash(n, 3), 0));
    }
    _ = try s.add(.{ 0.2, 0.19, 0.17 }, stones);
}

fn cyclist(s: *Stage, first: usize) !void {
    const man = try kit.person(s, .{ .top = .{ 0.015, 0.04, 0.2 }, .legs = .{ 0.02, 0.05, 0.22 }, .head = kit.black, .bare = true }, .riding);
    const bike = try kit.bike(s, .{ 0.5, 0.015, 0.02 }, false);
    @memcpy(s.movers[first..][0..4], &man.parts);
    @memcpy(s.movers[first + 4 ..][0..4], &bike.parts);
}

pub fn roadRider(s: *Stage) !void {
    try pass(s);
    s.keys = &.{ .{ .at = .{ 0.6, 1.0, 0 }, .pitch = 4, .yaw = 3 }, .{ .frame = 26, .at = .{ 0.6, 1.0, 6 }, .pitch = 4, .yaw = 3 } };
    s.turns = &.{};
    s.sun(-6, 32, broken);
    try cyclist(s, 0);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            for (st.movers[0..8]) |part| try st.put(part, .{ .position = .{ 0.2, 0.05, e.at[2] - 2.1 }, .scale = 1, .rotation = turned(-4, 0, 0) });
        }
    }.move;
}

/// One in a winged suit, in movers `first` on.
fn flier(s: *Stage, first: usize) !void {
    const man = try kit.person(s, .{ .top = .{ 0.01, 0.13, 0.42 }, .legs = .{ 0.01, 0.12, 0.4 }, .head = .{ 0.01, 0.28, 0.2 } }, .winged);
    @memcpy(s.movers[first..][0..4], &man.parts);
    var web = s.shape();
    for ([_]f32{ -1, 1 }) |side| try web.sheet(8, 8, side, struct {
        fn at(k: f32, u: f32, v: f32) V {
            const w = std.math.lerp(0.8, 0.36, v) * (1 - 0.1 * @sin(std.math.pi * v));
            return .{ k * u * w, std.math.lerp(1.35, 0.7, v) - 0.3 * u * (1 - v), 0.04 * k * @sin(std.math.pi * u) };
        }
    }.at);
    try web.sheet(8, 8, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            return .{ (2 * u - 1) * std.math.lerp(0.12, 0.36, v), 0.9 - 0.82 * v, 0 };
        }
    }.at);
    try web.sheet(8, 8, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            return .{ (1 - 2 * u) * std.math.lerp(0.12, 0.36, v), 0.9 - 0.82 * v, 0.01 };
        }
    }.at);
    s.movers[first + 4] = try s.add(.{ 0.01, 0.13, 0.42 }, web);
}

pub fn wingsuitRoad(s: *Stage) !void {
    try pass(s);
    s.turns = &.{};
    // Low over the road, then the eye turns round to him, and the rider he passes goes by.
    s.keys = &.{
        .{ .at = .{ -2.5, 24, 130 }, .pitch = -16, .yaw = 4 },
        .{ .frame = 28, .at = .{ -1.5, 13, 92 }, .pitch = -17, .yaw = 3 },
        .{ .frame = 44, .at = .{ 0, 5.5, 68 }, .pitch = -18, .yaw = 12 },
        .{ .frame = 53, .at = .{ 0, 4.2, 55 }, .pitch = -14, .yaw = 90 },
        .{ .frame = 62, .at = .{ 0, 3.4, 42 }, .pitch = -8, .yaw = 172 },
        .{ .frame = 75, .at = .{ 0, 2.8, 25 }, .pitch = -8, .yaw = 180 },
    };
    try flier(s, 0);
    try cyclist(s, 8);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            for (st.movers[0..5]) |part| try st.put(part, .{ .position = .{ e.at[0], e.at[1] - 0.1 - 0.2 * smooth(50, 64, t), e.at[2] + 1.1 + 1.3 }, .scale = 1, .rotation = turned(180, 84, 0) });
            for (st.movers[8..16]) |part| try st.put(part, .{ .position = .{ 1.6, 0.05, 57 - 0.25 * (t - 50) }, .scale = 1, .rotation = turned(180, 0, 0) });
        }
    }.move;
}

pub fn roadPass(s: *Stage) !void {
    try pass(s);
    s.turns = &.{};
    s.sun(-10, 34, broken);
    s.keys = &.{ .{ .at = .{ 0.2, 1.1, 0 }, .pitch = 4, .yaw = 4 }, .{ .frame = 12, .at = .{ 0.2, 1.1, 2.4 }, .pitch = 4, .yaw = 8 }, .{ .frame = 26, .at = .{ 0.2, 1.1, 5.2 }, .pitch = 4, .yaw = 62 }, .{ .frame = 36, .at = .{ 0.2, 1.1, 7 }, .pitch = 4, .yaw = 150 }, .{ .frame = 50, .at = .{ 0.2, 1.1, 9.6 }, .pitch = 4, .yaw = 172 } };
    try flier(s, 0);
    try cyclist(s, 8);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            for (st.movers[8..16]) |part| try st.put(part, .{ .position = .{ 0.0, 0.05, e.at[2] - 1.7 }, .scale = 1, .rotation = turned(-3, 0, 0) });
            for (st.movers[0..5]) |part| try st.put(part, .{ .position = .{ 2.2, 2.6, -34 + 1.5 * t }, .scale = 1, .rotation = turned(0, 84, 0) });
        }
    }.move;
}

pub fn smokeSummit(s: *Stage) !void {
    s.sun(12, 34, broken);
    s.keys = &.{ .{ .pitch = -4 }, .{ .frame = 99, .at = .{ 0, 0.2, 0.6 }, .pitch = -2 } };
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const r = @sqrt(x * x * 0.8 + (z + 4) * (z + 4));
            return -0.9 - 0.55 * @max(r - 2, 0) - 0.02 * r * r * smooth(2, 9, r) + 0.7 * stage.hills(x / 2.2, z / 2.2);
        }
    };
    try lay(s, fjord_rock, 0, -4, 160, 240, H.at);
    try lay(s, .{ 0.19, 0.17, 0.14 }, 0, 0, 7000, 260, struct {
        fn at(x: f32, z: f32) f32 {
            return -760 + 700 * smooth(300, 2400, @sqrt(x * x + z * z)) * (0.3 + 0.45 * stage.ridges(x / 700, z / 700));
        }
    }.at);
    var lake = s.shape();
    try lake.box(.{ 500, -700, -900 }, .{ 900, 1, 1500 }, turned(20, 0, 0));
    _ = try s.add(.{ 0.02, 0.05, 0.08 }, lake);
    try flier(s, 0);
    for (s.movers[0..5]) |part| try s.put(part, .{ .position = .{ 0.1, -1.55, -1.55 }, .scale = 1, .rotation = turned(0, 14, 0) });
    var puffs = s.shape();
    var i: i32 = 0;
    while (i < 60) : (i += 1) try puffs.ball(.{ 1.1 * stage.hash(i, 1), 0.9 * stage.hash(i, 2), 0.8 * stage.hash(i, 3) }, splat(0.35 + 0.18 * stage.hash(i, 4)));
    s.movers[5] = try s.add(.{ 0.7, 0.66, 0.62 }, puffs);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            const grow = smooth(0, 90, t);
            try st.put(st.movers[5], .{ .position = e.at + V{ 0.9 - 0.8 * grow, -1.2 + 0.9 * grow, -1.35 + 0.3 * grow }, .scale = 0.35 + 0.75 * grow, .rotation = turned(3 * t, 0, 0) });
        }
    }.move;
}

pub fn townAlley(s: *Stage) !void {
    s.sun(120, 50, .clear);
    const H = struct {
        fn at(_: f32, z: f32) f32 {
            return 0.20 * z;
        }
    };
    try ride(s, H.at, straight, 10, 0.24, 1.5, -20);
    var street = s.shape();
    try street.sheet(1, 1, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const z = 6 - 60 * v;
            return .{ 30 * (u - 0.5), H.at(0, z), z };
        }
    }.at);
    _ = try s.add(.{ 0.25, 0.13, 0.09 }, street);
    var walls = s.shape();
    try walls.box(.{ 1.75, -0.5, -8 }, .{ 0.4, 7, 28 }, turned(0, 0, 0));
    try walls.box(.{ -1.9, -0.8, -5 }, .{ 0.5, 6.2, 22 }, turned(0, 0, 0));
    _ = try s.add(.{ 0.3, 0.22, 0.14 }, walls);
    var houses = s.shape();
    for ([_][2]V{ .{ .{ -7, 2, -30 }, .{ 9, 18, 10 } }, .{ .{ 9, 2, -36 }, .{ 10, 20, 12 } }, .{ .{ 0, 0, -52 }, .{ 40, 24, 8 } }, .{ .{ -8, 4, -10 }, .{ 11, 16, 14 } } }) |b| try houses.box(b[0], b[1], stage.no_turn);
    _ = try s.add(.{ 0.45, 0.24, 0.08 }, houses);
    var ramp = s.shape();
    try ramp.box(.{ 0, -1.2, -8.2 }, .{ 1.6, 0.12, 9 }, turned(0, -5, 0));
    try ramp.box(.{ 0, -3.8, -23 }, .{ 2.4, 0.12, 5 }, turned(0, 6, 0));
    _ = try s.add(.{ 0.035, 0.035, 0.04 }, ramp);
    var pads = s.shape();
    for ([_]V{ .{ -2.0, -1.2, -13 }, .{ -3, -3.2, -18 }, .{ 2.6, -4.3, -26 }, .{ -2.6, -4.6, -28 } }) |p| try pads.box(p, .{ 0.7, 1.4, 4 }, turned(20, 0, 0));
    _ = try s.add(.{ 0.02, 0.22, 0.4 }, pads);
    try kit.trees(s, .broad, leaf, 30, 0, -26, 12, 5, H.at, struct {
        fn off(x: f32, _: f32) bool {
            return @abs(x) > 4;
        }
    }.off);
    try kit.bars(s, .{ 0.02, 0.03, 0.1 }, .{ 0.3, 0.22, 0.32 }, .{ 0.5, 0.01, 0.03 }, 0.36, 0.47, 0.4);
}

pub fn gorgeDrop(s: *Stage) !void {
    s.sun(150, 45, .{ .cloud_cover = 0.4, .cloud_depth = 8, .cloud_height = 1500, .cloud_thickness = 300, .cloud_size = 0.6 });
    // Between two walls over a fjord: the eye hangs head down under him, then swings to the wall.
    s.turns = &.{};
    s.keys = &.{ .{ .roll = 180, .pitch = 8 }, .{ .frame = 24, .at = .{ 0, -0.5, 0 }, .roll = 180, .pitch = 14 }, .{ .frame = 42, .at = .{ 0, -4, 0 }, .roll = 180, .pitch = 52 }, .{ .frame = 62, .at = .{ 0, -14, 0 }, .roll = 180, .pitch = 105 }, .{ .frame = 80, .at = .{ 0, -26, 0 }, .roll = 180, .pitch = 140 }, .{ .frame = 140, .at = .{ 0, -70, 0 }, .roll = 180, .pitch = 150 } };
    var walls = s.shape();
    for ([_]f32{ -1, 1 }) |side| try walls.sheet(120, 120, side, struct {
        fn at(k: f32, u: f32, v: f32) V {
            const z = 46 - 72 * (if (k > 0) u else 1 - u);
            const y = 60 - 420 * v;
            const lean = 10 + 0.05 * @abs(y) + 3 * stage.hills(z / 12, y / 30 + k) + 14 * smooth(-10, -26, z) - 16 * smooth(16, 44, z);
            return .{ k * lean, y, z };
        }
    }.at);
    _ = try s.add(.{ 0.13, 0.12, 0.11 }, walls);
    try lay(s, .{ 0.02, 0.07, 0.1 }, 0, -400, 5000, 20, struct {
        fn at(_: f32, _: f32) f32 {
            return -620;
        }
    }.at);
    try lay(s, .{ 0.12, 0.15, 0.05 }, 0, -900, 6000, 220, struct {
        fn at(x: f32, z: f32) f32 {
            return -800 + 900 * (smooth(350, 1400, @abs(x + 100)) + smooth(1800, 2800, -z)) * (0.4 + 0.35 * stage.ridges(x / 600, z / 600));
        }
    }.at);
    var line = s.shape();
    try line.tube(&.{ .{ -12, 1.4, -5 }, .{ 0, 0.9, -5 }, .{ 12, 1.5, -5 } }, &.{0.02});
    _ = try s.add(kit.black, line);
    const man = try kit.person(s, .{ .top = .{ 0.02, 0.06, 0.22 }, .legs = kit.black, .head = kit.black }, .standing);
    @memcpy(s.movers[0..4], &man.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            for (st.movers[0..4]) |part| try st.put(part, .{ .position = e.at + bagel.math.rotate(e.turn, V{ 0, 1.75 + 0.5 * smooth(30, 60, t), -0.75 }), .scale = 1, .rotation = stage.times(e.turn, turned(0, 0, 180)) });
        }
    }.move;
}

pub fn dryTrail(s: *Stage) !void {
    s.sun(4, 48, .clear);
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return 0.12 * z + 0.35 * @max(-x - 1, 0) - 0.3 * @max(x - 1, 0) + 0.18 * stage.hills(x / 1.4, z / 1.4) * smooth(0.4, 1.6, @abs(x));
        }
        fn grows(x: f32, _: f32) bool {
            return @abs(x) > 2.4;
        }
    };
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ 0.1, 0.95, 0 }, .pitch = 6 }, .{ .frame = 56, .at = .{ 0.1, 2.15, 10 }, .pitch = 6 } };
    try lay(s, .{ 0.36, 0.19, 0.1 }, 0, -8, 90, 240, H.at);
    try kit.trees(s, .broad, leaf, 420, 0, -10, 26, 2.8, H.at, H.grows);
    const man = try kit.person(s, .{ .top = .{ 0.55, 0.42, 0.3 }, .legs = .{ 0.02, 0.02, 0.025 }, .head = .{ 0.3, 0.02, 0.04 }, .bare = true }, .riding);
    const bike = try kit.bike(s, .{ 0.5, 0.06, 0.04 }, false);
    @memcpy(s.movers[0..4], &man.parts);
    @memcpy(s.movers[4..8], &bike.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            const z = e.at[2] - 1.9;
            for (st.movers[0..8]) |part| try st.put(part, .{ .position = .{ 0.05, H.at(0, z), z }, .scale = 1, .rotation = turned(3 + 5 * @sin(t / 9), -6, 4 * @sin(t / 9)) });
        }
    }.move;
}

pub fn wideRoad(s: *Stage) !void {
    s.sun(-8, 13, .{ .fog_density = 0.0009, .fog_falloff = 150, .cirrus = 0.5, .fog_tint = .{ 1.2, 1.1, 0.9 } });
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return 0.004 * stage.hills(x * 3, z * 3) - 0.05;
        }
        fn hill(x: f32, z: f32) f32 {
            return -8 + 9 * smooth(9, 40, @abs(x + 2)) + 430 * smooth(500, 1900, -z + 0.5 * x) * (0.3 + 0.45 * stage.ridges(x / 800, z / 800));
        }
        fn grows(x: f32, _: f32) bool {
            return @abs(x + 2) > 15;
        }
    };
    try ride(s, H.at, straight, 8, 0.36, 1.45, -10);
    var road = s.shape();
    try road.box(.{ 0, -0.1, -350 }, .{ 17, 0.1, 740 }, stage.no_turn);
    _ = try s.add(.{ 0.2, 0.18, 0.15 }, road);
    try lay(s, .{ 0.07, 0.1, 0.03 }, 0, -400, 5000, 260, H.hill);
    try kit.trees(s, .broad, leaf, 900, 0, -120, 130, 4, H.hill, H.grows);
    try kit.bars(s, kit.skin, kit.skin, kit.black, 0.36, 0.47, 0.4);
    var shoes = s.shape();
    for ([_][2]f32{ .{ -0.1, -1.05 }, .{ 0.12, -1.2 } }) |p| try shoes.tube(&.{ .{ p[0], p[1], -0.3 }, .{ p[0], p[1] - 0.03, -0.52 } }, &.{0.05});
    try s.hold(.{ 0.7, 0.7, 0.68 }, shoes);
}

pub fn greenSlope(s: *Stage) !void {
    s.sun(165, 40, .clear);
    // Down the in-run, off its lip, over the slope of green matting and onto it.
    const H = struct {
        fn mat(z: f32) f32 {
            const d = -z - 26;
            return if (d < 0) 0.62 * (z + 26) - 2.5 else -2.5 - 3 - 0.62 * d + 0.0018 * d * d;
        }
        fn hill(x: f32, z: f32) f32 {
            return @min(mat(z), 30) - 1.2 + 0.18 * @max(@abs(x) - 6, 0) * (1 + 0.5 * stage.noise(x / 9, z / 9));
        }
        fn grows(x: f32, z: f32) bool {
            return @abs(x) > 14 and z < 20;
        }
    };
    const keys = try s.a.alloc(Key, 13);
    for (keys, 0..) |*k, i| {
        const f = 10 * @as(f32, @floatFromInt(i));
        const z = -8 - 0.68 * f;
        const flight = smooth(16, 26, f) * smooth(100, 84, f);
        k.* = .{ .frame = f, .at = .{ 0, (if (z > -26) 0.55 * (z + 26) - 2.5 else H.mat(z)) + 1.6 + 5.0 * flight, z }, .pitch = -38 };
    }
    s.keys = keys;
    s.turns = &.{};
    var track = s.shape();
    try track.sheet(6, 60, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const z = 4 - 30 * v;
            const x = 3.6 * (u - 0.5);
            return .{ x, 0.55 * (z + 26) - 2.5 + 0.8 * smooth(1.4, 1.8, @abs(x)), z };
        }
    }.at);
    _ = try s.add(.{ 0.3, 0.28, 0.25 }, track);
    var mat = s.shape();
    try mat.sheet(10, 160, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const z = -26.3 - 130 * v;
            const x = 15 * (u - 0.5);
            // Its rows overlap like shingles.
            const row = 40 * v - @floor(40 * v);
            return .{ x, H.mat(z) + 0.12 * row, z };
        }
    }.at);
    _ = try s.add(.{ 0.05, 0.2, 0.12 }, mat);
    try lay(s, .{ 0.06, 0.11, 0.025 }, 0, -60, 420, 220, H.hill);
    try kit.trees(s, .conifer, kit.pine, 700, 0, -60, 90, 14, H.hill, H.grows);
    var sides = s.shape();
    for ([_]f32{ -7.6, 7.6 }) |x| for (0..65) |i| {
        const z = -27 - 2 * @as(f32, @floatFromInt(i));
        try sides.box(.{ x, H.mat(z) + 0.4, z }, .{ 0.15, 0.9, 2.3 }, turned(0, -28, 0));
    };
    _ = try s.add(.{ 0.02, 0.07, 0.08 }, sides);
    try kit.skier(s, .{ 0.13, 0.02, 0.035 }, .{ 0.4, 0.4, 0.42 }, kit.skin, .{ 0.5, 0.65, 0.05 }, .{ .{ -0.62, -0.62, -0.2 }, .{ 0.62, -0.62, -0.2 } });
}
