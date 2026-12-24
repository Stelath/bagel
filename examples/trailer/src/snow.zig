//! Shots in snow. Until the alpine set's models are there, its big shapes.
const std = @import("std");
const bagel = @import("bagel");
const kit = @import("kit.zig");
const stage = @import("stage.zig");
const Stage = stage.Stage;
const V = stage.V;
const smooth = stage.smooth;
const turned = stage.turned;
const splat = stage.splat;

/// Ground in snow with the rock that stands out of it, `patches` 0 to 1.
fn slope(s: *Stage, x: f32, z: f32, size: f32, comptime height: fn (f32, f32) f32, comptime bare: fn (f32, f32) f32) !void {
    var white = s.shape();
    try white.ground(x, z, size, 220, height);
    _ = try s.add(kit.snow, white);
    var dark = s.shape();
    try dark.ground(x, z, size, 220, struct {
        fn at(px: f32, pz: f32) f32 {
            return height(px, pz) + bare(px, pz);
        }
    }.at);
    _ = try s.add(kit.rock, dark);
}

/// Peaks all round, from `near` metres on: a wall of ridges `tall` high.
fn range(s: *Stage, comptime near: f32, comptime tall: f32, comptime foot: f32) !void {
    const Wall = struct {
        fn at(rocky: f32, u: f32, v: f32) V {
            const a = std.math.tau * u;
            const r = near * (1 + 1.6 * v);
            const x = r * @sin(a);
            const z = r * @cos(a);
            const scale = near * 0.6;
            const h = tall * smooth(0, 0.55, v) * (0.25 + 0.42 * stage.ridges(x / scale + 3, z / scale));
            return .{ x, foot + h + rocky * tall * 0.055 * (stage.hills(x / scale * 5, z / scale * 5) - 0.12), z };
        }
    };
    var white = s.shape();
    try white.sheet(500, 60, @as(f32, 0), Wall.at);
    _ = try s.add(kit.snow, white);
    var dark = s.shape();
    try dark.sheet(500, 60, @as(f32, 1), Wall.at);
    _ = try s.add(kit.rock, dark);
}

/// What snow lies on: ground whose texture says how much, or things it has settled on, `much` 0 to 1.
const snowy: bagel.Finish = .{ .cloth_roughness = 2, .specular = 0.6 };
fn settled(much: f32) bagel.Finish {
    return .{ .cloth_roughness = 1 + much, .specular = 0.8 };
}

/// The snowed-in range about the shot, so that its point `at` is the origin and its north, turned right by `yaw` degrees,
/// straight ahead. False without its model.
fn alps(s: *Stage, at: V, yaw: f32) !bool {
    const turn = turned(-yaw, 0, 0);
    const where: bagel.Instance = .{ .position = -bagel.math.rotate(turn, at), .scale = 1, .rotation = turn };
    const mesh = s.app.addBakedMesh("alps") catch return false;
    try s.app.setFinish(mesh, 0, snowy);
    _ = try s.addAt(mesh, where);
    return true;
}

const fair: bagel.Weather = .{ .cirrus = 0.4, .cirrus_cover = 0.4 };

// Up a white flank to a rocky crest, then round and down the ridge to the last of the rope and a sea of cloud.
pub fn summitRidge(s: *Stage) !void {
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            // A crest along z that climbs ahead; to the right it falls away, to the left it goes up to rock.
            const up = -z * 0.42;
            const right = -0.5 * @max(x - 2, 0) - 0.02 * @max(x - 2, 0) * @max(x - 2, 0);
            const left = 0.22 * @min(-x, 60);
            return -1.7 + up + right + left * smooth(-60, 0, -z + 10) + 0.25 * stage.hills(x / 7, z / 7) + 0.04 * stage.hills(x, z * 2);
        }
        fn bare(x: f32, z: f32) f32 {
            return -0.9 + 1.5 * smooth(4, 26, -x) + 0.9 * stage.hills(x / 3, z / 5);
        }
    };
    s.sun(125, 32, .{ .cloud_cover = 0.35, .cloud_depth = 14, .cloud_height = 700, .cloud_thickness = 300, .cloud_size = 0.6, .wind_speed = 6 });
    s.keys = &.{ .{ .pitch = 14, .yaw = -8 }, .{ .frame = 122, .at = .{ 0, 0, 0.6 }, .pitch = 14, .yaw = -8 } };
    try slope(s, 0, 0, 300, H.at, H.bare);
    try range(s, 700, 650, -500);
    try clouds(s, -160, 900);
    const top = try kit.person(s, .{ .top = .{ 0.35, 0.03, 0.02 }, .legs = kit.black, .head = .{ 0.5, 0.06, 0.02 } }, .standing);
    try top.put(s, onGround(H.at, 1.0, -11, 180));
    const low = try kit.person(s, .{ .top = .{ 0.3, 0.02, 0.02 }, .legs = kit.black }, .crouched);
    try low.put(s, onGround(H.at, -0.6, 9, 180));
    var rope = s.shape();
    try rope.tube(&.{ .{ 0.6, -1.2, -0.4 }, .{ 0.7, H.at(0.7, -4) + 0.03, -4 }, .{ 0.95, H.at(1, -10.7) + 0.9, -10.8 } }, &.{0.008});
    try rope.tube(&.{ .{ 0.4, -1.3, 0.8 }, .{ 0, H.at(0, 4) + 0.03, 4 }, .{ -0.5, H.at(-0.5, 8.8) + 0.8, 8.8 } }, &.{0.008});
    _ = try s.add(.{ 0.3, 0.45, 0.4 }, rope);
}

fn onGround(comptime height: fn (f32, f32) f32, x: f32, z: f32, yaw: f32) bagel.Instance {
    return .{ .position = .{ x, height(x, z), z }, .scale = 1, .rotation = turned(yaw, 0, 0) };
}

/// The tops of clouds below, at height `level`, from under the eye to `reach`.
pub fn clouds(s: *Stage, comptime level: f32, reach: f32) !void {
    var it = s.shape();
    try it.ground(0, 0, 2 * reach, 260, struct {
        fn at(x: f32, z: f32) f32 {
            return level + 60 * @abs(stage.hills(x / 220, z / 220)) + 20 * @abs(stage.hills(x / 60 + 9, z / 60));
        }
    }.at);
    _ = try s.add(.{ 0.9, 0.9, 0.9 }, it);
}

// Up a slope of tracks behind a snow machine's nose, its other rider's helmet at the left.
pub fn snowVehicle(s: *Stage) !void {
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const rut = 0.1 * @sin(x * 7) * smooth(5, 1, @abs(x));
            return -1.15 - 0.30 * z * smooth(60, 0, -z) + 5 * smooth(20, 60, -z) + rut + 0.35 * stage.hills(x / 6, z / 9) + 0.07 * stage.hills(x * 1.5, z);
        }
        fn grows(x: f32, z: f32) bool {
            return x < -14 and z < -25;
        }
    };
    s.sun(60, 40, .clear);
    s.keys = &.{ .{ .pitch = 10, .roll = -4 }, .{ .frame = 58, .at = .{ 0.4, 2.2, -7 }, .pitch = 10, .yaw = 8, .roll = -4 } };
    var white = s.shape();
    try white.ground(0, -10, 200, 260, H.at);
    _ = try s.add(kit.snow, white);
    try kit.trees(s, .conifer, kit.pine, 260, -45, -50, 34, 7, H.at, H.grows);
    var nose = s.shape();
    try nose.box(.{ 0.05, -0.75, -1.25 }, .{ 0.42, 0.24, 0.9 }, turned(0, 6, 0));
    try nose.box(.{ 0.05, -0.62, -0.95 }, .{ 0.34, 0.2, 0.4 }, turned(0, 25, 0));
    try nose.tube(&.{ .{ -0.4, -0.48, -0.62 }, .{ 0.45, -0.48, -0.62 } }, &.{0.018});
    for ([_]f32{ -0.42, 0.5 }) |x| try nose.tube(&.{ .{ x, -0.98, -1.1 }, .{ x, -0.98, -2.0 }, .{ x, -0.8, -2.25 } }, &.{0.045});
    try s.hold(.{ 0.03, 0.05, 0.05 }, nose);
    try kit.arms(s, .{ 0.02, 0.02, 0.025 }, kit.black, .{ .{ -0.35, -0.45, -0.62 }, .{ 0.42, -0.45, -0.62 } });
    var helmet = s.shape();
    try helmet.ball(.{ -0.78, -0.28, -0.55 }, .{ 0.15, 0.14, 0.18 });
    try s.hold(.{ 0.05, 0.055, 0.09 }, helmet);
    var coat = s.shape();
    try coat.ball(.{ -0.78, -0.62, -0.45 }, .{ 0.3, 0.24, 0.24 });
    try s.hold(.{ 0.45, 0.02, 0.015 }, coat);
}

// Skis over the edge of a peak, the whole valley below bent round it.
pub fn peakSelfie(s: *Stage) !void {
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const d = @max(0, -z - 2.4);
            return -1.75 - 0.35 * d - 0.05 * d * d * smooth(0, 14, d) + 0.05 * @max(z, 0) + 0.12 * stage.hills(x / 3, z / 3) - 0.02 * x * x * 0.2;
        }
        fn bare(x: f32, z: f32) f32 {
            return -1.6 + 1.5 * smooth(5, 22, -z) + 0.8 * stage.hills(x / 5, z / 5);
        }
    };
    s.sun(-140, 38, fair);
    s.keys = &.{.{ .pitch = -38 }};
    try slope(s, 0, 0, 120, H.at, H.bare);
    try range(s, 260, 420, -380);
    var floor = s.shape();
    try floor.ground(0, 0, 2400, 160, struct {
        fn at(x: f32, z: f32) f32 {
            return -330 + 60 * stage.hills(x / 260, z / 260);
        }
    }.at);
    _ = try s.add(.{ 0.35, 0.36, 0.36 }, floor);
    try kit.skier(s, .{ 0.03, 0.05, 0.03 }, .{ 0.22, 0.27, 0.16 }, kit.black, kit.black, .{ .{ -0.75, -0.42, -0.45 }, .{ 0.42, -0.42, -0.55 } });
    for ([_]V{ .{ -3, 0, -13 }, .{ 0.5, 0, -14 }, .{ 2.5, 0, -14.5 } }, 0..) |p, i| {
        const one = try kit.person(s, .{ .top = .{ 0.05, 0.05, 0.07 } }, .standing);
        _ = i;
        try one.put(s, onGround(H.at, p[0], p[2], 20));
    }
}

// Down a steep face for eight seconds: blue-shadowed snow, rocks at its sides, the far side of the valley over the tips.
pub fn steepFace(s: *Stage) !void {
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const drop = 0.72 * z * smooth(6, -4, z) + 0.1 * @max(z, 0);
            return -1.85 + drop + 0.9 * stage.hills(x / 16, z / 16) + 0.05 * stage.hills(x * 0.8 + z * 0.4, z * 0.8) + 0.0016 * x * x;
        }
        fn bare(x: f32, z: f32) f32 {
            return -2.2 + 1.7 * smooth(9, 24, @abs(x + 4)) + 1.3 * stage.hills(x / 6, z / 8);
        }
    };
    s.sun(150, 42, fair);
    const pace = 0.29;
    const keys = try s.a.alloc(stage.Key, 25);
    for (keys, 0..) |*k, i| {
        const f = 10 * @as(f32, @floatFromInt(i));
        const z = -pace * @max(0, f - 40);
        const x = 2.4 * @sin(f / 26) * smooth(40, 90, f);
        k.* = .{ .frame = f, .at = .{ x, H.at(x, z) + 1.75, z }, .pitch = -30 };
    }
    s.keys = keys;
    try slope(s, 0, -60, 420, H.at, H.bare);
    try range(s, 420, 520, -330);
    try kit.skier(s, .{ 0.05, 0.06, 0.04 }, .{ 0.02, 0.02, 0.02 }, kit.black, .{ 0.05, 0.12, 0.3 }, .{ .{ -0.5, -0.5, -0.4 }, .{ 0.46, -0.45, -0.5 } });
}

// Straight down between walls of rock, then over on his side.
pub fn couloir(s: *Stage) !void {
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const d = @max(0, -z - 1);
            return -1.8 - 0.55 * d - 0.35 * d * smooth(2, 10, d) + 0.1 * @max(z, 0) + 0.09 * stage.hills(x / 3, z / 3) + 0.04 * x * x * smooth(4, 12, d);
        }
        fn bare(x: f32, z: f32) f32 {
            const wall = @max(x - 2.6 - 0.8 * stage.noise(z / 5, 1), -x - 4.5 - stage.noise(z / 6, 4));
            return -0.8 + 0.5 * stage.hills(x / 2, z / 2) + @min(7, 2.6 * @max(0, wall)) * smooth(3, 9, -z);
        }
    };
    s.sun(-150, 45, fair);
    const keys = try s.a.alloc(stage.Key, 9);
    for (keys, 0..) |*k, i| {
        const f = 10 * @as(f32, @floatFromInt(i));
        const z = -0.004 * f * f;
        k.* = .{ .frame = f, .at = .{ 0, H.at(0, z) + 1.75, z }, .pitch = -42 };
    }
    s.keys = keys;
    try slope(s, 0, -40, 240, H.at, H.bare);
    try range(s, 300, 480, -330);
    try kit.skier(s, .{ 0.012, 0.03, 0.02 }, .{ 0.25, 0.32, 0.16 }, kit.black, kit.black, .{ .{ -0.62, -0.5, -0.35 }, .{ 0.62, -0.5, -0.35 } });
}

// Towed over a snowfield, the cloud his runners throw up standing between him and the sun.
pub fn snowTow(s: *Stage) !void {
    s.sun(-32, 24, .clear);
    s.keys = &.{ .{ .at = .{ 0, 0.75, 0 }, .pitch = -3 }, .{ .frame = 30, .at = .{ 0, 0.75, -14 }, .pitch = -3 } };
    var flat = s.shape();
    try flat.ground(0, -40, 900, 240, struct {
        fn at(x: f32, z: f32) f32 {
            return 0.05 * stage.hills(x / 5, z / 5) + 34 * smooth(140, 420, x * 0.7 - z) * (0.7 + 0.3 * stage.noise(x / 80, z / 80));
        }
    }.at);
    _ = try s.add(kit.snow, flat);
    var cloud = s.shape();
    var i: i32 = 0;
    while (i < 70) : (i += 1) {
        const far = 3.5 + 5.5 * (1 + stage.hash(i, 1));
        const size = 0.35 + 0.09 * far;
        try cloud.ball(.{ -0.42 * far - 1.2 + 0.6 * stage.hash(i, 2), 0.2 + 0.28 * far * (0.5 + 0.5 * stage.hash(i, 3)), -far }, .{ size, size, size });
    }
    try s.hold(.{ 0.9, 0.91, 0.94 }, cloud);
    var tube = s.shape();
    try tube.ring(.{ 0, -0.72, -0.75 }, .{ 0, 1, 0 }, 0.34, 0.15);
    try s.hold(.{ 0.35, 0.02, 0.05 }, tube);
    try kit.arms(s, .{ 0.02, 0.09, 0.04 }, kit.black, .{ .{ -0.3, -0.5, -0.85 }, .{ 0.3, -0.5, -0.85 } });
}

// On a knife of blown snow, skis off and in hand, white ridges to the sky.
pub fn cornice(s: *Stage) !void {
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const crest = 0.9 * @sin(z / 5) + 0.12 * z;
            const d = x - crest;
            const lip = 0.9 * stage.noise(z / 2.2, 3) - 0.1 * @max(0, -z);
            const left = -0.75 * @max(-d, 0);
            const right = -1.9 * @max(d, 0) * smooth(0, 1, d) + 0.02 * d * d * smooth(6, 40, d);
            return -1.6 + lip + @max(left, -60) + @max(right, -46) + 0.12 * stage.hills(x / 2, z / 3) + 5 * smooth(9, 13, -z) * smooth(20, 14, -z) * smooth(4, 1, @abs(d));
        }
        fn bare(x: f32, z: f32) f32 {
            return -2.4 + 2.2 * smooth(9, 12, -z) * smooth(20, 15, -z) * smooth(5, 2, @abs(x + 1)) + 1.3 * stage.hills(x / 2, z / 2) - 1.5 * smooth(8, 4, -z);
        }
    };
    s.sun(-75, 34, fair);
    s.keys = &.{ .{ .pitch = -9, .yaw = 2 }, .{ .frame = 71, .at = .{ 0.1, 0, -0.5 }, .pitch = -9, .yaw = 2 } };
    try slope(s, 0, -10, 260, H.at, H.bare);
    try range(s, 380, 420, -260);
    var skis = s.shape();
    const from: V = .{ 0.35, -0.42, -0.95 };
    try skis.box(from + V{ 0.35, -0.05, 0.12 }, .{ 1.5, 0.12, 0.03 }, turned(18, 0, -6));
    try skis.box(from + V{ 0.35, 0.0, 0.17 }, .{ 1.5, 0.12, 0.03 }, turned(18, 0, -6));
    try s.hold(.{ 0.16, 0.06, 0.03 }, skis);
    var strap = s.shape();
    try strap.box(from + V{ 0.12, -0.12, 0.1 }, .{ 0.03, 0.3, 0.05 }, turned(0, 0, 14));
    try s.hold(.{ 0.02, 0.5, 0.05 }, strap);
    try kit.arms(s, kit.black, kit.black, .{ .{ -0.32, -0.62, -0.5 }, .{ 0.66, -0.46, -0.72 } });
}

// Over a soft white bulge into the air, into the snow, and on through it down a slot between two dark rocks.
pub fn pillowFall(s: *Stage) !void {
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            const pillow = 0.7 * @sin(x / 2.3 + 1) * @sin(z / 2.1) * smooth(16, 3, -z);
            return -1.7 + 0.2 * z + pillow - 3.2 * smooth(9.5, 11.5, -z) - 2.5 * smooth(15, 25, -z) - 26 * smooth(30, 80, -z);
        }
        fn hill(x: f32, z: f32) f32 {
            return -70 + 105 * smooth(-60, 260, x - 0.1 * z) * smooth(60, 220, -z) + 22 * stage.hills(x / 90, z / 90);
        }
        fn grows(x: f32, z: f32) bool {
            return z < -80 and stage.noise(x / 40, z / 40) > -0.3;
        }
    };
    s.sun(-120, 26, .{ .cirrus = 0.3, .cirrus_cover = 0.3 });
    s.keys = &.{
        .{ .pitch = -8, .yaw = 6 },                                    .{ .frame = 28, .at = .{ 0, -0.7, -5 }, .pitch = -6, .yaw = 6 },
        .{ .frame = 46, .at = .{ 0, -2.2, -10 }, .pitch = -25 },       .{ .frame = 58, .at = .{ 0, -5.9, -12.4 }, .pitch = -70 },
        .{ .frame = 100, .at = .{ 0, -5.7, -15 }, .pitch = -35 },      .{ .frame = 150, .at = .{ 0, -5.8, -17.2 }, .pitch = -12 },
        .{ .frame = 226, .at = .{ 0.05, -5.9, -17.8 }, .pitch = -12 },
    };
    var white = s.shape();
    try white.ground(0, -8, 160, 240, H.at);
    _ = try s.add(kit.snow, white);
    var far = s.shape();
    try far.ground(0, -200, 1100, 160, H.hill);
    _ = try s.add(kit.snow, far);
    try kit.trees(s, .conifer, kit.pine, 1500, 0, -230, 260, 8, H.hill, H.grows);
    var walls = s.shape();
    for ([_]f32{ -1.15, 1.2 }) |x| try walls.ball(.{ x * 1.7, -5.6, -20 }, .{ 1.45, 3.1, 2.8 });
    _ = try s.add(kit.rock, walls);
    var caps = s.shape();
    for ([_]f32{ -1.2, 1.25 }) |x| try caps.ball(.{ x * 1.75, -3.0, -20.2 }, .{ 1.3, 0.8, 2.3 });
    _ = try s.add(kit.snow, caps);
    try kit.skier(s, .{ 0.03, 0.14, 0.11 }, .{ 0.05, 0.03, 0.02 }, .{ 0.18, 0.09, 0.03 }, .{ 0.02, 0.02, 0.05 }, .{ .{ -0.42, -0.45, -0.45 }, .{ 0.4, -0.42, -0.5 } });
}

// Out of the snow beside a rock with moss on it, and up at the gap he came down.
pub fn rockGully(s: *Stage) !void {
    s.sun(20, 35, .{ .cirrus = 0.3 });
    s.keys = &.{ .{ .pitch = -6, .yaw = 4 }, .{ .frame = 143, .at = .{ 0, 0.1, 0.25 }, .pitch = -6, .yaw = 4 } };
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return -0.9 - 0.3 * z + 0.35 * stage.hills(x / 1.7, z / 1.7) + 0.05 * stage.hills(x * 3, z * 3) + 0.5 * smooth(1, 4, -x);
        }
    };
    var white = s.shape();
    try white.ground(0, -4, 60, 200, H.at);
    _ = try s.add(kit.snow, white);
    var stones = s.shape();
    const u = s.seen(0, 0.72, 0.62, 3.4);
    for ([_][2]V{ .{ .{ -0.2, 0.2, 0 }, .{ 1.0, 1.35, 1.1 } }, .{ .{ 1.75, 0.45, -0.3 }, .{ 1.0, 1.6, 1.4 } }, .{ .{ 0.85, 1.8, -1.3 }, .{ 0.7, 0.8, 0.7 } } }) |b| {
        const centre = u + b[0];
        try stones.sheet(90, 60, [2]V{ centre, b[1] }, struct {
            fn at(c: [2]V, a: f32, e: f32) V {
                const w = -std.math.tau * a;
                const p = std.math.pi * std.math.clamp(e, 0, 1);
                const d: V = .{ @sin(p) * @cos(w), -@cos(p), @sin(p) * @sin(w) };
                // Broken along its layers, not round.
                const most = @max(@abs(d[0]), @max(@abs(d[1]), @abs(d[2])));
                const r = 0.72 + 0.28 / @max(most, 0.6) + 0.1 * stage.hills(2 * d[0] + c[0][0] + d[1], 2 * d[2] - d[1]);
                return c[0] + c[1] * d * splat(r);
            }
        }.at);
    }
    _ = try s.add(.{ 0.1, 0.1, 0.075 }, stones);
    var caps = s.shape();
    try caps.ball(u + V{ 1.9, 2.0, -0.5 }, .{ 1.2, 0.5, 1.3 });
    try caps.ball(u + V{ -0.75, 0.15, 0.85 }, .{ 0.24, 0.12, 0.2 });
    try caps.ball(u + V{ -0.42, 0.03, 0.95 }, .{ 0.16, 0.09, 0.14 });
    try caps.ball(u + V{ -2.6, 1.4, -0.6 }, .{ 1.6, 1.2, 1.2 });
    _ = try s.add(kit.snow, caps);
}

// A lane between white-laden firs, and into the powder.
pub fn powderForest(s: *Stage) !void {
    const H = struct {
        fn at(x: f32, z: f32) f32 {
            return -1.75 + 0.42 * @min(z, 0) - 0.0006 * z * z * smooth(20, 60, -z) + 0.12 * stage.hills(x / 3, z / 3) + 0.25 * smooth(2, 8, @abs(x));
        }
        fn grows(x: f32, z: f32) bool {
            const half = 2.6 + 7 * smooth(22, 34, -z);
            return @abs(x) > half and z < 6;
        }
    };
    s.sun(160, 28, .{ .cloud_cover = 0.3, .cloud_depth = 10, .cloud_height = 1500, .cloud_thickness = 500 });
    const keys = try s.a.alloc(stage.Key, 14);
    for (keys, 0..) |*k, i| {
        const f = 10 * @as(f32, @floatFromInt(i));
        const z = -0.34 * f;
        k.* = .{ .frame = f, .at = .{ 0, H.at(0, z) + 1.75, z }, .pitch = -24 };
    }
    s.keys = keys;
    var white = s.shape();
    try white.ground(0, -50, 700, 260, H.at);
    _ = try s.add(kit.snow, white);
    try kit.trees(s, .conifer, kit.pine, 900, 0, -60, 70, 5.5, H.at, H.grows);
    // The snow on their boughs.
    try kit.trees(s, .conifer, kit.snow, 900, 0.12, -60.1, 70, 5.35, H.at, H.grows);
    try range(s, 900, 420, -520);
    try kit.skier(s, .{ 0.015, 0.015, 0.02 }, .{ 0.02, 0.28, 0.33 }, kit.black, kit.black, .{ .{ -0.6, -0.42, -0.4 }, .{ 0.36, -0.4, -0.6 } });
}
