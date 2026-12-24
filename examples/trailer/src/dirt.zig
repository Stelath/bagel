//! Shots with those who ride on dirt, ochre earth and ramps (assets/earth.py, lot.py, dress.py and wear.py). Without the models there is only the sky.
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
pub fn on(at: bagel.Instance, p: V, turn: math.Quat) bagel.Instance {
    return .{ .position = @as(V, at.position) + math.rotate(at.rotation, p) * splat(at.scale), .scale = at.scale, .rotation = stage.times(at.rotation, turn) };
}

/// Something on two wheels that faces -z: its body, bars, wheels and the one who rides it, in five movers from `first` on.
pub const Machine = struct {
    /// How the files of its bars and wheels end.
    ends: [3][]const u8,
    /// The top of its steering, the wheels' middles (the front one's from there) and their radius.
    bars: V,
    front: V,
    rear: V,
    radius: f32,

    pub fn add(comptime m: Machine, s: *Stage, comptime name: []const u8, rider: ?[]const u8, first: usize) !bool {
        s.movers[first] = try s.addAt(try s.model(name) orelse return false, place.still);
        inline for (m.ends, first + 1..) |end, i| s.movers[i] = try s.addAt(try s.model(name ++ end) orelse return false, place.still);
        s.movers[first + 4] = if (rider) |r| try s.addAt(try worn(s, r) orelse return false, place.still) else s.movers[first];
        return true;
    }

    /// On the ground at `at`, its wheels turned by `rolled` metres and its bars by `steer` degrees.
    pub fn put(m: Machine, s: *Stage, first: usize, at: bagel.Instance, rolled: f32, steer: f32) !void {
        // The steering's axis leans back 27 degrees, and the front wheel goes with it.
        const bars = on(at, m.bars, stage.times(stage.times(turned(0, 27, 0), turned(steer, 0, 0)), turned(0, -27, 0)));
        const wheel = turned(0, -rolled / m.radius / std.math.rad_per_deg, 0);
        try s.put(s.movers[first + 4], at);
        try s.put(s.movers[first], at);
        try s.put(s.movers[first + 1], bars);
        try s.put(s.movers[first + 2], on(bars, m.front, wheel));
        try s.put(s.movers[first + 3], on(at, m.rear, wheel));
    }
};
/// The model of one who rides, with fuzz on his cloth; its materials are in the order assets/wear.py has them.
pub fn worn(s: *Stage, name: []const u8) !?bagel.MeshId {
    const m = try s.model(name) orelse return null;
    for (0..3) |i| try s.app.setFinish(m, @intCast(i), .{ .cloth = @splat(0.03), .cloth_roughness = 0.6, .specular = 0.5 });
    return m;
}

/// Where the machine is whose rider's eye is at `e` when the bike is turned by `turn`; his head is not there (assets/wear.py).
fn under(e: V, turn: math.Quat) bagel.Instance {
    return .{ .position = e - math.rotate(turn, V{ 0, 1.64, 0.11 }), .scale = 1, .rotation = turn };
}
const moto: Machine = .{ .ends = .{ "_steer", "_front", "_rear" }, .bars = .{ 0, 1.006, -0.353 }, .front = .{ 0, -0.661, -0.387 }, .rear = .{ 0, 0.335, 0.74 }, .radius = 0.335 };
const cycle: Machine = .{ .ends = .{ "_steer", "_wheel", "_wheel" }, .bars = .{ 0, 0.95, -0.372 }, .front = .{ 0, -0.578, -0.283 }, .rear = .{ 0, 0.372, 0.565 }, .radius = 0.372 };

/// What assets/earth.py wrote of its pieces, in this order: for each six numbers, 384 by 384 heights over 120 m and its plants.
const Piece = enum { jump, hump, edge, trail, ochre };
const relief align(4) = @embedFile("earth").*;
const plants = [_][]const u8{ "karoo_l", "karoo_m", "karoo_s", "oak", "tree", "bush_a", "bush_c", "grass_large_b", "grass_mid_a", "hay_d", "hay_e", "rock_a", "rock_b", "stone", "flower_c", "van", "truck", "car_white", "car_dark", "pebble_a", "pebble_b", "pebble_c", "lucida_a", "lucida_b", "lucida_c", "lucida_e", "mustard_a", "mustard_b" };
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
            try cycle.put(st, 0, rolling(aside, height, -pace * t), pace * t, 0);
        }
    };
    try ride(s, W.aside, height, 18, 0, W.pace, .{ 0, 1.60, -0.02 }, .{ .pitch = -19 });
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
            try moto.put(st, 0, at, 0.5 * t, 0);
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
            try cycle.put(st, 0, rolling(aside, level, z), pace * t, 0);
            var other = rolling(aside, level, z - 12.5);
            other.position[1] += 1.6 * smooth(30, 0, t);
            other.rotation = stage.times(other.rotation, turned(12, 6, 10));
            try cycle.put(st, 5, other, pace * t, 0);
        }
    };
    try ride(s, W.aside, W.level, 17, -1, W.pace, .{ 0, 1.57, 0.10 }, .{ .pitch = -10 });
    if (try cycle.add(s, "red_cycle", "red_first", 0) and try cycle.add(s, "coal_cycle", "blue_ride", 5)) s.move = W.move;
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
            try cycle.put(st, 0, at, pace * t, 0);
            try st.put(st.movers[5], at);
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
    if (!try cycle.add(s, "coal_cycle", "sand_ride", 0)) return;
    s.movers[5] = try s.addAt(try s.model("child_ride") orelse return, place.still);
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
    for ([_][]const u8{ "lot", "ramps", "crane", "stands", "clutter" }) |name| if (!try s.use(name, .ground, place.still)) return;
    for (0..2) |m| try s.app.setFinish((try s.model("lot")).?, @intCast(m), .{ .vary = 2.5, .specular = 0.5, .cloth_roughness = 4 });
    // Rubber takes no shine, and the low sun would lay one on it.
    for (0..2) |m| try s.app.setFinish((try s.model("ramps")).?, @intCast(m), .{ .specular = 0.35 });
    // Some of the riders' own vans and trucks near by, and those who watch, by the barriers and in knots about the lot.
    for ([_]struct { []const u8, f32, f32, f32 }{ .{ "van", 27, -11, 70 }, .{ "car_white", 26, -4, 95 }, .{ "truck_dark", 33, 9, 12 }, .{ "van", 28, 3, 110 }, .{ "car_red", -29, 14, 30 }, .{ "van", -30, 5, 80 }, .{ "car_dark", 31, -17, 60 } }) |v|
        _ = try s.use(v[0], .ground, .{ .position = .{ v[1], 0, v[2] }, .scale = 1, .rotation = turned(v[3], 0, 0) });
    for (0..46) |k| {
        const i: i32 = @intCast(k);
        const knot: V = ([_]V{ .{ 25.8, 0, -13 }, .{ 25.6, 0, -6 }, .{ -25.6, 0, 6 }, .{ 17, 0, -4.2 }, .{ 25.9, 0, 0 } })[k % 5];
        const by_wall = k % 5 != 3;
        const at = knot + V{ (if (by_wall) @as(f32, 0.7) else 1.6) * stage.hash(i, 31), 0, (if (by_wall) @as(f32, 4) else 1.4) * stage.hash(i, 32) };
        const to: V = V{ 0, 0, 2 } - at;
        _ = try s.use(([_][]const u8{ "watcher_a", "watcher_b", "watcher_c", "watcher_a", "watcher_b", "watcher_d" })[k % 6], .ground, .{ .position = at, .scale = 1 + 0.06 * stage.hash(i, 33), .rotation = turned(std.math.atan2(to[0], -to[2]) / std.math.rad_per_deg + 28 * stage.hash(i, 34), 0, 0) });
    }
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

/// One who sits on his bike at the foot of the ramp, seen from half a metre before his right hand. All about the bike, which stands at the
/// origin and faces -z (assets/close.py, man.py and `takeoff` of lot.py).
pub fn rampRider(s: *Stage) !void {
    s.sun(8, 54, .clear);
    s.app.renderer.shadows.reach.near = 1.6; // a cap's shade on a face
    s.environment.exposure -= 1.4;
    s.environment.grade.white = .{ 1.08, 1, 0.98 };
    s.environment.grade.saturation = 1.26;
    s.environment.grade.power = .{ 1.20, 1.18, 1.22 };
    s.turns = &.{};
    // Where the reel's own stood, found from the bike's parts; it leans in a little.
    const eye: V = .{ 0.741, 1.096, -0.682 };
    const ahead: V = .{ -0.717, 0.124, 0.686 };
    s.keys = try s.a.dupe(stage.Key, &.{ .{ .at = eye - ahead * splat(0.024), .yaw = 226.0, .pitch = 7.5, .roll = -8.4 }, .{ .frame = 11, .at = eye - ahead * splat(0.012), .yaw = 226.3, .pitch = 7.2, .roll = -8.1 }, .{ .frame = 19, .at = eye, .yaw = 226.2, .pitch = 7.1, .roll = -8.2 }, .{ .frame = 29, .at = eye + ahead * splat(0.014), .yaw = 226.0, .pitch = 6.8, .roll = -8.0 }, .{ .frame = 39, .at = eye + ahead * splat(0.026), .yaw = 226.1, .pitch = 6.6, .roll = -8.1 } });
    if (!try s.use("takeoff", .ground, place.still)) return;
    for ([_][]const u8{ "close_bike", "close_steer", "man_clothes", "man_skins", "man_hair" }, 0..) |name, i| s.movers[i] = try s.addAt(try s.model(name) orelse return, place.still);
    try s.app.setFinish((try s.model("man_clothes")).?, 0, .{ .cloth = @splat(0.02), .cloth_roughness = 0.6, .specular = 0.5 });
    try s.app.setFinish((try s.model("man_skins")).?, 0, .{ .skin = .{ 0.45, 0.17, 0.10 }, .skin_depth = 0.012 });
    try s.app.setFinish((try s.model("man_hair")).?, 0, .{ .specular = 0.6 });
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const bike: bagel.Instance = .{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = turned(0, 0, 0.10 * @sin(t / 9)) };
            try st.put(st.movers[0], bike);
            // The steering's axis leans back 27 degrees.
            try st.put(st.movers[1], on(bike, moto.bars, stage.times(stage.times(turned(0, 27, 0), turned(37.3, 0, 0)), turned(0, -27, 0))));
            // He breathes, about where his hands hold on.
            const hands: V = .{ 0.05, 1.05, -0.40 };
            const breath = turned(0, 0.12 * @sin(t / 13), 0);
            for (st.movers[2..5]) |m| try st.put(m, on(bike, hands - math.rotate(breath, hands), breath));
        }
    }.move;
}

/// The head of the one who looks, for his shadow: up the sun's rays from him and out of his sight.
fn shadowed(s: *Stage, part: usize, bike: bagel.Instance, comptime right: f32, comptime up: f32) !void {
    const r = std.math.rad_per_deg;
    const sun: V = .{ @sin(right * r) * @cos(up * r), @sin(up * r), -@cos(right * r) * @cos(up * r) };
    try s.put(part, .{ .position = @as(V, bike.position) + sun * splat(2.5), .scale = 1, .rotation = bike.rotation });
}

pub fn rampFoot(s: *Stage) !void {
    try ramps(s, 165, 24);
    s.keys = &.{ .{ .at = .{ 0.5, 1.70, 1.0 }, .pitch = -9, .yaw = -4 }, .{ .frame = 33, .at = .{ 0.5, 1.72, 0.8 }, .pitch = -9, .yaw = -4 } };
    if (!try moto.add(s, "night_moto", "night_first", 0)) return;
    s.movers[5] = try s.addAt(try s.model("night_head") orelse return, place.still);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const bike = under(st.eye(t).at, turned(-6, 0, 3));
            try moto.put(st, 0, bike, 0.2 * t / 33, 0);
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
    s.movers[5] = try s.addAt(try s.model("night_head") orelse return, place.still);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const e = st.eye(t);
            // Under the eye, turned as it is.
            const bike = under(e.at, stage.times(e.turn, turned(0, 6 + 20 * smooth(28, 40, t), 0)));
            try moto.put(st, 0, bike, 1.1 * t, 0);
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
            try moto.put(st, 0, .{ .position = .{ -1.5 - 2.5 * u, 14 + 7 * u - 4.2 * u * u, -11.5 - 0.5 * u }, .scale = 1, .rotation = stage.times(turned(-30 * u, 72 + 60 * u, 0), turned(0, 0, 25 * u)) }, 0.6 * t, 0);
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
            const look = turned(206, -9, -40);
            const turn = stage.times(e.turn, math.Quat{ -look[0], -look[1], -look[2], look[3] });
            try moto.put(st, 0, .{ .position = e.at - math.rotate(turn, V{ 0.20, 1.34, -0.66 }), .scale = 1, .rotation = turn }, 0.4 * t, 0);
        }
    }.move;
}
