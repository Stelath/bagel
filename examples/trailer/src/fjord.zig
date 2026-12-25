//! Shots on a road high over a valley, on a summit and between two walls over a fjord (assets/fjord.py, wear.py). Without the models there is only the sky.
const std = @import("std");
const bagel = @import("bagel");
const dirt = @import("dirt.zig");
const stage = @import("stage.zig");
const place = stage.place;
const math = bagel.math;
const Stage = stage.Stage;
const V = stage.V;
const smooth = stage.smooth;
const splat = stage.splat;
const turned = stage.turned;

const broken: bagel.Weather = .{ .cloud_cover = 0.20, .cloud_depth = 9, .cloud_height = 1700, .cloud_thickness = 450, .cloud_size = 1.5, .cirrus = 0.5 };
const bicycle: dirt.Machine = .{ .ends = .{ "_steer", "_wheel", "_wheel" }, .bars = .{ 0, 0.93, -0.375 }, .front = .{ 0, -0.585, -0.231 }, .rear = .{ 0, 0.345, 0.42 }, .radius = 0.345 };

/// What assets/fjord.py wrote: how many plants there are and where the summit is; the road's x and y for each metre of z from -370 to 370; and the plants, six numbers each.
const written align(4) = @embedFile("fjord").*;
const plants = [_][]const u8{ "grass_mid_a", "grass_small_a", "hay_b", "hay_d", "bush_a", "bush_c", "fern_b" };
const reach = 370;

fn numbers() []align(4) const f32 {
    return @alignCast(std.mem.bytesAsSlice(f32, written[0..]));
}

/// The middle of the road at `z`, and `right` metres beside it.
fn onRoad(right: f32, z: f32) V {
    const all = numbers()[4..];
    const f = std.math.clamp(z + reach, 0, 2 * reach - 0.01);
    const i: usize = @intFromFloat(f);
    const u = f - @floor(f);
    return .{ std.math.lerp(all[2 * i], all[2 * i + 2], u) + right, std.math.lerp(all[2 * i + 1], all[2 * i + 3], u), z };
}

/// The land from afar, put where `at` has it.
fn land(s: *Stage, at: bagel.Instance) !bool {
    return numbers().len > 0 and try s.use("pass_valley", .ground, at) and try s.use("pass_far", .ground, at);
}

fn light(s: *Stage, to_right: f32, up: f32) void {
    s.environment.atmosphere.mie_scattering = 12e-6;
    s.sun(to_right, up, broken);
    // The sun is in most of these, and what matters has its back to it.
    s.environment.exposure -= 1.35;
    s.environment.grade.saturation = 1.2;
    s.environment.grade.power = @splat(1.2);
}

/// The road with all that grows beside it.
fn road(s: *Stage) !bool {
    if (!try land(s, place.still)) return false;
    inline for (.{ "pass_near", "pass_road", "pass_mid" }) |name| _ = try s.use(name, .ground, place.still);
    const all = numbers();
    var rest = all[4 + 2 * (2 * reach + 1) ..][0 .. 6 * @as(usize, @intFromFloat(all[0]))];
    while (rest.len > 0) : (rest = rest[6..]) {
        _ = try s.use(plants[@intFromFloat(rest[0])], .ground, .{ .position = .{ rest[1], rest[2], rest[3] }, .scale = rest[4], .rotation = turned(rest[5], 0, 0) });
    }
    return true;
}

/// Someone whose skin is materials `skin` of the model.
fn person(s: *Stage, name: []const u8, skin: []const u32) !?usize {
    const mesh = try dirt.worn(s, name) orelse return null;
    for (skin) |i| try s.app.setFinish(mesh, i, .{ .skin = .{ 0.3, 0.12, 0.07 }, .skin_depth = 0.02, .specular = 0.5 });
    return try s.addAt(mesh, place.still);
}

/// On the road bike, `right` of the middle at `z`, facing down the valley.
fn riding(right: f32, z: f32) bagel.Instance {
    const a = onRoad(right, z - 0.5);
    const b = onRoad(right, z + 0.5);
    const way = a - b;
    return .{ .position = onRoad(right, z) + V{ 0, 0.035, 0 }, .scale = 1, .rotation = turned(std.math.atan2(way[0], -way[2]) / std.math.rad_per_deg, std.math.atan2(way[1], -way[2]) / std.math.rad_per_deg, 0) };
}

/// One who flies on his belly down -z, the middle between his eyes at `eyes`.
fn flying(eyes: V, turn: math.Quat) bagel.Instance {
    const lie = stage.times(turn, turned(0, -80, 0));
    return .{ .position = eyes - math.rotate(lie, V{ 0, 1.677, -0.014 }), .scale = 1, .rotation = lie };
}

/// A rider stands over his bike by the kerb, the sun behind him.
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

/// Low along the road, until the eye turns round to the one who flies there; the rider he passes goes by.
pub fn wingsuitRoad(s: *Stage) !void {
    light(s, 176, 38);
    s.turns = &.{};
    const over = [_]struct { f32, V, f32, f32, f32 }{ .{ 0, .{ -5, 26, 112 }, -14, 5, 0 }, .{ 24, .{ -2.5, 13, 76 }, -15, 4, 2 }, .{ 40, .{ 0.3, 5.2, 52 }, -17, 14, 5 }, .{ 50, .{ 0.4, 3.6, 37 }, -13, 92, 2 }, .{ 59, .{ 0.2, 3.0, 24 }, -9, 172, 0 }, .{ 75, .{ -0.2, 2.6, 1 }, -8, 180, 0 } };
    const keys = try s.a.alloc(stage.Key, over.len);
    for (keys, over) |*k, o| k.* = .{ .frame = o[0], .at = onRoad(o[1][0], o[1][2]) + V{ 0, o[1][1], 0 }, .pitch = o[2], .yaw = o[3], .roll = o[4] };
    s.keys = keys;
    if (!try road(s) or !try bicycle.add(s, "road_bike", "road_ride", 0)) return;
    s.movers[5] = try person(s, "suit_fly", &.{11}) orelse return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            try st.put(st.movers[5], flying(e.at + V{ -0.04, 0.03 + 0.02 * @sin(t / 5), 0.52 }, turned(0, 6, 3 * @sin(t / 11))));
            const z = 36 - 0.3 * (t - 50);
            try bicycle.put(st, 0, riding(2.2, z), -0.3 * t, 0);
        }
    }.move;
}

/// From before a rider's bars, back to him, then round to the one who flies past and on down the valley.
pub fn roadPass(s: *Stage) !void {
    light(s, 176, 34);
    s.turns = &.{};
    const pace = 0.22;
    const yaw = [_][3]f32{ .{ 0, 181, 3 }, .{ 13, 186, 3 }, .{ 17, 200, 3 }, .{ 21, 240, 4 }, .{ 25, 300, 4 }, .{ 29, 340, 4 }, .{ 38, 346, 4 }, .{ 50, 347, 4 } };
    const keys = try s.a.alloc(stage.Key, yaw.len);
    for (keys, yaw) |*k, y| k.* = .{ .frame = y[0], .at = onRoad(1.65, 14 - pace * y[0]) + V{ 0, 1.2, 0 }, .yaw = y[1], .pitch = y[2] };
    s.keys = keys;
    if (!try road(s) or !try bicycle.add(s, "road_bike", "road_ride", 0)) return;
    s.movers[5] = try person(s, "suit_fly", &.{11}) orelse return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            try bicycle.put(st, 0, riding(1.75, 15.75 - pace * t), pace * t, 0);
            const z = 6 - 2.3 * (t - 21);
            const eyes = onRoad(-3.0 + 2.2 * smooth(20, 34, t), z) + V{ 0, 4.3 - 1.0 * smooth(20, 40, t), 0 };
            try st.put(st.movers[5], flying(eyes, turned(8, 3, -14 * smooth(30, 16, t))));
        }
    }.move;
}

/// He stands in his suit just under a summit of dark rock, then leaps at the eye.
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
            // He sways, bends over the eye, and from frame 86 on he flies at it head first.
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

/// Between two walls over a fjord: the eye hangs on a pole over the head of one who hangs by his heels; then the line lets go.
pub fn gorgeDrop(s: *Stage) !void {
    light(s, -42, 47);
    s.environment.exposure -= 1.6;
    s.turns = &.{};
    s.keys = &.{ .{ .pitch = 6 }, .{ .frame = 24, .at = .{ 0, -0.4, 0 }, .pitch = 18 }, .{ .frame = 43, .at = .{ 0, -4, 0 }, .pitch = 98 }, .{ .frame = 62, .at = .{ 0, -14, 0 }, .pitch = 212, .yaw = 14 }, .{ .frame = 80, .at = .{ 0, -27, 0 }, .pitch = 238, .yaw = 22 }, .{ .frame = 108, .at = .{ 0, -55, 0 }, .pitch = 254, .yaw = 26 }, .{ .frame = 140, .at = .{ 0, -92, 0 }, .pitch = 264, .yaw = 28 } };
    // The same land, flooded, from another place in it: that place, and the way from there that is ahead.
    const spot: V = .{ 1352, 449, -55 };
    const turn = turned(96.2, 0, 0);
    if (!try land(s, .{ .position = -math.rotate(turn, spot), .scale = 1, .rotation = turn })) return;
    const summit = numbers()[1..4];
    inline for (.{ "pass_mid", "summit_mid" }, .{ -spot, V{ summit[0], summit[2], summit[1] } - spot }) |name, off| _ = try s.use(name, .ground, .{ .position = math.rotate(turn, off), .scale = 1, .rotation = turn });
    _ = try s.use("gorge", .ground, place.still);
    _ = try s.use("fjord_water", .ground, .{ .position = .{ 0, -450, 0 }, .scale = 1, .rotation = stage.no_turn });
    var line = s.shape();
    try line.tube(&.{ .{ -16, 2.8, -0.9 }, .{ -0.12, 0.92, -0.92 }, .{ 0.12, 0.92, -0.92 }, .{ 16, 3.1, -0.9 } }, &.{0.008});
    _ = try s.add(.{ 0.02, 0.02, 0.022 }, line);
    s.movers[0] = try person(s, "hung", &.{ 3, 10 }) orelse return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            // He falls with the eye, which soon looks past him.
            const hang = stage.times(turned(3 * @sin(t / 8), -30 * smooth(42, 24, t), 0), turned(180, 0, 180));
            const eyes = V{ 0, e.at[1] - 0.06 + 0.58 * smooth(24, 42, t) + 3 * smooth(50, 66, t), -0.40 + 0.20 * smooth(24, 42, t) + 3 * smooth(50, 66, t) };
            try st.put(st.movers[0], .{ .position = eyes - math.rotate(hang, V{ 0, 1.632, -0.118 }), .scale = 1, .rotation = hang });
        }
    }.move;
}

const rad = std.math.rad_per_deg;
