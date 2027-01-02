const std = @import("std");
const bagel = @import("bagel");
const dirt = @import("dirt.zig");
const camera = @import("camera.zig");
const stage = @import("stage.zig");
const place = stage.place;
const math = bagel.math;
const Stage = stage.Stage;
const V = stage.V;
const smooth = stage.smooth;
const splat = stage.splat;
const turned = stage.turned;

const broken: bagel.Weather = .{ .cloud_cover = 0.20, .cloud_depth = 9, .cloud_height = 1700, .cloud_thickness = 450, .cloud_size = 1.5, .cirrus = 0.5 };
const bicycle = dirt.bicycle;

const written align(4) = @embedFile("fjord").*;
const plants = [_]struct { []const u8, f32 }{ .{ "meadow", 0.7 }, .{ "meadow_other", 0.5 }, .{ "hay", 0.8 }, .{ "hay_other", 0.9 }, .{ "scrub", 0.6 }, .{ "scrub_other", 0.5 }, .{ "fern", 0.7 } };
const reach = 370;

fn numbers() []align(4) const f32 {
    return @alignCast(std.mem.bytesAsSlice(f32, written[0..]));
}

fn onRoad(right: f32, z: f32) V {
    const all = numbers()[4..];
    const f = std.math.clamp(z + reach, 0, 2 * reach - 0.01);
    const i: usize = @intFromFloat(f);
    const u = f - @floor(f);
    return .{ std.math.lerp(all[2 * i], all[2 * i + 2], u) + right, std.math.lerp(all[2 * i + 1], all[2 * i + 3], u), z };
}

fn land(s: *Stage, at: bagel.Instance) !bool {
    return numbers().len > 0 and try s.use("pass_valley", .ground, at) and try s.use("pass_far", .ground, at);
}

fn light(s: *Stage, to_right: f32, up: f32) void {
    s.environment.atmosphere.mie_scattering = 12e-6;
    s.sun(to_right, up, broken);
    s.environment.exposure -= 1.35;
    s.environment.grade.saturation = 1.2;
    s.environment.grade.power = @splat(1.2);
}

fn road(s: *Stage) !bool {
    if (!try land(s, place.still)) return false;
    inline for (.{ "pass_near", "pass_road", "pass_mid" }) |name| _ = try s.use(name, .ground, place.still);
    const all = numbers();
    var rest = all[4 + 2 * (2 * reach + 1) ..][0 .. 6 * @as(usize, @intFromFloat(all[0]))];
    while (rest.len > 0) : (rest = rest[6..]) {
        try s.stand(&plants, rest[0..6]);
    }
    return true;
}

fn person(s: *Stage, name: []const u8, skin: []const u32) !?usize {
    const mesh = try dirt.worn(s, name) orelse return null;
    for (skin) |i| try s.app.setFinish(mesh, i, .{ .skin = .{ 0.3, 0.12, 0.07 }, .skin_depth = 0.02, .specular = 0.5 });
    return try s.addAt(mesh, place.still);
}

fn riding(right: f32, z: f32) bagel.Instance {
    const a = onRoad(right, z - 0.5);
    const b = onRoad(right, z + 0.5);
    const way = a - b;
    return .{ .position = onRoad(right, z) + V{ 0, 0.035, 0 }, .scale = 1, .rotation = turned(std.math.atan2(way[0], -way[2]) / std.math.rad_per_deg, std.math.atan2(way[1], -way[2]) / std.math.rad_per_deg, 0) };
}

fn flying(eyes: V, turn: math.Quat) bagel.Instance {
    const lie = stage.times(turn, turned(0, -80, 0));
    return .{ .position = eyes - math.rotate(lie, V{ 0, 1.677, -0.014 }), .scale = 1, .rotation = lie };
}

pub fn roadRider(s: *Stage) !void {
    light(s, 171, 31);
    s.turns = &.{};
    const from = onRoad(2.35, 0);
    s.keys = try s.a.dupe(stage.Key, &.{ .{ .at = from + V{ 0, 1.0, 0 }, .yaw = 180, .pitch = 2 }, .{ .frame = 26, .at = from + V{ 0.25, 1.0, 0.05 }, .yaw = 178, .pitch = 2 } });
    if (!try road(s) or !try bicycle.add(s, "road_bike", null, 0)) return;
    s.movers[5] = try person(s, "road_stand", &.{ 3, 10 }) orelse return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const at = riding(2.42, 1.85);
            const sway = @sin(t / 9);
            try bicycle.put(st, 0, at, 0, 4 + 2 * sway);
            try st.put(st.movers[5], .{ .position = at.position, .scale = 1, .rotation = stage.times(at.rotation, turned(0.5 * sway, 0, 0.4 * sway)) });
        }
    }.move;
}

fn onFly(right: f32, z: f32) V {
    return .{ right + 0.191 + z * (-0.0262 + z * (-1.34e-4 - z * 1.59e-5)), -0.057 + z * (-8.4e-4 + z * (6.97e-5 + z * (5.08e-7 - z * 7.75e-9))), z };
}

fn heath(s: *Stage) !void {
    try s.plant(&.{ .{ "turf", "turf_other" }, .{ "turf_rusty", "turf_rusty_other" }, .{ "birch_shoot", "birch_shoot_other" }, .{ "heather", "heather_other" } }, &stands);
}
const stands align(4) = @embedFile("heath").*;

fn meeting(s: *Stage) !bool {
    light(s, 191.5, 30.7);
    s.environment.exposure -= 0.81;
    s.environment.grade = .{
        .white = .{ 0.826, 1, 1.272 },
        .mix = .{ .{ 0.866, -0.107, 0.066 }, .{ -0.338, 0.881, 0.245 }, .{ -0.255, -0.024, 1.048 } },
        .slope = .{ 1.235, 1.284, 1.308 },
        .offset = .{ -0.0045, -0.0026, 0.0015 },
        .power = .{ 1.571, 1.881, 2.15 },
        .saturation = 0.983,
    };
    s.environment.atmosphere.rayleigh_scattering *= @splat(0.75);
    s.environment.atmosphere.mie_scattering = 3e-6;
    s.environment.atmosphere.mie_absorption = 1e-7;
    s.environment.atmosphere.mie_scale_height = 20_000;
    s.environment.atmosphere.mie_anisotropy = 0.65;
    s.app.renderer.steps.shadows.settings.reach.far = 4000;
    s.environment.weather.cloud_cover = 0.13;
    s.environment.weather.cloud_height = 2600;
    s.environment.weather.cirrus = 0.6;
    s.environment.weather.wind_speed = 1;
    s.environment.weather.wind_direction = 0.9;
    s.environment.seconds = 6000;
    s.turns = &.{};
    inline for (.{ "fly_near", "fly_crags", "fly_road", "fly_hill", "fly_far", "fly_beyond" }) |name| _ = try s.use(name, .ground, place.still);
    try heath(s);
    if (!try bicycle.add(s, "road_bike", "road_ride", 0)) return false;
    s.movers[5] = try person(s, "suit_fly", &.{11}) orelse return false;
    s.movers[6] = try s.addAt(try s.model("suit_wing") orelse return false, place.still);
    s.lamps = &fill;
    return true;
}

fn ridden(t: f32) f32 {
    return t * (0.26 + 0.0017 * t);
}

fn meet(st: *Stage, t: f32, box: @import("plume").Box) !void {
    const eyes = flown(t);
    const him = flying(eyes, camera.eye(&beside, &.{}, t).turn);
    try st.put(st.movers[5], him);
    try st.put(st.movers[6], him);
    const app = st.app;
    const plume = &app.extras().plume;
    if (plume.cloud == null) try plume.draw(app, box);
    plume.cloud.?.box.ground = box.ground;
    const went = eyes - flown(t - 1);
    const feet = him.position + V{ 0, 0.05, 0.1 };
    const frames = std.math.clamp(t - smoked, 0, 2);
    smoked = t;
    if (frames > 0) for ([_]f32{ -0.16, 0.16 }) |x|
        plume.throw(.{ .at = feet + V{ x, 0, 0 }, .round = 0.18, .moved = went * splat(frames), .velocity = went * splat(4), .turmoil = 2.2, .thick = 7, .uneven = 0.8 });
    try bicycle.put(st, 0, .{ .position = onFly(1.13, 10.44 - ridden(t)) + V{ 0, 0.03, 0 }, .scale = 1, .rotation = turned(1.5, 0, 0) }, ridden(t), 0);
}

fn flown(t: f32) V {
    const last = dive[dive.len - 1];
    const c = camera.eye(&dive, &.{}, t).at + camera.eye(&beside, &.{}, t).at + V{ 0, 0.004 * @sin(t / 5), 0 };
    return c + (last.at - dive[dive.len - 2].at) * splat(@max(t - last.frame, 0) / (last.frame - dive[dive.len - 2].frame));
}

const dive = [_]stage.Key{
    .{ .frame = 0, .at = .{ 0.16, 16.06, 87.47 }, .yaw = -8.4, .pitch = -23.3, .roll = 11.0 },
    .{ .frame = 5, .at = .{ 0.13, 14.19, 77.83 }, .yaw = -7.5, .pitch = -23.9, .roll = 11.0 },
    .{ .frame = 10, .at = .{ 0.10, 12.31, 68.19 }, .yaw = -6.6, .pitch = -24.6, .roll = 11.0 },
    .{ .frame = 15, .at = .{ 0.14, 10.41, 58.58 }, .yaw = -5.7, .pitch = -24.8, .roll = 10.8 },
    .{ .frame = 20, .at = .{ -0.04, 8.47, 49.21 }, .yaw = -3.9, .pitch = -24.5, .roll = 10.5 },
    .{ .frame = 25, .at = .{ -0.26, 6.82, 39.87 }, .yaw = -1.7, .pitch = -25.0, .roll = 10.6 },
    .{ .frame = 30, .at = .{ -0.45, 5.33, 30.63 }, .yaw = 1.4, .pitch = -25.6, .roll = 10.3 },
    .{ .frame = 35, .at = .{ -0.52, 4.13, 21.48 }, .yaw = 7.8, .pitch = -26.4, .roll = 9.7 },
    .{ .frame = 40, .at = .{ -0.45, 3.18, 12.44 }, .yaw = 19.5, .pitch = -27.5, .roll = 9.2 },
    .{ .frame = 45, .at = .{ -0.44, 2.57, 3.49 }, .yaw = 41.1, .pitch = -29.2, .roll = 7.8 },
    .{ .frame = 50, .at = .{ -0.42, 2.28, -5.35 }, .yaw = 76.7, .pitch = -30.7, .roll = 4.9 },
    .{ .frame = 55, .at = .{ -0.27, 2.17, -14.09 }, .yaw = 122.2, .pitch = -29.0, .roll = -0.1 },
    .{ .frame = 60, .at = .{ 0.19, 2.32, -22.73 }, .yaw = 153.9, .pitch = -26.3, .roll = -1.7 },
    .{ .frame = 65, .at = .{ 0.89, 2.35, -31.25 }, .yaw = 170.0, .pitch = -24.9, .roll = -1.3 },
    .{ .frame = 70, .at = .{ 1.22, 2.10, -39.67 }, .yaw = 174.5, .pitch = -24.2, .roll = -1.4 },
    .{ .frame = 75, .at = .{ 1.37, 2.05, -47.97 }, .yaw = 174.5, .pitch = -23.2, .roll = -1.5 },
};

const beside = [_]stage.Key{
    .{ .frame = 47, .at = .{ -0.042, -0.082, 0.199 }, .yaw = 2.2, .pitch = 0.1, .roll = 19.5 },
    .{ .frame = 49, .at = .{ -0.032, -0.076, 0.196 }, .yaw = -0.8, .pitch = 2.2, .roll = 18.3 },
    .{ .frame = 51, .at = .{ -0.016, -0.087, 0.248 }, .yaw = 0.3, .pitch = 0.9, .roll = 19.9 },
    .{ .frame = 53, .at = .{ 0.001, -0.082, 0.273 }, .yaw = 1.1, .pitch = 2.8, .roll = 17.5 },
    .{ .frame = 55, .at = .{ -0.001, -0.091, 0.289 }, .yaw = 3.0, .pitch = 4.2, .roll = 20.3 },
    .{ .frame = 57, .at = .{ 0.008, -0.077, 0.293 }, .yaw = 1.4, .pitch = 3.8, .roll = 9.9 },
    .{ .frame = 60, .at = .{ 0.001, -0.054, 0.288 }, .yaw = 3.3, .pitch = 7.0, .roll = 5.2 },
    .{ .frame = 65, .at = .{ -0.012, -0.058, 0.302 }, .yaw = 4.6, .pitch = 6.8, .roll = 1.7 },
    .{ .frame = 69, .at = .{ -0.004, -0.086, 0.316 }, .yaw = 3.2, .pitch = 4.7, .roll = -3.7 },
    .{ .frame = 74, .at = .{ 0.016, -0.080, 0.318 }, .yaw = 2.8, .pitch = 4.5, .roll = -5.8 },
};
var fill = [1]bagel.Lamp{.{ .position = @splat(0) }};
var smoked: f32 = 0;

pub fn wingsuitRoad(s: *Stage) !void {
    s.keys = &dive;
    if (!try meeting(s)) return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            fill = .{.{ .position = flown(t) + V{ 0, 0.25, -1.5 }, .light = .{ 46_000, 42_000, 37_000 }, .radius = 0.3, .reach = 2.6, .facing = .{ 0, -0.25, 1.5 }, .spread = 0.45, .highlight = 0 }};
            try meet(st, t, .{ .cells = .{ 48, 56, 288 }, .cell = 0.08, .from = .{ -1.9, -0.05, 1.6 }, .ground = @max(onFly(0, e.at[2] + 4)[1], e.at[1] - 3.2), .colour = .{ 0.90, 0.89, 0.875 }, .sinks = 0.05, .thins = 0.5, .torn = 0.9 });
        }
    }.move;
}

pub fn roadPass(s: *Stage) !void {
    const met = struct {
        fn met(t: f32) f32 {
            return 35.31 + 0.917 * t;
        }
    }.met;
    const zoom = [_]stage.Key{ .{ .at = .{ 135, 0, 0 } }, .{ .frame = 17, .at = .{ 135, 0, 0 } }, .{ .frame = 20, .at = .{ 133, 0, 0 } }, .{ .frame = 22, .at = .{ 118.6, 0, 0 } }, .{ .frame = 24, .at = .{ 110.1, 0, 0 } }, .{ .frame = 29, .at = .{ 101.8, 0, 0 } }, .{ .frame = 34, .at = .{ 98.8, 0, 0 } }, .{ .frame = 50, .at = .{ 98.8, 0, 0 } } };
    const looks = [_]stage.Key{ .{ .at = .{ 197.0, 7.9, -2.1 } }, .{ .frame = 4, .at = .{ 195.9, 6.8, -1.0 } }, .{ .frame = 8, .at = .{ 197.0, 5.8, -1.1 } }, .{ .frame = 14, .at = .{ 207.8, 3.2, -2.8 } }, .{ .frame = 17, .at = .{ 232.9, 2.4, -4.5 } }, .{ .frame = 19, .at = .{ 253.2, 2.8, -4.9 } }, .{ .frame = 20, .at = .{ 264.2, 2.9, -5.2 } }, .{ .frame = 22, .at = .{ 290.4, 1.7, -5.1 } }, .{ .frame = 24, .at = .{ 307.1, 0.8, -4.8 } }, .{ .frame = 29, .at = .{ 328.5, -0.5, -3.5 } }, .{ .frame = 34, .at = .{ 332.5, -0.5, -3.4 } }, .{ .frame = 39, .at = .{ 333.4, -0.5, -3.3 } }, .{ .frame = 50, .at = .{ 333.4, -0.6, -3.3 } } };
    const way = try s.a.alloc(stage.Key, 52);
    for (way, 0..) |*k, i| {
        const t: f32 = @floatFromInt(i);
        const look = camera.eye(&looks, &.{}, t).at;
        k.* = .{ .frame = t, .at = onFly(1.19, 10.44 - ridden(met(t)) - 0.95) + V{ 0, 0.99, 0 }, .yaw = look[0], .pitch = look[1], .roll = look[2] };
    }
    s.keys = way;
    if (!try meeting(s)) return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            st.shot.fov = camera.eye(&zoom, &.{}, t).at[0];
            const e = st.eye(t);
            const rider = onFly(1.13, 10.44 - ridden(met(t))) + V{ 0, 1.4, 0 };
            fill = .{.{ .position = rider + V{ 0, 0.3, -1.7 }, .light = .{ 30_000, 27_500, 24_000 }, .radius = 0.3, .reach = 2.8, .facing = .{ 0, -0.25, 1.5 }, .spread = 0.5, .highlight = 0 }};
            try meet(st, met(t), .{ .cells = .{ 64, 40, 320 }, .cell = 0.16, .from = .{ -8.5, -0.05, -38 }, .ground = onFly(0, e.at[2])[1], .colour = .{ 0.90, 0.89, 0.875 }, .sinks = 0.05, .thins = 0.25, .torn = 0.9 });
        }
    }.move;
}

pub fn smokeSummit(s: *Stage) !void {
    light(s, 30, 33);
    s.environment.exposure -= 0.4;
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ 0, 0.14, 2.84 }, .pitch = -3 }, .{ .frame = 78, .at = .{ 0, 0.14, 2.88 }, .pitch = -3 }, .{ .frame = 86, .at = .{ 0, 0.05, 3.15 }, .pitch = -2 }, .{ .frame = 99, .at = .{ 0, -1.0, 7.5 }, .pitch = 6 } };
    if (numbers().len == 0) return;
    const summit = numbers()[1..4];
    if (!try land(s, .{ .position = .{ -summit[0], -summit[2], -summit[1] }, .scale = 1, .rotation = stage.no_turn })) return;
    inline for (.{ "crag", "summit", "summit_mid" }) |name| _ = try s.use(name, .ground, place.still);
    s.movers[0] = try person(s, "suit_stand", &.{11}) orelse return;
    s.movers[1] = try person(s, "suit_fly", &.{11}) orelse return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const away: bagel.Instance = .{ .position = .{ 0, -500, 0 }, .scale = 1, .rotation = stage.no_turn };
            const bend = 12 * smooth(74, 86, t);
            const lean = turned(180 + 1.2 * @sin(t / 13), -16 - bend + 0.6 * @sin(t / 9), 0.8 * @sin(t / 17));
            try st.put(st.movers[0], if (t < 86) .{ .position = .{ 0, -1.16, 1.65 }, .scale = 1, .rotation = lean } else away);
            const e = st.eye(t);
            const off = 86 - t;
            const down = smooth(84, 95, t);
            const lie = stage.times(turned(180, 0, 0), turned(0, -34 - 48 * down, 0));
            try st.put(st.movers[1], if (t < 86) away else .{ .position = e.at + V{ 0.01 * off, -0.02 - 0.10 * down, -0.78 + 0.10 * down } - math.rotate(lie, V{ 0, 1.677, -0.014 }), .scale = 1, .rotation = lie });
        }
    }.move;
}

pub fn gorgeDrop(s: *Stage) !void {
    light(s, -42, 47);
    s.environment.exposure -= 1.6;
    s.turns = &.{};
    s.keys = &.{ .{ .pitch = 6 }, .{ .frame = 19, .pitch = 10 }, .{ .frame = 29, .at = .{ 0, -0.44, 0 }, .pitch = 27 }, .{ .frame = 39, .at = .{ 0, -1.97, 0 }, .pitch = 45 }, .{ .frame = 49, .at = .{ 0, -4.58, 0 }, .pitch = 118, .yaw = 6 }, .{ .frame = 59, .at = .{ 0, -8.28, 0 }, .pitch = 186, .yaw = 14 }, .{ .frame = 69, .at = .{ 0, -13.07, 0 }, .pitch = 227, .yaw = 20 }, .{ .frame = 79, .at = .{ 0, -18.95, 0 }, .pitch = 237, .yaw = 22 }, .{ .frame = 94, .at = .{ 0, -29.81, 0 }, .pitch = 243, .yaw = 24 }, .{ .frame = 109, .at = .{ 0, -43.13, 0 }, .pitch = 243, .yaw = 26 }, .{ .frame = 124, .at = .{ 0, -58.89, 0 }, .pitch = 243, .yaw = 27 }, .{ .frame = 140, .at = .{ 0, -78.40, 0 }, .pitch = 244, .yaw = 28 } };
    const spot: V = .{ 1352, 649, -55 };
    const turn = turned(96.2, 0, 0);
    s.sea = .{ .level = -650, .wind_speed = 2, .swell = 0 };
    if (!try land(s, .{ .position = -math.rotate(turn, spot), .scale = 1, .rotation = turn })) return;
    const summit = numbers()[1..4];
    inline for (.{ "pass_mid", "summit_mid" }, .{ -spot, V{ summit[0], summit[2], summit[1] } - spot }) |name, off| _ = try s.use(name, .ground, .{ .position = math.rotate(turn, off), .scale = 1, .rotation = turn });
    _ = try s.use("gorge", .ground, place.still);
    var line = s.shape();
    try line.tube(&.{ .{ -16, 2.8, -0.9 }, .{ -0.12, 0.92, -0.92 }, .{ 0.12, 0.92, -0.92 }, .{ 16, 3.1, -0.9 } }, &.{0.008});
    _ = try s.add(.{ 0.02, 0.02, 0.022 }, line);
    s.movers[0] = try person(s, "hung", &.{ 3, 10 }) orelse return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            const hang = stage.times(turned(3 * @sin(t / 8), -30 * smooth(42, 24, t), 0), turned(180, 0, 180));
            const eyes = V{ 0, e.at[1] - 0.06 + 0.58 * smooth(24, 42, t) + 3 * smooth(50, 66, t) + 60 * smooth(66, 80, t), -0.40 + 0.20 * smooth(24, 42, t) + 3 * smooth(50, 66, t) };
            try st.put(st.movers[0], .{ .position = eyes - math.rotate(hang, V{ 0, 1.632, -0.118 }), .scale = 1, .rotation = hang });
        }
    }.move;
}

const rad = std.math.rad_per_deg;
