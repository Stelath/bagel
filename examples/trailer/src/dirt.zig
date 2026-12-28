//! Shots with those who ride on dirt, ochre earth and ramps (assets/earth.py, lot.py, dress.py and wear.py). Without the models there is only the sky.
const std = @import("std");
const bagel = @import("bagel");
const camera = @import("camera.zig");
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
    _ = try s.use(if (piece == .hump) "hills_dry" else "hills", .ground, .{ .position = -math.rotate(turn, V{ at[2], at[3], at[4] }), .scale = 1, .rotation = turn });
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
    s.sun(39, 37, .{ .cirrus = 1, .cirrus_cover = 0.78 });
    s.environment.exposure -= 1.3;
    s.environment.grade.white = .{ 1.12, 1, 0.96 };
    s.environment.grade.saturation = 1.45;
    s.environment.grade.power = .{ 1.25, 1.12, 1.08 };
    s.app.renderer.shadows.reach.near = 5;
    if (!try earth(s, .hump)) return;
    const W = struct {
        const lip = -11.0;
        /// Where his eye is; the way up to the lip and the flight are assets/earth.py's `hump_path`.
        fn eye(t: f32) V {
            const z = -1 - 0.5 * t;
            const past = @max(t - 18, 0);
            const rise = [_][2]f32{ .{ 0, 0 }, .{ 1.5, 0 }, .{ 4, 0.8 }, .{ 6.5, 2 }, .{ 9, 3.5 }, .{ 11, 5 } };
            var y: f32 = 5;
            for (rise[1..], rise[0 .. rise.len - 1]) |to, was| if (-z <= to[0] and -z >= was[0]) {
                y = std.math.lerp(was[1], to[1], (-z - was[0]) / (to[0] - was[0]));
            };
            return .{ -0.3 + 0.03 * @max(lip - z, 0), if (past > 0) 5.95 + 0.345 * past - 0.0045 * past * past else y + 1.6, z };
        }
        const Pose = struct { frame: f32, off: V, turn: math.Quat = stage.no_turn, steer: f32 = 0 };
        /// His bike from his eye, as the reel's frames have it.
        const own = [_]Pose{
            .{ .frame = 1, .off = .{ -0.027, -1.804, -0.990 }, .turn = .{ 0.3812, -0.0038, -0.0139, 0.9244 }, .steer = -1.9 },
            .{ .frame = 5, .off = .{ 0.046, -1.624, -1.168 }, .turn = .{ 0.4052, 0.0080, -0.0030, 0.9142 }, .steer = -1.5 },
            .{ .frame = 11, .off = .{ 0.004, -1.261, -1.249 }, .turn = .{ 0.4841, 0.0120, -0.0028, 0.8749 }, .steer = -4.9 },
            .{ .frame = 18, .off = .{ -0.063, -0.947, -1.323 }, .turn = .{ 0.5913, -0.0044, -0.0249, 0.8060 }, .steer = -9.9 },
            .{ .frame = 28, .off = .{ -0.059, -1.040, -1.451 }, .turn = .{ 0.6077, -0.0283, -0.0296, 0.7931 }, .steer = -21.3 },
            .{ .frame = 38, .off = .{ 0.080, -1.017, -1.410 }, .turn = .{ 0.6925, -0.0249, -0.0260, 0.7206 }, .steer = -26.7 },
            .{ .frame = 52, .off = .{ 0.027, -1.140, -1.292 }, .turn = .{ 0.6779, -0.0149, -0.0476, 0.7335 }, .steer = -20.8 },
            .{ .frame = 64, .off = .{ 0.057, -1.370, -1.261 }, .turn = .{ 0.6472, -0.0350, -0.0257, 0.7611 }, .steer = -16.2 },
            .{ .frame = 71, .off = .{ 0.049, -1.474, -0.640 }, .turn = .{ 0.3904, -0.0814, 0.0017, 0.9170 }, .steer = -6.6 },
        };
        /// Those ahead of him, in the ridge's own frame.
        const first = [_]Pose{ .{ .frame = 1, .off = .{ -2.1, 12.5, -22.8 } }, .{ .frame = 18, .off = .{ -1.2, 15.2, -27.7 } }, .{ .frame = 28, .off = .{ -0.4, 15.5, -33.9 } }, .{ .frame = 38, .off = .{ 1.1, 13.9, -43.8 } }, .{ .frame = 52, .off = .{ 1.6, 8.8, -50.8 } }, .{ .frame = 76, .off = .{ 1.4, 6, -62 } } };
        const second = [_]Pose{ .{ .frame = 1, .off = .{ -3.2, 17.7, -38 } }, .{ .frame = 18, .off = .{ -0.3, 16.6, -48.5 } }, .{ .frame = 38, .off = .{ 1.8, 12, -58 } }, .{ .frame = 52, .off = .{ 1.5, 6, -66 } }, .{ .frame = 76, .off = .{ 1, 5, -80 } } };
        fn unit(q: math.Quat) math.Quat {
            return q / @as(math.Quat, @splat(@sqrt(@reduce(.Add, q * q))));
        }
        fn pose(comptime of: []const Pose, t: f32) Pose {
            const at = std.math.clamp(t, of[0].frame, of[of.len - 1].frame);
            for (of[1..], of[0 .. of.len - 1]) |b, a| if (at <= b.frame) {
                const k = smooth(a.frame, b.frame, at);
                return .{ .frame = at, .off = a.off + (b.off - a.off) * splat(k), .turn = unit(a.turn + (b.turn - a.turn) * @as(math.Quat, @splat(k))), .steer = std.math.lerp(a.steer, b.steer, k) };
            };
            unreachable;
        }
        fn move(st: *Stage, t: f32) !void {
            const p = pose(&own, t);
            const at: bagel.Instance = .{ .position = st.eye(t).at + p.off, .scale = 1, .rotation = p.turn };
            const bars = on(at, cycle.bars, stage.times(stage.times(turned(0, 27, 0), turned(p.steer, 0, 0)), turned(0, -27, 0)));
            const roll = turned(0, -0.5 * t / cycle.radius / std.math.rad_per_deg, 0);
            const parts = [_]bagel.Instance{ at, bars, on(bars, cycle.front, roll), on(at, cycle.rear, roll), on(on(bars, .{ -0.345, 0.085, 0 }, turned(-22, 0, 0)), .{ 0.309, -0.06, -0.1 }, stage.no_turn), on(on(bars, .{ 0.345, 0.085, 0 }, turned(22, 0, 0)), .{ -0.309, -0.06, -0.1 }, stage.no_turn), on(at, .{ -0.219, 0.314, 0.345 }, .{ -0.1636, 0.0893, 0.1012, 0.9773 }), on(at, .{ 0.219, 0.269, 0.008 }, .{ 0.2661, -0.0892, -0.0606, 0.9579 }) };
            for (parts, st.movers[0..parts.len]) |part, i| try st.put(i, part);
            inline for (.{ &first, &second }, .{ 8, 13 }, .{ 12, -14 }) |of, i, lean| {
                const o = pose(of, t);
                const down = height(o.off[0], o.off[2]);
                const up = smooth(0, 2.5, o.off[1] - down);
                try cycle.put(st, i, .{ .position = .{ o.off[0], @max(o.off[1], down), o.off[2] }, .scale = 1, .rotation = turned(-lean * up, 14 * up, 0.6 * lean * up) }, 0.5 * t, lean * up);
            }
        }
    };
    for (0..7) |i| try s.app.setFinish((try s.model("hump")).?, @intCast(i), .{ .vary = 2, .specular = 0.3 });
    _ = try s.use("banner", .ground, .{ .position = .{ -2.0, 8.6, -38.2 }, .scale = 1, .rotation = turned(-12, 0, 8) });
    _ = try s.use("tank", .ground, .{ .position = .{ 7.3, height(7.3, -21.4), -21.4 }, .scale = 1, .rotation = turned(24, 0, 0) });
    var wood = s.shape();
    for ([_]f32{ -1.3, 1.3 }) |x| try wood.box(.{ 37 + x, 17.5, -34 }, .{ 0.3, 11, 0.3 }, stage.no_turn);
    try wood.box(.{ 37, 22.4, -34 }, .{ 5, 0.22, 0.22 }, stage.no_turn);
    _ = try s.add(.{ 0.07, 0.055, 0.045 }, wood);
    const keys = try s.a.alloc(stage.Key, 40);
    for (keys, 0..) |*k, i| {
        const t = 2 * @as(f32, @floatFromInt(i));
        k.* = .{ .frame = t, .at = W.eye(t), .pitch = 2 };
    }
    s.keys = keys;
    for ([_][]const u8{ "red_cycle", "close_cycle", "close_cycle_wheel", "red_cycle_wheel", "red_first_left", "red_first_right", "red_first_foot", "red_first_foot" }, 0..) |name, i|
        s.movers[i] = try s.addAt(try s.model(name) orelse return, place.still);
    if (try cycle.add(s, "coal_cycle", "blue_ride", 8) and try cycle.add(s, "ochre_cycle", "sand_ride", 13)) s.move = W.move;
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

/// The lot's models: as the shots from the ramp's foot need them, and as those from farther off do.
const near = [_][]const u8{ "lot", "heap", "ramps", "crane", "horizon" };
const yard = [_][]const u8{ "yard_lot", "yard_bank", "yard_ramps", "yard_crane", "yard_town" };

/// The lot with a take-off ramp and a landing beside it, and a pole that a crane holds between them; the ramp's foot at the
/// origin, up it -z (assets/lot.py). The sun `right` of -z and `up` high.
fn ramps(s: *Stage, right: f32, up: f32, models: []const []const u8) !void {
    s.sun(right, up, .clear);
    s.environment.exposure -= 0.5;
    // The mat's strands shade each other, by rays: finer than a texel of the shadow maps.
    s.app.renderer.gi.ray_detail = 0.0002;
    s.app.renderer.shadows.contact = true;
    s.environment.lens.sharpen = 1;
    for (models) |name| if (!try s.use(name, .ground, place.still)) return;
    // Trees and scrub past the cars.
    for (0..150) |k| {
        const i: i32 = @intCast(k);
        const a = std.math.tau * @as(f32, @floatFromInt(i)) / 150 + 0.04 * stage.hash(i, 1);
        const r = 135 + 28 * stage.hash(i, 2);
        if (@cos(a) > 0.3 and @sin(a) < -0.3) continue; // there stand a shed and tents
        _ = try s.use(if (k % 3 == 0) "lot_tree" else "lot_scrub", .ground, .{ .position = .{ r * @cos(a), -0.4, r * @sin(a) }, .scale = if (k % 3 == 0) 1.1 + 0.3 * stage.hash(i, 3) else 1.7 + 0.7 * stage.hash(i, 3), .rotation = turned(180 * stage.hash(i, 4), 0, 0) });
    }
    // Parked in rows all round.
    const kinds = [_][]const u8{ "car_white", "car_dark", "van", "car_red", "car_white", "truck", "car_dark", "van", "truck_dark" };
    for (0..520) |k| {
        const i: i32 = @intCast(k);
        const row: f32 = @floatFromInt(k % 5);
        const along: f32 = @floatFromInt(k / 5);
        const kind = kinds[@intFromFloat(@abs(stage.hash(i, 3)) * 8.99)];
        if (stage.hash(i, 9) > 0.75 or kind[0] == 't' and row < 3) continue;
        const back = k % 2 == 0;
        const at: V = if (k < 130) .{ -70 + 5.2 * along + stage.hash(i, 5), -0.25, -68 - 7.5 * row } else if (k >= 390) .{ -98 - 7.5 * row, -0.25, -100 + 5.6 * (along - 78) + stage.hash(i, 5) } else if (k >= 260) .{ -75 + 5.2 * (along - 52) + stage.hash(i, 5), -0.25, 62 + 7.5 * row } else .{ 64 + 7.5 * row, -0.25, -70 + 5.6 * (along - 26) + stage.hash(i, 5) };
        _ = try s.use(kind, .ground, .{ .position = at, .scale = 1, .rotation = turned((if (k < 130 or k >= 260 and k < 390) @as(f32, 0) else 90) + (if (back) @as(f32, 180) else 0) + 4 * stage.hash(i, 6), 0, 0) });
    }
}

/// Along the ramp's curve: `along` metres up it from its foot, `x` from its middle; level before it and straight on after.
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

/// How far to the right of the take-off's way up the sun stands on that evening, and how high.
const dusk = [2]f32{ 155, 5.1 };

/// The lot on that evening: its sun, the camera's exposure, the reel's white and its colourist's hand, fitted to sky, paint, earth and mat at once (ramp_foot).
fn evening(s: *Stage, models: []const []const u8) !void {
    try ramps(s, dusk[0], dusk[1], models);
    s.environment.exposure -= 0.054;
    // Dust hangs in the air, and lights the shade less blue; the reel's camera lifts what is dark besides, twice over.
    s.environment.atmosphere.mie_scattering = 18.4e-6;
    s.environment.atmosphere.rayleigh_scattering[0] *= 0.7;
    s.environment.sky_light = 2.9;
    s.environment.grade = .{ .white = .{ 0.687, 1, 0.691 }, .mix = .{ .{ 1.663, -0.083, -0.580 }, .{ 0.103, 1.009, -0.112 }, .{ -0.249, 0.294, 0.956 } }, .slope = .{ 0.884, 1.095, 1.191 }, .offset = .{ 0.0150, 0.0396, 0.1756 }, .power = .{ 0.916, 1.547, 2.479 }, .saturation = 0.809 };
}

/// What stands about the lot on its right, and those who watch.
fn crowd(s: *Stage) !void {
    for ([_][]const u8{ "stands", "clutter" }) |name| if (!try s.use(name, .ground, place.still)) return;
    // Some of the riders' own vans and trucks near by, and those who watch, by the barriers and in knots about the lot.
    for ([_]struct { []const u8, f32, f32, f32 }{ .{ "van", 27, -11, 70 }, .{ "car_white", 26, -4, 95 }, .{ "truck_dark", 33, 9, 12 }, .{ "van", 28, 3, 110 }, .{ "car_dark", 31, -17, 60 } }) |v|
        _ = try s.use(v[0], .ground, .{ .position = .{ v[1], 0, v[2] }, .scale = 1, .rotation = turned(v[3], 0, 0) });
    for (0..46) |k| {
        const i: i32 = @intCast(k);
        const knot: V = ([_]V{ .{ 25.8, 0, -13 }, .{ 25.6, 0, -6 }, .{ -25.6, 0, 6 }, .{ 17, 0, -4.2 }, .{ 25.9, 0, 0 } })[k % 5];
        const by_wall = k % 5 != 3;
        const at = knot + V{ (if (by_wall) @as(f32, 0.7) else 1.6) * stage.hash(i, 31), 0, (if (by_wall) @as(f32, 4) else 1.4) * stage.hash(i, 32) };
        const to: V = V{ 0, 0, 2 } - at;
        _ = try s.use(([_][]const u8{ "watcher_a", "watcher_b", "watcher_c", "watcher_a", "watcher_b", "watcher_d" })[k % 6], .ground, .{ .position = at, .scale = 1 + 0.06 * stage.hash(i, 33), .rotation = turned(std.math.atan2(to[0], -to[2]) / std.math.rad_per_deg + 28 * stage.hash(i, 34), 0, 0) });
    }
}

/// The head of the one who looks, for his shadow: up the sun's rays from him and out of his sight.
fn shadowed(s: *Stage, part: usize, bike: bagel.Instance) !void {
    const right, const up = .{ std.math.degreesToRadians(dusk[0]), std.math.degreesToRadians(dusk[1]) };
    const sun: V = .{ @sin(right) * @cos(up), @sin(up), -@cos(right) * @cos(up) };
    try s.put(part, .{ .position = @as(V, bike.position) + sun * splat(2.5), .scale = 1, .rotation = bike.rotation });
}

/// The rider whose camera it is, on his bike: his body only casts its shadow, for the camera is on him; before it are his hands on the bars.
fn himself(s: *Stage) !bool {
    if (!try moto.add(s, "night_moto", null, 0)) return false;
    s.movers[4] = try s.addAt(try s.model("night_shade") orelse return false, place.still);
    for (s.movers[5..7], [_][]const u8{ "night_arms_left", "night_arms_right" }) |*m, name| m.* = try s.addAt(try worn(s, name) orelse return false, place.still);
    s.movers[7] = try s.addAt(try s.model("night_lid") orelse return false, place.still);
    return true;
}

/// Puts `himself` where his bike is, its wheels and bars as `Machine.put` has them; his hands stay on the grips as those turn.
fn rides(s: *Stage, bike: bagel.Instance, rolled: f32, steer: f32) !void {
    try moto.put(s, 0, bike, rolled, steer);
    for ([_]usize{ s.movers[4], s.movers[7] }) |m| try shadowed(s, m, bike);
    for (s.movers[5..7]) |m| try s.put(m, on(s.parts.items[s.movers[1]].at, .{ 0, 0.029, -0.018 }, stage.no_turn));
}

/// A bike's place `up` metres along the take-off's curve, `x` from its middle, leaning by `roll`.
fn climbing(x: f32, up: f32, roll: f32) bagel.Instance {
    const on_it = camera.takeoff(up);
    const turn = turned(0, on_it.slope, roll);
    // Its wheels stand on a hollow, 4 cm under its middle.
    return .{ .position = V{ x, 0, 0 } + on_it.at + math.rotate(turn, V{ 0, 0.04, 0 }), .scale = 1, .rotation = turn };
}

pub fn rampFoot(s: *Stage) !void {
    try evening(s, &near);
    // As the reel's own camera went, found from its picture.
    s.turns = &.{};
    s.keys = &.{ .{ .frame = 0, .at = .{ 1.217, 1.699, 1.932 }, .yaw = -22.83, .pitch = -4.28, .roll = -5.22 }, .{ .frame = 4, .at = .{ 1.008, 1.699, 1.666 }, .yaw = -22.10, .pitch = -2.51, .roll = -5.02 }, .{ .frame = 8, .at = .{ 0.826, 1.693, 1.411 }, .yaw = -21.53, .pitch = -0.78, .roll = -4.78 }, .{ .frame = 12, .at = .{ 0.662, 1.690, 1.183 }, .yaw = -20.98, .pitch = 1.06, .roll = -4.60 }, .{ .frame = 16, .at = .{ 0.523, 1.698, 0.979 }, .yaw = -20.54, .pitch = 2.92, .roll = -4.35 }, .{ .frame = 20, .at = .{ 0.401, 1.700, 0.786 }, .yaw = -20.14, .pitch = 4.79, .roll = -4.11 }, .{ .frame = 24, .at = .{ 0.304, 1.700, 0.606 }, .yaw = -19.99, .pitch = 6.27, .roll = -3.89 }, .{ .frame = 28, .at = .{ 0.230, 1.697, 0.440 }, .yaw = -20.04, .pitch = 7.45, .roll = -3.71 }, .{ .frame = 32, .at = .{ 0.182, 1.697, 0.298 }, .yaw = -20.24, .pitch = 8.53, .roll = -3.48 }, .{ .frame = 33, .at = .{ 0.174, 1.699, 0.265 }, .yaw = -20.32, .pitch = 8.79, .roll = -3.42 } };
    if (!try himself(s)) return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            // He rolls round to the left, his bars turned into it at first, and looks to his right, up the ramp: found from the
            // mudguard, the gauge and the right grip in the reel's picture.
            const left = 34 + 40 * smooth(-6, 38, t);
            const turn = turned(-left, 0, 0);
            const e = st.eye(t).at;
            const back = math.rotate(turn, V{ -0.16, 0, 0.13 });
            const bike: bagel.Instance = .{ .position = .{ e[0] - back[0], 0.01, e[2] - back[2] }, .scale = 1, .rotation = turn };
            try rides(st, bike, 2.4 * t / 33, -20 * (1 - smooth(2, 24, t)));
        }
    }.move;
}

pub fn rampWide(s: *Stage) !void {
    s.sun(118, 36.5, .clear);
    // The reel's camera has a deeper blue than the air's.
    s.environment.atmosphere.rayleigh_scattering *= V{ 0.4, 0.72, 0.95 };
    s.environment.lens.glare = 0.06;
    s.environment.exposure -= 0.81;
    s.app.renderer.shadows.contact = true;
    s.environment.lens.sharpen = 1;
    s.environment.grade = .{ .white = .{ 0.88, 1, 1.05 }, .mix = .{ .{ 0.994, 0.120, -0.148 }, .{ -0.077, 1.061, -0.020 }, .{ -0.209, 0.026, 1.124 } }, .saturation = 1.05, .power = @splat(1.12) };
    for (yard) |name| if (!try s.use(name, .ground, place.still)) return;
    // A belt of scrub to the left, and here and there by the ways.
    for (0..260) |k| {
        const i: i32 = @intCast(k);
        const belt = k < 200;
        const at: V = if (belt) .{ -30 - 50 * @abs(stage.hash(i, 1)) - 1.5 * stage.hash(i, 5), -0.3, -64 - 34 * @abs(stage.hash(i, 2)) } else .{ 220 * stage.hash(i, 1) + 60, -0.4, -190 - 60 * @abs(stage.hash(i, 2)) };
        _ = try s.use("lot_scrub", .ground, .{ .position = at, .scale = (if (belt) @as(f32, 1.25) else 1.6) + 0.45 * stage.hash(i, 3), .rotation = turned(180 * stage.hash(i, 4), 0, 0) });
    }
    for ([_][3]f32{ .{ -26.6, -9.9, 0.16 }, .{ -36.5, -28.4, 0.2 }, .{ -34, -11, 0.12 }, .{ -33, -58, 0.3 }, .{ -28, -62, 0.25 }, .{ 40, 20, 0.35 }, .{ 48, 28, 0.4 }, .{ 53, 34, 0.4 } }, 0..) |b, k|
        _ = try s.use("lot_scrub", .ground, .{ .position = .{ b[0], -0.05, b[1] }, .scale = b[2], .rotation = turned(77 * @as(f32, @floatFromInt(k)), 0, 0) });
    // Cars where the reel has them, and rows of them far off beyond the ways.
    for ([_]struct { []const u8, f32, f32, f32 }{ .{ "car_white", -17.3, -61.1, 80 }, .{ "car_white", -15.2, -66, 70 }, .{ "car_dark", -11.8, -57.3, 95 }, .{ "car_dark", -20.4, -65, 60 }, .{ "car_white", -9.4, -68, 20 }, .{ "car_dark", -7.2, -64, 15 }, .{ "car_white", -4.4, -70, 10 }, .{ "car_red", -22.6, -66.5, 85 }, .{ "car_white", 34.5, 5.4, 80 }, .{ "car_dark", 36.5, 1.2, 85 }, .{ "car_dark", 62, 24, 20 }, .{ "car_dark", 66, 31, 20 } }) |v|
        _ = try s.use(v[0], .ground, .{ .position = .{ v[1], 0, v[2] }, .scale = 1, .rotation = turned(v[3], 0, 0) });
    const kinds = [_][]const u8{ "car_white", "car_dark", "car_red", "car_white", "car_dark", "van", "car_white", "car_dark", "truck" };
    for (0..190) |k| {
        const i: i32 = @intCast(k);
        if (stage.hash(i, 9) > 0.5) continue;
        const row: f32 = @floatFromInt(k % 4);
        _ = try s.use(kinds[@intFromFloat(@abs(stage.hash(i, 3)) * 8.99)], .ground, .{ .position = .{ 118 + 7.5 * row, -0.25, -95 + 2.7 * @as(f32, @floatFromInt(k / 4)) }, .scale = 1, .rotation = turned(90 + 5 * stage.hash(i, 6), 0, 0) });
    }
    // One bends to the ground before the ramp and one stands on it; others behind the far barrier.
    for (0..26) |k| {
        const i: i32 = @intCast(k);
        const at: V = if (k == 0) .{ 2.7, 0, 1.6 } else if (k == 1) .{ 3.3, 0.84, -2.83 } else .{ 41.5 + 0.43 * 0.9 * @as(f32, @floatFromInt(k)) + 1.2 * stage.hash(i, 31), 0, 10 + 0.9 * @as(f32, @floatFromInt(k)) + stage.hash(i, 32) };
        _ = try s.use(([_][]const u8{ "watcher_a", "watcher_b", "watcher_c", "watcher_d" })[k % 4], .ground, .{ .position = at, .scale = 1 + 0.06 * stage.hash(i, 33), .rotation = turned(180 * stage.hash(i, 34), 0, 0) });
    }
    // Found from the corners of ramps, landing and measure in two of the reel's pictures at once.
    s.turns = &.{};
    s.keys = &.{ .{ .at = .{ -28.31, 4.70, 8.63 }, .yaw = 51.63, .pitch = 6.70, .roll = 0.91 }, .{ .frame = 52, .at = .{ -25.00, 6.84, 7.25 }, .yaw = 50.16, .pitch = 5.66, .roll = 1.82 } };
}

pub fn rampLeap(s: *Stage) !void {
    try evening(s, &near);
    try crowd(s);
    // Found from the ramps' corners in the reel's picture, and in the air from the measure on its crane, the landing and the horizon.
    s.turns = &.{};
    // The keys before the first let the camera ride in with him, so that his long shadow has settled when the shot begins.
    s.keys = &.{ .{ .frame = -12, .at = .{ -0.51, 2.38, 32.6 }, .yaw = -1.2, .pitch = -12, .roll = -4 }, .{ .frame = -8, .at = .{ -0.51, 2.38, 28.3 }, .yaw = -1.2, .pitch = -12, .roll = -4 }, .{ .frame = -4, .at = .{ -0.51, 2.38, 24.0 }, .yaw = -1.2, .pitch = -12, .roll = -4 }, .{ .at = .{ -0.51, 2.38, 19.7 }, .yaw = -1.2, .pitch = -12, .roll = -4 }, .{ .frame = 4, .at = .{ -0.51, 2.38, 15.4 }, .yaw = -1.2, .pitch = -11, .roll = -4 }, .{ .frame = 9, .at = .{ -0.51, 2.38, 10.0 }, .yaw = -1.2, .pitch = -9, .roll = -5 }, .{ .frame = 16, .at = .{ -0.51, 2.38, 2.47 }, .yaw = -1.2, .pitch = -4.4, .roll = -10.5 }, .{ .frame = 26, .at = .{ -0.92, 5.46, -5.97 }, .yaw = -14, .pitch = 13.1, .roll = -17.4 }, .{ .frame = 34, .at = .{ -2.0, 9.8, -8.8 }, .yaw = -31.7, .pitch = 1.1, .roll = -27.9 }, .{ .frame = 40, .at = .{ -2.7, 12.8, -9.7 }, .yaw = -36.7, .pitch = 3.9, .roll = -38.7 }, .{ .frame = 48, .at = .{ -3.4, 15.4, -10.2 }, .yaw = -49.3, .pitch = 1.2, .roll = -60.8 }, .{ .frame = 64, .at = .{ -4.6, 21.2, -11.3 }, .yaw = -60.4, .pitch = -13, .roll = -99.7 }, .{ .frame = 78, .at = .{ -6.2, 25.2, -11 }, .yaw = -68, .pitch = -23.5, .roll = -131.2 } };
    if (!try himself(s)) return;
    // He looks down on himself in the air.
    s.movers[8] = try s.addAt(try s.model("night_arms_rest") orelse return, place.still);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            // Up the ramp a good metre a frame; from its steep part on it turns under him, and its keys are in his own view, from grips, mudguard and gauge.
            const under_him = [_]camera.Key{ .{ .frame = 26, .at = .{ -0.24, -1.77, -0.92 }, .yaw = 23.1, .pitch = 32.8, .roll = 19.4 }, .{ .frame = 34, .at = .{ 0.95, -1.05, -1.2 }, .yaw = 35, .pitch = 58 }, .{ .frame = 40, .at = .{ 1, -1.1, -1 }, .yaw = 48, .pitch = 53 }, .{ .frame = 48, .at = .{ 0.59, -1.36, -0.91 }, .yaw = 62, .pitch = 33.5, .roll = 20.8 }, .{ .frame = 64, .at = .{ 0.4, -1.39, -0.86 }, .yaw = 59.3, .pitch = 25.4, .roll = 39.2 }, .{ .frame = 78, .at = .{ 0.33, -1.52, -0.84 }, .yaw = 59.3, .pitch = 25.4, .roll = 39.2 } };
            const up = 8.6 + 1.078 * (t - 26) - 0.12 * (1 - smooth(9, 16, t));
            const e = st.eye(t);
            const b = camera.eye(&under_him, &.{}, t);
            const bike: bagel.Instance = if (t < 26) climbing(-0.17 - 0.078 * std.math.clamp(t - 16, 0, 10), up, std.math.clamp(3 + 0.8 * (t - 26), -5, 3)) else .{ .position = e.at + math.rotate(e.turn, b.at), .scale = 1, .rotation = stage.times(e.turn, b.turn) };
            try rides(st, bike, up, 0);
            try st.put(st.movers[8], bike);
        }
    }.move;
}

/// The height of a heap `high` metres high and some `wide` across its foot, `x` and `z` from its middle.
fn heaped(x: f32, z: f32, wide: f32, high: f32) f32 {
    const r = @sqrt(x * x + z * z) / (0.5 * wide) + 0.25 * stage.noise(0.35 * x, 0.35 * z);
    return high * stage.smooth(1.1, 0.1, r) * (1 + 0.12 * stage.noise(1.7 * x, 1.7 * z)) - 0.1;
}

pub fn rampSide(s: *Stage) !void {
    // An hour before the evening of the shots from the ramp's foot.
    try ramps(s, dusk[0], 16, &.{ "yard_lot", "yard_bank", "yard_ramps_dim", "yard_crane", "yard_town" });
    s.environment.exposure += 0.23;
    // Fitted to the reel's sky, earth and mats.
    s.environment.grade = .{ .white = .{ 1.07, 1, 1.178 }, .mix = .{ .{ 1.004, 0.002, -0.005 }, .{ 0.003, 0.994, 0.034 }, .{ -0.087, -0.032, 1.01 } }, .slope = .{ 1.148, 1.133, 1.173 }, .offset = .{ 0.0131, 0.008, 0.0205 }, .power = .{ 1.153, 1.152, 1.219 }, .saturation = 1.27 };
    // Found from the ramps' corners.
    s.turns = &.{};
    s.keys = &.{.{ .at = .{ -10.22, 0.35, 5.33 }, .yaw = 16.81, .pitch = 36.68, .roll = 9.86 }};
    // Heaps of dug earth: one behind the stand, a red lifter before it, and one at the end of the lot on whose crest the next rider waits.
    var heaps = s.shape();
    try heaps.ground(14.5, -33.5, 50, 90, struct {
        fn at(x: f32, z: f32) f32 {
            return heaped(x - 14.5, z + 33.5, 26, 8.4);
        }
    }.at);
    try heaps.ground(37, -12, 40, 90, struct {
        fn at(x: f32, z: f32) f32 {
            return heaped(x - 37, z + 12, 15, 1.3);
        }
    }.at);
    _ = try s.add(.{ 0.30, 0.125, 0.05 }, heaps);
    var lifter = s.shape();
    try lifter.box(.{ 11, 1.5, -21 }, .{ 2.6, 0.9, 1.6 }, turned(20, 0, 0));
    try lifter.box(.{ 9.6, 2.7, -21 }, .{ 0.35, 2.8, 0.35 }, turned(20, 0, -20));
    _ = try s.add(.{ 0.45, 0.012, 0.012 }, lifter);
    var tyre = s.shape();
    try tyre.ball(.{ 11.2, 0.62, -20 }, .{ 0.62, 0.62, 0.2 });
    _ = try s.add(.{ 0.02, 0.02, 0.02 }, tyre);
    var hub = s.shape();
    try hub.ball(.{ 11.2, 0.62, -19.9 }, .{ 0.36, 0.36, 0.2 });
    _ = try s.add(.{ 0.6, 0.55, 0.4 }, hub);
    if (!try moto.add(s, "night_moto", "night_leap", 5)) return;
    try moto.put(s, 5, .{ .position = .{ 31, heaped(-6, -2, 15, 1.3), -14 }, .scale = 1, .rotation = turned(-50, 0, 0) }, 0, 0);
    if (!try moto.add(s, "night_moto", "night_leap", 0)) return;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            // His flight off the lip, as measured from the reel: by its curve he falls as one does. He leaves it nose up with his back to the camera, and tips over to the left.
            const turn = stage.times(st.eye(t).turn, stage.times(stage.times(turned(0, 0, -33 - 1.4 * @max(t - 6, 0)), turned(0, 90, 0)), turned(0, 0, 25)));
            const middle: V = .{ -1.71 - 0.121 * t + 0.0005 * t * t, 9.73 + 0.457 * t - 0.0053 * t * t, -7 };
            try moto.put(st, 0, .{ .position = middle - math.rotate(turn, V{ 0, 0.75, 0 }), .scale = 1, .rotation = turn }, 0.6 * t, 0);
        }
    }.move;
}

pub fn rampFlip(s: *Stage) !void {
    try evening(s, &near);
    try crowd(s);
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
