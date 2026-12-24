//! Shots with those who ride on dirt, ochre earth and ramps (assets/earth.py, lot.py and dress.py). Without the models there is only the sky.
const std = @import("std");
const bagel = @import("bagel");
const stage = @import("stage.zig");
const place = stage.place;
const math = bagel.math;
const Stage = stage.Stage;
const V = stage.V;
const smooth = stage.smooth;
const turned = stage.turned;
const splat = stage.splat;

/// `at`'s own place `p`, turned by `turn` there.
fn on(at: bagel.Instance, p: V, turn: math.Quat) bagel.Instance {
    return .{ .position = @as(V, at.position) + math.rotate(at.rotation, p) * splat(at.scale), .scale = at.scale, .rotation = stage.times(at.rotation, turn) };
}

/// Something on two wheels that faces -z: its body, bars, wheels and the one who rides it, in five movers from `first` on.
const Machine = struct {
    /// How the files of its bars and wheels end.
    ends: [3][]const u8,
    /// The top of its steering, the wheels' middles (the front one's from there) and their radius.
    bars: V,
    front: V,
    rear: V,
    radius: f32,
    /// Where the riders' models stand, up on their feet and sat.
    up: V,
    sat: V,

    fn add(comptime m: Machine, s: *Stage, comptime name: []const u8, rider: ?[]const u8, first: usize) !bool {
        s.movers[first] = try s.addAt(try s.model(name) orelse return false, place.still);
        inline for (m.ends, first + 1..) |end, i| s.movers[i] = try s.addAt(try s.model(name ++ end) orelse return false, place.still);
        s.movers[first + 4] = if (rider) |r| try s.addAt(try s.model(r) orelse return false, place.still) else s.movers[first];
        return true;
    }

    /// On the ground at `at`, its wheels turned by `rolled` metres and its bars by `steer` degrees; the rider up on his feet or sat.
    fn put(m: Machine, s: *Stage, first: usize, at: bagel.Instance, rolled: f32, steer: f32, up: bool) !void {
        // The steering's axis leans back 27 degrees, and the front wheel goes with it.
        const bars = on(at, m.bars, stage.times(stage.times(turned(0, 27, 0), turned(steer, 0, 0)), turned(0, -27, 0)));
        const wheel = turned(0, -rolled / m.radius / std.math.rad_per_deg, 0);
        try s.put(s.movers[first + 4], on(at, if (up) m.up else m.sat, stage.no_turn));
        try s.put(s.movers[first], at);
        try s.put(s.movers[first + 1], bars);
        try s.put(s.movers[first + 2], on(bars, m.front, wheel));
        try s.put(s.movers[first + 3], on(at, m.rear, wheel));
    }
};
/// Where the machine is whose rider's eye is at `e` when the bike is turned by `turn`; his body, as he sits, is not there (assets/dress.py).
fn under(e: V, turn: math.Quat) bagel.Instance {
    return .{ .position = e - math.rotate(turn, V{ 0, 1.66, -0.05 }), .scale = 1, .rotation = turn };
}
const moto: Machine = .{ .ends = .{ "_steer", "_front", "_rear" }, .bars = .{ 0, 1.006, -0.353 }, .front = .{ 0, -0.661, -0.387 }, .rear = .{ 0, 0.335, 0.74 }, .radius = 0.335, .up = .{ 0, 0.20, 0.32 }, .sat = .{ 0, 0.115, 0.155 } };
const cycle: Machine = .{ .ends = .{ "_steer", "_wheel", "_wheel" }, .bars = .{ 0, 0.95, -0.372 }, .front = .{ 0, -0.578, -0.283 }, .rear = .{ 0, 0.372, 0.565 }, .radius = 0.372, .up = .{ 0, 0.061, 0.211 }, .sat = .{ 0, -0.043, 0.056 } };

/// What assets/earth.py wrote of its pieces, in this order: for each six numbers, 384 by 384 heights over 120 m and its plants.
const Piece = enum { jump, hump, edge, trail, ochre };
const relief align(4) = @embedFile("earth").*;
const plants = [_][]const u8{ "karoo_l", "karoo_m", "karoo_s", "oak", "tree", "bush_a", "bush_c", "grass_large_b", "grass_mid_a", "hay_d", "hay_e", "rock_a", "rock_b", "stone", "flower_c", "van", "truck", "car_white", "car_dark", "pebble_a", "pebble_b", "pebble_c" };
const samples = 384;
/// The heights of the piece the shot stands on.
var ground: []const f32 = &.{};

fn height(x: f32, z: f32) f32 {
    const u = std.math.clamp((x / 120 + 0.5) * (samples - 1), 0, samples - 1.01);
    const v = std.math.clamp((z / 120 + 0.5) * (samples - 1), 0, samples - 1.01);
    const c: usize = @intFromFloat(u);
    const r: usize = @intFromFloat(v);
    const h = ground[r * samples + c ..];
    const fu = u - @floor(u);
    return std.math.lerp(std.math.lerp(h[0], h[1], fu), std.math.lerp(h[samples], h[samples + 1], fu), v - @floor(v));
}

/// The piece with its plants about the origin, and the hills it lies in. False without them.
fn earth(s: *Stage, piece: Piece) !bool {
    const all = std.mem.bytesAsSlice(f32, relief[0..]);
    if (all.len == 0) return false;
    var i: usize = 0;
    for (0..@backingInt(piece)) |_| i += 6 + samples * samples + 6 * @as(usize, @intFromFloat(all[i + 1]));
    const at = all[i..][0..6];
    ground = all[i + 6 ..][0 .. samples * samples];
    const soil: bagel.Finish = .{ .vary = 2.5, .specular = 0.5, .cloth_roughness = 4 };
    if (!try s.use(@tagName(piece), .ground, place.still)) return false;
    try s.app.setFinish((try s.model(@tagName(piece))).?, 0, soil);
    if (piece != .ochre) try s.app.setFinish((try s.model(@tagName(piece))).?, 1, .{ .vary = 1.7, .specular = 0.12 });
    if (piece == .edge) try s.app.setFinish((try s.model("edge")).?, 2, .{ .specular = 0.4 });
    const turn = turned(-at[5], 0, 0);
    _ = try s.use("hills", .ground, .{ .position = -math.rotate(turn, V{ at[2], at[3], at[4] }), .scale = 1, .rotation = turn });
    var rest = all[i + 6 + samples * samples ..][0 .. 6 * @as(usize, @intFromFloat(at[1]))];
    while (rest.len > 0) : (rest = rest[6..]) {
        _ = try s.use(plants[@intFromFloat(rest[0])], .ground, .{ .position = .{ rest[1], rest[2], rest[3] }, .scale = rest[4], .rotation = turned(rest[5], 0, 0) });
    }
    return true;
}

const Line = fn (f32) f32;
const Height = fn (f32, f32) f32;

/// On two wheels along the line x = `aside(z)` over `level`, towards -z.
fn rolling(comptime aside: Line, comptime level: Height, z: f32) bagel.Instance {
    const half = 0.61;
    const a: V = .{ aside(z - half), level(aside(z - half), z - half), z - half };
    const b: V = .{ aside(z + half), level(aside(z + half), z + half), z + half };
    const way = a - b;
    return .{ .position = (a + b) * splat(0.5), .scale = 1, .rotation = turned(std.math.atan2(way[0], -way[2]) / std.math.rad_per_deg, std.math.atan2(way[1], 2 * half) / std.math.rad_per_deg, 0) };
}

/// Keys for one who rides that line from `from` at `pace` metres a frame, his eye at the bike's own `eye`.
fn ride(s: *Stage, comptime aside: Line, comptime level: Height, count: usize, from: f32, pace: f32, eye: V, look: stage.Key) !void {
    const keys = try s.a.alloc(stage.Key, count);
    for (keys, 0..) |*k, i| {
        k.* = look;
        k.frame = 5 * @as(f32, @floatFromInt(i));
        k.at = on(rolling(aside, level, from - pace * k.frame), eye, stage.no_turn).position;
    }
    s.keys = keys;
}

/// Feet at a broken lip of red earth, a field shaped for riding far below.
pub fn dirtEdge(s: *Stage) !void {
    s.environment.atmosphere.mie_scattering = 25e-6;
    s.sun(-112, 34, .clear);
    s.environment.exposure -= 0.2;
    s.environment.grade.saturation = 1.35;
    s.environment.grade.power = @splat(1.2);
    s.keys = &.{ .{ .at = .{ 0, 0, 0.1 }, .pitch = -47 }, .{ .frame = 71, .at = .{ 0, 0, -0.15 }, .pitch = -49 } };
    if (!try earth(s, .edge)) return;
    s.lean = turned(0, 8, 0);
    inline for (.{ "bone_legs", "bone_left", "bone_right" }, .{ 0, -24, 24 }) |part, out| _ = try s.use(part, .body, .{ .position = .{ 0, 0.20, -0.10 }, .scale = 1, .rotation = turned(out, if (out == 0) 0 else -34, 0) });
}

/// Up an ochre ridge below a cliff on a downhill bike.
pub fn ochreRidge(s: *Stage) !void {
    s.sun(12, 60, .{ .cloud_cover = 0.6, .cloud_depth = 10, .cloud_height = 1300, .cloud_thickness = 500 });
    s.environment.exposure -= 1.0;
    s.environment.grade.saturation = 1.25;
    s.environment.grade.power = @splat(1.2);
    if (!try earth(s, .ochre)) return;
    const W = struct {
        const pace = 0.26;
        fn aside(z: f32) f32 {
            return 1.5 * @sin(z / 9);
        }
        fn move(st: *Stage, t: f32) !void {
            try cycle.put(st, 0, rolling(aside, height, -pace * t), pace * t, 5 * @sin(t / 7), true);
        }
    };
    try ride(s, W.aside, height, 18, 0, W.pace, .{ 0, 1.46, 0.08 }, .{ .pitch = -6 });
    if (try cycle.add(s, "ochre_cycle", "ochre_first", 0)) s.move = W.move;
}

/// Behind one who jumps off a hill, turns over backwards and rides on down the far side.
pub fn hillJump(s: *Stage) !void {
    // A pale evening sky, and hills that fade into it.
    s.environment.atmosphere.mie_scattering = 60e-6;
    s.sun(-105, 26, .{ .cirrus = 0.4, .cirrus_cover = 1 });
    s.environment.exposure -= 0.35;
    s.environment.grade.saturation = 1.3;
    s.environment.grade.power = .{ 1.16, 1.12, 1.06 };
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ -0.8, 3.0, -1 }, .pitch = -2 }, .{ .frame = 26, .at = .{ -1.2, 6.6, -14 }, .pitch = 0, .roll = 3 }, .{ .frame = 38, .at = .{ -1.4, 8.4, -18 }, .pitch = -1, .yaw = 4, .roll = 5 }, .{ .frame = 63, .at = .{ -1.0, 9.6, -25 }, .pitch = -16, .yaw = 2, .roll = 6 }, .{ .frame = 83, .at = .{ 0.4, 6.0, -36.5 }, .pitch = -22, .roll = 5 }, .{ .frame = 100, .at = .{ 0.4, 5.0, -44 }, .pitch = -24, .roll = 4 } };
    if (!try earth(s, .jump) or !try moto.add(s, "blue_moto", "blue_leap", 0)) return;
    s.move = struct {
        fn aside(z: f32) f32 {
            return 1.7 - 1.2 * smooth(-20, -46, z);
        }
        fn move(st: *Stage, t: f32) !void {
            const lift = 26.0;
            const land = 88.0;
            const edge = -23.2;
            const far = -46;
            const z = if (t < lift) edge + 0.5 * (lift - t) else if (t < land) edge + (far - edge) * std.math.pow(f32, (t - lift) / (land - lift), 1.6) else far - 0.42 * (t - land);
            var at = rolling(aside, height, z);
            if (t >= lift and t < land) {
                const u = (t - lift) / (land - lift);
                const low = height(aside(edge), edge);
                const end = height(aside(far), far);
                at.position = .{ aside(z), low + (end - low) * u + 32 * u * (1 - u), z };
                // Nose up at first, on his back in the middle, and the bike thrown sideways on the way.
                at.rotation = turned(62 * smooth(0, 0.16, u) * smooth(0.95, 0.45, u), 36 + 110 * smooth(-0.1, 0.42, u) + (360 - 146 - 4) * smooth(0.3, 0.98, u), 10 * @sin(std.math.pi * u));
            }
            try moto.put(st, 0, at, 0.5 * t, 0, true);
        }
    }.move;
}

/// Up a dirt jump on a red bike, over it, and along the ridge behind another.
pub fn bikeRidge(s: *Stage) !void {
    s.sun(30, 32, .{ .cirrus = 1, .cirrus_cover = 0.6 });
    s.environment.exposure -= 0.5;
    s.environment.grade.saturation = 1.5;
    s.environment.grade.power = @splat(1.2);
    if (!try earth(s, .hump)) return;
    const W = struct {
        const pace = 0.24;
        fn aside(z: f32) f32 {
            return 0.4 * @sin(z / 9);
        }
        /// Off the lip he flies.
        fn level(x: f32, z: f32) f32 {
            const past = -12.3 - z;
            const lip = height(aside(-12.3), -12.3);
            return if (past > 0) @max(height(x, z), lip + 0.42 * past - 0.052 * past * past) else height(x, z);
        }
        fn move(st: *Stage, t: f32) !void {
            const z = -1 - pace * t;
            try cycle.put(st, 0, rolling(aside, level, z), pace * t, 4 * @sin(t / 6), true);
            var other = rolling(aside, level, z - 12.5);
            other.position[1] += 1.6 * smooth(30, 0, t);
            other.rotation = stage.times(other.rotation, turned(12, 6, 10));
            try cycle.put(st, 5, other, pace * t, 10, true);
        }
    };
    try ride(s, W.aside, W.level, 17, -1, W.pace, .{ 0, 1.46, -0.10 }, .{ .pitch = 4 });
    if (try cycle.add(s, "red_cycle", "red_first", 0) and try cycle.add(s, "coal_cycle", "blue_leap", 5)) s.move = W.move;
}

/// Down a stony path on a bike with a child before him, seen from a pole ahead of his bars.
pub fn dryTrail(s: *Stage) !void {
    s.sun(4, 48, .clear);
    // The sun is in the picture, and what matters has its back to it.
    s.environment.exposure -= 1.9;
    s.environment.grade.saturation = 1.5;
    s.environment.grade.power = @splat(1.3);
    s.turns = &.{};
    if (!try earth(s, .trail)) return;
    const W = struct {
        const pace = 0.19;
        const ahead = 1.75;
        fn aside(z: f32) f32 {
            return 0.7 * @sin(z / 7.5);
        }
        fn move(st: *Stage, t: f32) !void {
            const z = -4 + pace * t;
            var at = rolling(aside, height, z);
            // The way he goes is the other one.
            at.rotation = stage.times(at.rotation, turned(180, 0, 4 * @sin(t / 9)));
            try cycle.put(st, 0, at, pace * t, 5 * @sin(t / 9), true);
            try st.put(st.movers[5], .{ .position = on(at, .{ 0, 0.29, -0.19 }, stage.no_turn).position, .scale = 0.60, .rotation = at.rotation });
        }
    };
    const keys = try s.a.alloc(stage.Key, 13);
    for (keys, 0..) |*k, i| {
        k.* = .{ .frame = 5 * @as(f32, @floatFromInt(i)), .pitch = 6 };
        const z = -4 + W.pace * k.frame + W.ahead;
        k.at = .{ W.aside(z) + 0.05, height(W.aside(z), z) + 0.92, z };
        k.yaw = std.math.atan2(W.aside(z - W.ahead) - W.aside(z), W.ahead) / std.math.rad_per_deg;
    }
    s.keys = keys;
    if (!try cycle.add(s, "coal_cycle", "sand_leap", 0)) return;
    s.movers[5] = try s.addAt(try s.model("child_seat") orelse return, place.still);
    s.move = W.move;
}

/// The lot with a take-off ramp and a landing beside it, and a pole that a crane holds between them; the ramp's foot at the
/// origin, up it -z (assets/lot.py). The sun `right` of -z and `up` high.
fn ramps(s: *Stage, right: f32, up: f32) !void {
    s.sun(right, up, .clear);
    s.environment.exposure -= 0.5;
    s.environment.grade.white = .{ 1.05, 1, 0.97 };
    s.environment.grade.saturation = 1.5;
    s.environment.grade.power = @splat(1.12);
    for ([_][]const u8{ "lot", "ramps", "crane", "stands" }) |name| if (!try s.use(name, .ground, place.still)) return;
    for (0..2) |m| try s.app.setFinish((try s.model("lot")).?, @intCast(m), .{ .vary = 2.5, .specular = 0.5, .cloth_roughness = 4 });
    // Trees and scrub past the cars.
    for (0..150) |k| {
        const i: i32 = @intCast(k);
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 150 + 0.04 * stage.hash(i, 1);
        const r = 135 + 28 * stage.hash(i, 2);
        _ = try s.use(if (k % 3 == 0) "tree" else "karoo_l", .ground, .{ .position = .{ r * @cos(a), -0.4, r * @sin(a) }, .scale = if (k % 3 == 0) 0.9 + 0.3 * stage.hash(i, 3) else 1.3 + 0.4 * stage.hash(i, 3), .rotation = turned(180 * stage.hash(i, 4), 0, 0) });
    }
    // Parked in rows along three sides.
    const kinds = [_][]const u8{ "car_white", "car_dark", "van", "car_red", "car_white", "truck", "car_dark", "van", "truck_dark" };
    for (0..390) |k| {
        const i: i32 = @intCast(k);
        const row: f32 = @floatFromInt(k % 5);
        const along: f32 = @floatFromInt(k / 5);
        const kind = kinds[@intFromFloat(@abs(stage.hash(i, 3)) * 8.99)];
        if (stage.hash(i, 9) > 0.75 or kind[0] == 't' and row < 3) continue;
        const back = k % 2 == 0;
        const at: V = if (k < 130) .{ -70 + 5.2 * along + stage.hash(i, 5), -0.25, -68 - 7.5 * row } else if (k >= 260) .{ -75 + 5.2 * (along - 52) + stage.hash(i, 5), -0.25, 62 + 7.5 * row } else .{ 64 + 7.5 * row, -0.25, -70 + 5.6 * (along - 26) + stage.hash(i, 5) };
        _ = try s.use(kind, .ground, .{ .position = at, .scale = 1, .rotation = turned((if (k < 130 or k >= 260) @as(f32, 0) else 90) + (if (back) @as(f32, 180) else 0) + 4 * stage.hash(i, 6), 0, 0) });
    }
}

/// Along the ramp's curve: `along` metres up it from its foot, `x` from its middle; level before it and straight on after.
fn onRamp(x: f32, along: f32) bagel.Instance {
    const a = std.math.clamp(along / 11, 0, 1.2);
    const past = along - a * 11;
    return .{ .position = .{ x, 11 * (1 - @cos(a)) + past * @sin(a), -11 * @sin(a) - past * @cos(a) }, .scale = 1, .rotation = turned(0, a / std.math.rad_per_deg, 0) };
}

pub fn rampRider(s: *Stage) !void {
    try ramps(s, 152, 50);
    const ground_there = onRamp(-0.55, 2.7);
    const bike: bagel.Instance = .{ .position = ground_there.position, .scale = 1, .rotation = stage.times(ground_there.rotation, turned(122, 0, 6)) };
    // From before his right hand.
    const eye = on(bike, .{ 0.70, 1.72, -0.62 }, stage.no_turn).position;
    s.keys = try s.a.dupe(stage.Key, &.{ .{ .at = eye, .yaw = 2, .pitch = -10, .roll = 8 }, .{ .frame = 38, .at = eye + V{ 0.02, 0, 0.02 }, .yaw = 3, .pitch = -10, .roll = 8 } });
    if (try moto.add(s, "night_moto", "night_seat", 0)) try moto.put(s, 0, bike, 0, 0, false);
}

/// The rest of the one who looks, for his shadow: up the sun's rays from him and behind the eye.
fn shadowed(s: *Stage, part: usize, bike: bagel.Instance, comptime right: f32, comptime up: f32) !void {
    const r = std.math.rad_per_deg;
    const sun: V = .{ @sin(right * r) * @cos(up * r), @sin(up * r), -@cos(right * r) * @cos(up * r) };
    var at = on(bike, moto.sat, stage.no_turn);
    at.position = @as(V, at.position) + sun * splat(2.5);
    try s.put(part, at);
}

pub fn rampFoot(s: *Stage) !void {
    try ramps(s, 165, 24);
    s.keys = &.{ .{ .at = .{ 0.5, 1.70, 1.0 }, .pitch = -9, .yaw = -4 }, .{ .frame = 33, .at = .{ 0.5, 1.72, 0.8 }, .pitch = -9, .yaw = -4 } };
    if (!try moto.add(s, "night_moto", "night_first", 0)) return;
    s.movers[5] = try s.addAt(try s.model("night_torso") orelse return, place.still);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const bike = under(st.eye(t).at, turned(-6, 0, 3));
            try moto.put(st, 0, bike, 0.2 * t / 33, 0, false);
            try shadowed(st, st.movers[5], bike, 165, 24);
        }
    }.move;
}

pub fn rampWide(s: *Stage) !void {
    try ramps(s, 70, 46);
    s.keys = &.{ .{ .at = .{ -23, 2.6, 10 }, .yaw = 34, .pitch = 3 }, .{ .frame = 52, .at = .{ -21.5, 2.6, 9 }, .yaw = 35, .pitch = 3 } };
}

pub fn rampLeap(s: *Stage) !void {
    try ramps(s, 172, 13);
    s.keys = &.{ .{ .at = .{ 0.6, 1.6, 13 }, .pitch = 2 }, .{ .frame = 20, .at = .{ 0.6, 1.8, 2 }, .pitch = 8 }, .{ .frame = 30, .at = .{ 0.4, 5.0, -5.6 }, .pitch = 36, .roll = -8 }, .{ .frame = 38, .at = .{ 0.2, 10.5, -10.0 }, .pitch = 22, .yaw = -52, .roll = -52 }, .{ .frame = 48, .at = .{ -0.4, 15, -11.8 }, .pitch = -14, .yaw = -92, .roll = -82 }, .{ .frame = 64, .at = .{ -1.2, 18, -12.2 }, .pitch = -26, .yaw = -102, .roll = -100 }, .{ .frame = 80, .at = .{ -1.8, 19, -12.4 }, .pitch = -34, .yaw = -112, .roll = -122 } };
    // Its own turn in the air is in the keys.
    s.turns = &.{};
    if (!try moto.add(s, "night_moto", "night_first", 0)) return;
    s.movers[5] = try s.addAt(try s.model("night_torso") orelse return, place.still);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            // Under the eye, turned as it is.
            const bike = under(e.at, stage.times(e.turn, turned(0, 6 + 20 * smooth(28, 40, t), 0)));
            try moto.put(st, 0, bike, 1.1 * t, 0, false);
            try shadowed(st, st.movers[5], bike, 172, 13);
        }
    }.move;
}

pub fn rampSide(s: *Stage) !void {
    try ramps(s, 150, 16);
    s.keys = &.{ .{ .at = .{ -5.2, 1.2, 3 }, .yaw = 8, .pitch = 31 }, .{ .frame = 38, .at = .{ -5.3, 1.2, 2.9 }, .yaw = 8, .pitch = 31 } };
    if (!try moto.add(s, "night_moto", "night_leap", 0)) return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const u = t / 40;
            try moto.put(st, 0, .{ .position = .{ -1.5 - 2.5 * u, 14 + 7 * u - 4.2 * u * u, -11.5 - 0.5 * u }, .scale = 1, .rotation = stage.times(turned(-30 * u, 72 + 60 * u, 0), turned(0, 0, 25 * u)) }, 0.6 * t, 0, true);
        }
    }.move;
}

pub fn rampFlip(s: *Stage) !void {
    try ramps(s, 180, 13);
    // High over the lot, from his bars back at him, the ground he hangs above behind him.
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ -2, 30, -21 }, .pitch = -66, .yaw = 200, .roll = 14 }, .{ .frame = 57, .at = .{ -3, 28, -23 }, .pitch = -62, .yaw = 204, .roll = 8 } };
    if (!try moto.add(s, "night_moto", "night_leap", 0)) return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            const look = turned(182, -18, -34);
            const turn = stage.times(e.turn, math.Quat{ -look[0], -look[1], -look[2], look[3] });
            try moto.put(st, 0, .{ .position = e.at - math.rotate(turn, V{ 0.24, 1.40, -0.74 }), .scale = 1, .rotation = turn }, 0.4 * t, 0, true);
        }
    }.move;
}
