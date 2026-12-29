//! Shots lit by fire, lamps and signs, and the titles.
const std = @import("std");
const bagel = @import("bagel");
const kit = @import("kit.zig");
const stage = @import("stage.zig");
const air = @import("air.zig");
const camera = @import("camera.zig");
const Stage = stage.Stage;
const V = stage.V;
const Colour = stage.Colour;
const smooth = stage.smooth;
const turned = stage.turned;
const splat = stage.splat;
const place = stage.place;

/// Night: no sun, no sky, and an exposure to see lamps by.
fn night(s: *Stage, exposure: f32) void {
    air.airless(s);
    s.environment.time_of_day = 0;
    s.environment.day_of_year = 81.25;
    s.environment.sun_illuminance = 1;
    s.environment.exposure = exposure;
}

fn lit(s: *Stage, lamps: []const bagel.Lamp) !void {
    s.lamps = try s.a.dupe(bagel.Lamp, lamps);
}

/// The film's name, white on black.
pub fn title(s: *Stage) !void {
    air.airless(s);
    s.turns = &.{};
    s.sun(180, 30, .clear);
    s.environment.lens = .{};
    s.environment.exposure = 13.7;
    s.keys = &.{.{ .at = .{ 0, 0, 14 } }};
    // Straight strokes from one place to another, and rounds by their middle, their radii and the degrees they go from and to; a letter is 1 high.
    const lines = [_][4]f32{
        .{ 0, 0, 0, 1 },            .{ 0, 1, 0.36, 1 },    .{ 0, 0.52, 0.38, 0.52 },    .{ 0, 0, 0.38, 0 },
        .{ 0.96, 0, 1.38, 1 },      .{ 1.80, 0, 1.38, 1 }, .{ 1.12, 0.34, 1.64, 0.34 }, .{ 2.80, 0.21, 2.84, 0.46 },
        .{ 2.84, 0.46, 2.5, 0.46 }, .{ 3.2, 0, 3.2, 1 },   .{ 3.2, 1, 3.76, 1 },        .{ 3.2, 0.51, 3.70, 0.51 },
        .{ 3.2, 0, 3.76, 0 },       .{ 4.12, 0, 4.12, 1 }, .{ 4.12, 0, 4.66, 0 },
    };
    const rounds = [_][6]f32{ .{ 0.36, 0.76, 0.26, 0.24, -90, 90 }, .{ 0.38, 0.26, 0.30, 0.26, -90, 90 }, .{ 2.44, 0.5, 0.44, 0.5, 48, 325 } };
    const thick = 0.16;
    var it = s.shape();
    const stroke = struct {
        fn draw(shape: *stage.Shape, a: V, b: V, more: f32) !void {
            const d = b - a;
            const long = @sqrt(d[0] * d[0] + d[1] * d[1]);
            try shape.box(((a + b) * splat(0.5) - V{ 2.33, 0.5, 0 }) * splat(0.8), V{ long + more, thick, 0.05 } * splat(0.8), turned(0, 0, -std.math.radiansToDegrees(std.math.atan2(d[1], d[0]))));
        }
    }.draw;
    for (lines) |l| try stroke(&it, .{ l[0], l[1], 0 }, .{ l[2], l[3], 0 }, if (l[0] == l[2] or l[1] == l[3]) thick else 0);
    for (rounds) |r| {
        const steps = 48;
        var last: V = undefined;
        for (0..steps + 1) |i| {
            const angle = std.math.degreesToRadians(std.math.lerp(r[4], r[5], @as(f32, @floatFromInt(i)) / steps));
            const at: V = .{ r[0] + r[2] * @cos(angle), r[1] + r[3] * @sin(angle), 0 };
            if (i > 0) try stroke(&it, last, at, 0.02);
            last = at;
        }
    }
    _ = try s.add(.{ 0.95, 0.95, 0.95 }, it);
}

/// Everything in fire's red.
fn reddened(s: *Stage) void {
    s.environment.grade.white = .{ 2.4, 0.55, 0.16 };
    s.environment.grade.saturation = 1.35;
}

pub fn houseFire(s: *Stage) !void {
    night(s, 7.5);
    reddened(s);
    s.keys = &.{ .{ .at = .{ 0, 1.6, 0 }, .pitch = 4 }, .{ .frame = 66, .at = .{ 0.4, 1.6, -0.4 }, .pitch = 4 } };
    try lit(s, &.{
        .{ .position = .{ 0.6, 1.8, -7.6 }, .light = .{ 9000, 5000, 2500 }, .radius = 0.6, .reach = 16 },
        .{ .position = .{ -1.8, 2.7, -4.2 }, .light = .{ 1500, 800, 300 }, .radius = 0.4, .reach = 9 },
        .{ .position = .{ 6, 2.0, -6.5 }, .light = .{ 4000, 2200, 900 }, .radius = 0.5, .reach = 12 },
    });
    var house = s.shape();
    try house.box(.{ 1, -0.1, -4 }, .{ 16, 0.2, 8 }, stage.no_turn);
    try house.box(.{ 1, 3.4, -4 }, .{ 16, 0.2, 8 }, stage.no_turn);
    // Its wall, but for a door and two windows.
    for ([_][4]f32{ .{ -3.2, 5.2, 0, 3.4 }, .{ 0.0, 1.2, 0, 0.9 }, .{ 0.0, 1.2, 2.1, 1.3 }, .{ 2.0, 1.8, 0, 3.4 }, .{ 3.6, 1.4, 0, 0.9 }, .{ 3.6, 1.4, 2.1, 1.3 }, .{ 6.6, 4.6, 0, 3.4 } }) |b| try house.box(.{ b[0], b[2] + b[3] / 2, -7 }, .{ b[1], b[3], 0.2 }, stage.no_turn);
    try house.box(.{ -2.4, 0.45, -3.0 }, .{ 1.6, 0.9, 1.0 }, turned(12, 0, 0));
    _ = try s.add(.{ 0.3, 0.27, 0.24 }, house);
    var posts = s.shape();
    for ([_]f32{ -2.6, 2.6, 7.6 }) |x| try posts.box(.{ x, 1.7, -2.9 }, .{ 0.32, 3.4, 0.32 }, stage.no_turn);
    try posts.box(.{ 2, 3.1, -2.9 }, .{ 16, 0.3, 0.25 }, stage.no_turn);
    _ = try s.add(.{ 0.05, 0.04, 0.035 }, posts);
    try s.glow(.box, 0, .{ 12000, 7000, 2600 }, &.{ .{ .at = .{ 1.05, 1.1, -7.3 }, .size = 2.2 }, .{ .at = .{ 0.05, 1.5, -7.6 }, .size = 1.2 }, .{ .at = .{ 3.6, 1.5, -7.6 }, .size = 1.2 } });
    var flames: [70]Stage.Glow = undefined;
    for (&flames, 0..) |*f, i| {
        const n: i32 = @intCast(i);
        f.* = .{ .at = .{ 2 + 6 * stage.hash(n, 1), 3.15 + 0.2 * stage.hash(n, 2), -5 + 2 * stage.hash(n, 3) }, .size = 0.35 + 0.25 * stage.hash(n, 4), .turn = turned(180 * stage.hash(n, 5), 90 * stage.hash(n, 6), 0) };
    }
    try s.glow(.box, 1, .{ 1500, 650, 120 }, &flames);
    var nozzle = s.shape();
    try nozzle.tube(&.{ .{ 0.5, -0.65, -0.2 }, .{ 0.22, -0.36, -0.7 }, .{ 0.12, -0.24, -0.95 } }, &.{ 0.09, 0.06, 0.07 });
    try nozzle.ring(.{ 0.16, -0.2, -0.78 }, .{ 1, 0.2, 0.3 }, 0.1, 0.018);
    try s.hold(kit.black, nozzle);
}

pub fn insideFire(s: *Stage) !void {
    night(s, 8);
    reddened(s);
    s.keys = &.{ .{ .at = .{ 0, 1.3, 0 }, .pitch = 2 }, .{ .frame = 139, .at = .{ 0.5, 1.4, -0.7 }, .pitch = 2 } };
    try lit(s, &.{
        .{ .position = .{ 0.4, 1.2, -4.6 }, .light = .{ 7000, 3600, 1400 }, .radius = 0.8, .reach = 12 },
        .{ .position = .{ -1.8, 1.0, -3 }, .light = .{ 1800, 900, 300 }, .radius = 0.5, .reach = 7 },
    });
    var room = s.shape();
    for ([_][2]V{ .{ .{ 0, -0.1, -2 }, .{ 8, 0.2, 10 } }, .{ .{ 0, 2.7, -2 }, .{ 8, 0.2, 10 } }, .{ .{ -2.6, 1.3, -2 }, .{ 0.2, 2.8, 10 } }, .{ .{ 2.6, 1.3, -2 }, .{ 0.2, 2.8, 10 } }, .{ .{ 0, 1.3, -6 }, .{ 6, 2.8, 0.2 } } }) |b| try room.box(b[0], b[1], stage.no_turn);
    _ = try s.add(.{ 0.3, 0.26, 0.22 }, room);
    var beams = s.shape();
    try beams.box(.{ -0.95, 1.3, -1.7 }, .{ 0.24, 2.8, 0.2 }, stage.no_turn);
    try beams.box(.{ 1.25, 1.3, -1.6 }, .{ 0.26, 2.8, 0.22 }, stage.no_turn);
    try beams.box(.{ 0.1, 1.2, -1.75 }, .{ 1.9, 0.18, 0.04 }, turned(0, 0, -14));
    try beams.tube(&.{ .{ 0.72, 0, -0.8 }, .{ 0.68, 2.7, -0.95 } }, &.{0.04});
    _ = try s.add(kit.black, beams);
    var flames: [90]Stage.Glow = undefined;
    for (&flames, 0..) |*f, i| {
        const n: i32 = @intCast(i);
        f.* = .{ .at = .{ 2.2 * stage.hash(n, 1), 1.3 + 1.2 * stage.hash(n, 2), -5 + 0.8 * stage.hash(n, 3) }, .size = 0.55 + 0.35 * stage.hash(n, 4), .turn = turned(180 * stage.hash(n, 5), 90 * stage.hash(n, 6), 0) };
    }
    try s.glow(.box, 0, .{ 5000, 2300, 500 }, &flames);
    try kit.arms(s, .{ 0.1, 0.07, 0.04 }, kit.black, .{ .{ -0.12, -0.35, -0.6 }, .{ 0.2, -0.28, -0.68 } });
    var hose = s.shape();
    try hose.tube(&.{ .{ -0.3, -0.42, -0.4 }, .{ 0.35, -0.24, -0.78 } }, &.{0.055});
    try s.hold(.{ 0.2, 0.06, 0.03 }, hose);
}

pub fn sparkTunnel(s: *Stage) !void {
    night(s, 8.4);
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ 0, 1.0, 0 }, .pitch = 5 }, .{ .frame = 62, .at = .{ 0, 1.0, -1.2 }, .pitch = 5 } };
    try lit(s, &.{.{ .position = .{ 0, 1.6, -11.4 }, .light = .{ 60000, 26000, 5000 }, .radius = 0.8, .reach = 30 }});
    var hall = s.shape();
    for ([_][2]V{ .{ .{ 0, -0.1, -9 }, .{ 9, 0.2, 24 } }, .{ .{ 0, 5.1, -9 }, .{ 9, 0.2, 24 } }, .{ .{ -4.4, 2.5, -9 }, .{ 0.2, 5.4, 24 } }, .{ .{ 4.4, 2.5, -9 }, .{ 0.2, 5.4, 24 } }, .{ .{ 0, 2.5, -17 }, .{ 9, 5.4, 0.2 } } }) |b| try hall.box(b[0], b[1], stage.no_turn);
    for (0..5) |i| try hall.box(.{ 0, 4.85, -3 - 3 * @as(f32, @floatFromInt(i)) }, .{ 9, 0.4, 0.35 }, stage.no_turn);
    _ = try s.add(.{ 0.24, 0.2, 0.16 }, hall);
    const man = try kit.person(s, .{ .top = kit.black, .legs = kit.black }, .spread);
    try man.put(s, .{ .position = .{ 0, 0, -12 }, .scale = 1, .rotation = turned(180, 0, 0) });
    // What a wheel of burning wire throws off: each spark flies from the ring, and falls.
    s.sparks = try s.glowing(.rod, 0, .{ 60000, 26000, 5000 }, 900);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            for (0..900) |i| {
                const n: i32 = @intCast(i);
                const age = @mod(t / 34 + 0.5 + 0.5 * stage.hash(n, 1), 1);
                const born = t - 34 * age;
                const a = -born * 0.42 + 0.3 * stage.hash(n, 2);
                const from = V{ 1.05 * @cos(a), 1.6 + 1.05 * @sin(a), -11.7 };
                const speed = 4.0 + 1.5 * stage.hash(n, 3);
                const way = V{ -@sin(a), @cos(a), 0.5 * stage.hash(n, 4) } * splat(-speed);
                const secs = 34 * age / 29.97;
                const at = from + way * splat(secs) + V{ 0, -4.9 * secs * secs, 0 };
                const now = way + V{ 0, -9.8 * secs, 0 };
                try st.put(st.sparks + i, st.along(.{ at[0], @max(at[1], 0.03), at[2] }, now, 0.5 * (1 - 0.6 * age)));
            }
        }
    }.move;
}

/// `along` metres down the ice run of assets/ice.py, `right` of its middle and `up`.
fn onIce(along: f32, right: f32, up: f32) V {
    const bend = 75.0;
    const a = along / bend;
    return .{ -bend * (1 - @cos(a)) + right * @cos(a), up, -bend * @sin(a) - right * @sin(a) };
}

/// Feet first down an ice run at night, a yellow lamp over it and small white ones in it.
pub fn nightRun(s: *Stage) !void {
    night(s, 6.4);
    // A street lamp near by is some thirty times as wide as the sun.
    s.app.renderer.shadows.wide = 30;
    s.turns = &.{};
    // From the left wall over to the right one, as the bend throws him: frame, right, up, and how he looks.
    const rides = [_][6]f32{ .{ 0, -0.70, 0.44, -10.3, 23.2, 17 }, .{ 7, -0.10, 0.42, -21.9, 16.0, -4 }, .{ 15, 0.85, 0.70, -31.3, 10.2, -36 }, .{ 23, 1.05, 0.84, -38.8, 9.5, -46 }, .{ 30, 1.12, 0.88, -42.1, 4.8, -51 }, .{ 37, 1.12, 0.88, -46.0, 3.1, -50 }, .{ 42, 1.08, 0.86, -51.4, 2.8, -48 } };
    const keys = try s.a.alloc(stage.Key, rides.len);
    for (keys, rides) |*k, o| k.* = .{ .frame = o[0], .at = onIce(o[0], o[1], o[2]), .yaw = o[3], .pitch = o[4], .roll = o[5] };
    s.keys = keys;
    // Every lamp but the small ones burns yellow; the print has that, so that their light can be plain.
    const print: V = .{ 1, 0.40, 0.10 };
    s.environment.grade.white = print;
    const white: V = V{ 120, 165, 270 } / print;
    try lit(s, &.{
        .{ .position = onIce(15.5, -0.5, 2.4), .light = white, .radius = 0.12, .reach = 16 },
        .{ .position = onIce(32, -0.5, 2.4), .light = white, .radius = 0.12, .reach = 16 },
        .{ .position = onIce(48.5, -0.5, 2.4), .light = white, .radius = 0.12, .reach = 16 },
        // The far lamp's body, so that no ray takes it for a light of its own; the scene's sun is its light.
        .{ .position = .{ 0, 0, 0 }, .light = splat(0.01), .radius = 0.6, .reach = 90, .highlight = 0 },
    });
    try s.glow(.box, 1, V{ 2000, 2900, 4600 } / print, &.{ .{ .at = onIce(15.5, -0.5, 2.5), .size = 0.07 }, .{ .at = onIce(32, -0.5, 2.5), .size = 0.07 }, .{ .at = onIce(48.5, -0.5, 2.5), .size = 0.07 } });
    s.movers[0] = try s.glowing(.box, 0, splat(600000), 1);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const from = st.eye(t).at;
            // He passes under a lamp that stands behind the boards. It is the scene's sun, which alone throws shadows: they sweep over the ice as he goes.
            const way = onIce(24, 6.5, 9) - from;
            const far = bagel.math.length(way);
            const at = camera.sunAt(std.math.atan2(way[0], -way[2]) * std.math.deg_per_rad, std.math.asin(way[1] / far) * std.math.deg_per_rad);
            const e = &st.app.environment;
            e.latitude = at.latitude;
            e.time_of_day = at.hour;
            // A house by the run hides it at first, and a wood later on.
            e.sun_illuminance = 58000 / (far * far) * (0.04 + 0.96 * smooth(7, 13, t)) * (1 - 0.5 * smooth(28, 42, t));
            // Another far down the hill stays ahead of him: frame, degrees from straight ahead, and up.
            const seen = [_][3]f32{ .{ 0, -17, 49 }, .{ 7, -25, 47 }, .{ 15, -48, 45 }, .{ 30, -65, 50 }, .{ 42, -79, 52 } };
            var i: usize = 0;
            while (i + 2 < seen.len and t > seen[i + 1][0]) i += 1;
            const along = std.math.clamp((t - seen[i][0]) / (seen[i + 1][0] - seen[i][0]), 0, 1);
            const turn = turned(std.math.lerp(seen[i][1], seen[i + 1][1], along), std.math.lerp(seen[i][2], seen[i + 1][2], along), 0);
            const there = from + bagel.math.rotate(turn, .{ 0, 0, -60 });
            st.lamps[3].position = there;
            // It lights the ice at the right, until the boards hide it there.
            st.lamps[3].light = splat(4.5e5 * (1 - 0.8 * smooth(18, 36, t)));
            try st.put(st.movers[0], .{ .position = there, .scale = 0.6, .rotation = stage.no_turn });
        }
    }.move;
    _ = try s.use("ice_run", .ground, place.still);
    _ = try s.use("ice_rider", .camera, .{ .position = .{ 0.02, -0.10, 0.68 }, .scale = 1, .rotation = stage.no_turn });
}

pub fn startHut(s: *Stage) !void {
    s.sun(10, 40, .{ .cloud_cover = 0.6, .cloud_depth = 8 });
    s.environment.exposure = 13.9;
    s.keys = &.{ .{ .at = .{ 0, 1.9, 0 }, .pitch = -44 }, .{ .frame = 46, .at = .{ 0, 1.6, -1.6 }, .pitch = -42 } };
    try lit(s, &.{.{ .position = .{ 0, 3.2, -2 }, .light = .{ 700, 560, 380 }, .radius = 0.4, .reach = 9 }});
    var ice = s.shape();
    try ice.box(.{ 0, 0.05, -5 }, .{ 1.9, 0.14, 13 }, turned(0, -4, 0));
    _ = try s.add(.{ 0.75, 0.82, 0.86 }, ice);
    var wood = s.shape();
    try wood.box(.{ 0, -0.15, -3 }, .{ 7, 0.1, 10 }, stage.no_turn);
    for (0..9) |i| {
        const z = 1 - 0.95 * @as(f32, @floatFromInt(i));
        for ([_]f32{ -2.7, 2.7 }) |x| try wood.box(.{ x, 1.5, z }, .{ 0.14, 3.2, 0.14 }, stage.no_turn);
        try wood.box(.{ 0, 3.2, z }, .{ 6, 0.2, 0.12 }, stage.no_turn);
    }
    for ([_]f32{ 0.6, 1.4, 2.2 }) |y| try wood.box(.{ 2.75, y, -3 }, .{ 0.08, 0.16, 9 }, stage.no_turn);
    for ([_]f32{ 0.9, 2.6 }) |y| try wood.box(.{ -2.75, y, -3 }, .{ 0.08, 0.2, 9 }, stage.no_turn);
    try wood.box(.{ 0, 3.5, -3 }, .{ 7, 0.06, 10 }, stage.no_turn);
    try wood.box(.{ 3.1, 1.5, -3 }, .{ 0.06, 3.4, 10 }, stage.no_turn);
    _ = try s.add(.{ 0.14, 0.08, 0.045 }, wood);
    var sled = s.shape();
    for ([_]f32{ -0.17, 0.17 }) |x| try sled.tube(&.{ .{ x, 0.22, -0.4 }, .{ x, 0.9, -0.75 }, .{ x, 1.05, -1.0 }, .{ x, 0.95, -1.1 } }, &.{0.022});
    try sled.box(.{ 0, 0.2, -1.4 }, .{ 0.42, 0.1, 1.4 }, stage.no_turn);
    s.movers[0] = try s.add(kit.black, sled);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            try st.put(st.movers[0], .{ .position = .{ 0.22 - 0.2 * smooth(10, 40, t), 0, st.eye(t).at[2] - 0.15 * smooth(20, 46, t) }, .scale = 1, .rotation = turned(-8 * smooth(20, 46, t), 0, 0) });
        }
    }.move;
    var legs = s.shape();
    for ([_]f32{ -0.16, 0.16 }) |x| try legs.tube(&.{ .{ x, -0.8, 0.02 }, .{ x * 1.2, -1.15, -0.25 }, .{ x, -1.6, 0.0 } }, &.{ 0.1, 0.08, 0.06 });
    try s.hold(.{ 0.02, 0.05, 0.25 }, legs);
    try kit.arms(s, .{ 0.02, 0.05, 0.25 }, kit.black, .{ .{ -0.2, -0.78, -0.35 }, .{ 0.2, -0.78, -0.35 } });
}

pub fn neonAlley(s: *Stage) !void {
    night(s, 5.2);
    s.keys = &.{ .{ .at = .{ 0, 1.5, 0 }, .pitch = 4 }, .{ .frame = 40, .at = .{ 0, 1.5, 2.2 }, .pitch = 4 } };
    const violet = V{ 520, 130, 900 };
    try lit(s, &.{
        .{ .position = .{ -1.3, 2.6, -3 }, .light = violet, .radius = 0.4, .reach = 9 },
        .{ .position = .{ 1.3, 2.8, -1.5 }, .light = violet * splat(1.3), .radius = 0.4, .reach = 9 },
        .{ .position = .{ 0.3, 3, -9 }, .light = .{ 150, 260, 520 }, .radius = 0.5, .reach = 12 },
        .{ .position = .{ -1.2, 1.4, -5 }, .light = .{ 40, 300, 200 }, .radius = 0.4, .reach = 5 },
    });
    var walls = s.shape();
    try walls.box(.{ 0, -0.05, -10 }, .{ 5, 0.1, 40 }, stage.no_turn);
    for (0..9) |i| {
        const z = 4 - 2.9 * @as(f32, @floatFromInt(i));
        const n: i32 = @intCast(i);
        try walls.box(.{ -2.15 - 0.1 * stage.hash(n, 1), 2.6, z }, .{ 0.5, 5.2, 2.7 }, stage.no_turn);
        try walls.box(.{ 2.15 + 0.1 * stage.hash(n, 2), 2.6, z }, .{ 0.5, 5.2, 2.7 }, stage.no_turn);
        for ([_]f32{ -1.78, 1.78 }) |x| for (0..8) |k| try walls.box(.{ x, 0.3 + 0.28 * @as(f32, @floatFromInt(k)), z }, .{ 0.06, 0.03, 2.2 }, stage.no_turn);
    }
    _ = try s.add(.{ 0.35, 0.34, 0.36 }, walls);
    var ring: [30]Stage.Glow = undefined;
    for (&ring, 0..) |*g, i| {
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 30;
        g.* = .{ .at = .{ 1.62 - 0.02 * @sin(a), 2.55 + 0.34 * @sin(a), -2.2 + 0.34 * @cos(a) }, .size = 0.09, .turn = turned(90, 0, -a / std.math.rad_per_deg + 90) };
    }
    try s.glow(.rod, 0, .{ 9000, 1500, 7000 }, &ring);
    try s.glow(.rod, 1, .{ 900, 3000, 9000 }, &.{ .{ .at = .{ 0.35, 3.2, -6 }, .size = 1.5, .turn = turned(0, 0, 90) }, .{ .at = .{ 0.55, 3.2, -6 }, .size = 1.5, .turn = turned(0, 0, 90) }, .{ .at = .{ -0.4, 3.4, -8 }, .size = 1.2 } });
    try s.glow(.rod, 2, .{ 9000, 700, 1200 }, &.{ .{ .at = .{ -1.6, 2.4, -2.4 }, .size = 0.6, .turn = turned(90, 0, 20) }, .{ .at = .{ -1.6, 2.6, -2.6 }, .size = 0.4, .turn = turned(90, 0, 70) } });
    const girl = try kit.person(s, .{ .top = .{ 0.03, 0.03, 0.035 }, .legs = kit.black, .head = .{ 0.2, 0.1, 0.07 } }, .spread);
    @memcpy(s.movers[0..4], &girl.parts);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            for (st.movers[0..4]) |part| try st.put(part, .{ .position = .{ 0.15 + 0.1 * @sin(t / 7), 0.03 * @abs(@sin(t / 4)), e.at[2] - 1.5 }, .scale = 0.97, .rotation = turned(180 + 170 * smooth(4, 24, t), 0, 0) });
        }
    }.move;
}
