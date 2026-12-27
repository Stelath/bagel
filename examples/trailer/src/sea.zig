//! Shots on the sea, in its waves and under it.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const kit = @import("kit.zig");
const camera = @import("camera.zig");
const stage = @import("stage.zig");
const Stage = stage.Stage;
const V = stage.V;
const Colour = stage.Colour;
const smooth = stage.smooth;
const turned = stage.turned;
const splat = stage.splat;

pub const spray = [_]bagel.GrainKind{
    .{ .count = 56000, .colour = .{ 0.9, 0.95, 1 }, .density = 1000, .forward = 0.55, .glint = 1, .bounce = 0, .flies = 1.8, .lies = 0 },
    .{ .count = 20000, .colour = .{ 0.95, 0.98, 1 }, .density = 1000, .forward = 0.35, .many = 64000, .apart = .{ 0.035, 0.18 }, .bounce = 0, .flies = 2.5, .lies = 0 },
    .{ .count = 30000, .colour = .{ 0.92, 0.95, 0.98 }, .density = 1000, .forward = 0.32, .many = 260000, .apart = .{ 0.15, 0.46 }, .bounce = 0, .flies = 2.3, .lies = 0 },
};

fn splash(s: *Stage, at: V, along: V, speed: f32, rate: f32) void {
    const first = @import("snow.zig").grains.len;
    const count: u32 = @intFromFloat(rate * @min(0.05, s.app.frame_seconds));
    s.app.throwGrains(.{ .kind = first, .count = count, .at = at, .along = along, .round = 0.06, .velocity = .{ 0, speed, 0 }, .scatter = speed * 0.65, .size = .{ 0.001, 0.012 }, .uneven = 0.85 });
    s.app.throwGrains(.{ .kind = first + 1, .count = count / 4, .at = at, .along = along, .round = 0.1, .velocity = .{ 0, speed * 0.9, 0 }, .scatter = speed * 0.6, .size = .{ 0.00008, 0.0004 } });
}

/// Trace the spray once at shot setup. The GPU advances the drops and lights their mist.
fn pour(s: *Stage, lip: bagel.falling.Lip, level: f32, drops: u32, mist: f32, seed: u64) !bagel.Strand {
    const Pool = struct {
        y: f32,
        pub fn hit(pool: @This(), a: V, b: V) ?bagel.falling.Hit {
            if (a[1] <= pool.y or b[1] > pool.y) return null;
            return .{ .share = (a[1] - pool.y) / (a[1] - b[1]), .normal = .{ 0, 1, 0 } };
        }
    };
    var random = std.Random.DefaultPrng.init(seed);
    const paths = try s.a.create(bagel.falling.Paths);
    paths.* = bagel.falling.trace(lip, random.random(), Pool{ .y = level });
    return .{ .paths = paths, .velocity = .{ lip.velocity[0], lip.velocity[2] }, .width = lip.width, .spread = lip.spread, .threads = lip.threads, .drops = drops, .mist = mist };
}

/// Where the lens is in a wave at a frame of the shot: metres to the right of where its lip comes down, over the still sea and
/// behind that, and how it is turned, `yaw` from the way the wave breaks.
const Ride = struct { frame: f32, at: V, yaw: f32, pitch: f32, roll: f32 };
fn ride(s: *Stage, wave: bagel.WorldSea.Plunge, level: f32, path: []const Ride) !void {
    const go = wave.velocity();
    const keys = try s.a.alloc(@typeInfo(@TypeOf(s.keys)).pointer.child, path.len);
    for (keys, path) |*k, p| {
        const seconds = p.frame / film.rate;
        k.* = .{ .frame = p.frame, .at = p.at + V{ wave.at[0] + go[0] * seconds, level, wave.at[1] + go[1] * seconds }, .yaw = p.yaw, .pitch = p.pitch, .roll = p.roll };
    }
    s.keys = keys;
    s.turns = &.{};
}
const film = @import("shots.zig");
fn barrel(s: *Stage, bright: bool, wave: bagel.WorldSea.Plunge) void {
    s.environment.lens.droplets = 0.38;
    if (bright) {
        s.environment.exposure_compensation = 0.8;
        s.environment.lens.droplet_blur = 0.036;
    }
    s.sea = .{
        .level = -1.2,
        .wind_speed = 5.5,
        .fetch = 600,
        .swell = 0,
        .plunge = wave,
        .medium = if (bright) .{ .absorption = .{ 1.5, 0.2, 0.25 }, .scattering = .{ 0.08, 0.4, 0.42 } } else .{ .absorption = .{ 1.6, 0.54, 0.32 }, .scattering = .{ 0.02, 0.09, 0.14 } },
    };
    held = &.{};
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            // Wave and lens go together, also in the frames that a still settles over, in which only the clock would go on.
            st.app.environment.seconds = t / film.rate;
            if (st.app.bench_view != null) st.app.frame_seconds = 0;
            const e = st.eye(t);
            for (held) |h| {
                const k = camera.eye(h.keys, &.{}, t);
                const turn = stage.times(e.turn, k.turn);
                try st.put(h.part, .{ .position = e.at + math.rotate(e.turn, k.at) + math.rotate(turn, @as(V, h.on.position)), .scale = 1, .rotation = stage.times(turn, h.on.rotation) });
            }
        }
    }.move;
}

/// What he sees of himself and his board: where each part is under the lens, frame by frame, x right, y up and -z ahead of it.
const Held = struct { part: usize, keys: []const stage.Key, on: bagel.Instance = stage.place.still };
/// The shot's own.
var held: []const Held = &.{};

/// Metres of a short board's half width, and that its deck rises towards the nose, `t` metres behind that.
fn halfWide(t: f32) f32 {
    if (t > 0.95) return 0.235 * (1 - 0.4 * (t - 0.95) * (t - 0.95));
    const r = 1 - @max(t, 0) / 0.95;
    return 0.235 * std.math.pow(f32, 1 - r * r, 0.8);
}
fn rises(t: f32) f32 {
    const r = @max(1 - t / 0.8, 0);
    return 0.1 * (r * r - 1);
}
/// Metres that the deck stands over the board's middle, `x` from its middle line. Where he stands wax lies on it in small lumps.
fn decked(x: f32, t: f32, waxed: bool) f32 {
    const half = halfWide(t);
    const out = std.math.clamp(@abs(x) / @max(half, 1e-4), 0, 1);
    const wax = if (waxed) smooth(0.42, 0.5, t) * (1 - smooth(0.8, 0.95, out)) * (0.0011 * smooth(-0.1, 0.35, stage.noise(x / 0.009, t / 0.009)) + 0.0005 * smooth(0, 0.4, stage.noise(x / 0.0035 + 9, t / 0.0035))) else 0;
    return rises(t) + 0.03 * @min(1, half / 0.14) * @sqrt(1 - out * out) + wax;
}

/// A surfer's board, white and without a mark: its nose at the origin, the rest behind that along z.
fn board(s: *Stage, keys: []const stage.Key) !void {
    const long = 1.8;
    var body = s.shape();
    try body.sheet(220, 700, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const t = long * std.math.pow(f32, std.math.clamp(v, 0, 1), 1.3);
            // The upper half of the way round is the deck.
            const w = std.math.clamp(u, 0, 1);
            const x = halfWide(t) * @cos(std.math.pi * @min(w / 0.8, 1));
            if (w <= 0.8) return .{ x, decked(x, t, true), t };
            const back = (w - 0.8) / 0.2;
            const under = -halfWide(t) * @cos(std.math.pi * back);
            return .{ under, rises(t) - 0.03 * @min(1, halfWide(t) / 0.14) * @sin(std.math.pi * back), t };
        }
    }.at);
    const white = try s.solid(.{ 0.62, 0.64, 0.63 }, body);
    try s.app.setFinish(white, 0, .{ .coat = 0.7, .coat_roughness = 0.12 });
    var middle = s.shape();
    try middle.sheet(1, 200, {}, struct {
        fn at(_: void, u: f32, v: f32) V {
            const t = 0.02 + (long - 0.04) * v;
            return .{ 0.0016 * (1 - 2 * u), decked(0, t, false) + 0.0013, t };
        }
    }.at);
    const part = try s.addAt(white, stage.place.still);
    held = try s.a.dupe(Held, &.{ .{ .part = part, .keys = keys }, .{ .part = try s.add(.{ 0.035, 0.03, 0.025 }, middle), .keys = keys } });
}

/// The way from the lens to the board's nose and the board's turn, from the film: its nose, and its edges at the picture's foot.
const bright_board = [_]stage.Key{
    .{ .frame = 0, .at = .{ 0.0216, -0.176, -1.28 }, .yaw = -3.6, .pitch = 24.0, .roll = -6.0 },
    .{ .frame = 6, .at = .{ -0.122, -0.228, -1.43 }, .yaw = -5.6, .pitch = 23.2, .roll = -10.5 },
    .{ .frame = 10, .at = .{ -0.338, -0.219, -1.26 }, .yaw = -2.9, .pitch = 22.8, .roll = -9.2 },
    .{ .frame = 13, .at = .{ -0.345, -0.26, -0.92 }, .yaw = 5.0, .pitch = 22.2, .roll = 4.7 },
    .{ .frame = 16, .at = .{ -0.226, -0.299, -0.76 }, .yaw = 13.4, .pitch = 20.9, .roll = 10.2 },
    .{ .frame = 19, .at = .{ -0.156, -0.359, -0.752 }, .yaw = 19.1, .pitch = 19.7, .roll = 3.5 },
    .{ .frame = 23, .at = .{ 0.0464, -0.405, -0.792 }, .yaw = 22.0, .pitch = 18.8, .roll = -8.9 },
    .{ .frame = 27, .at = .{ 0.178, -0.413, -0.797 }, .yaw = 18.9, .pitch = 18.0, .roll = -16.5 },
    .{ .frame = 31, .at = .{ 0.19, -0.382, -0.754 }, .yaw = 9.9, .pitch = 17.3, .roll = -11.0 },
    .{ .frame = 35, .at = .{ 0.0681, -0.304, -0.805 }, .yaw = 4.4, .pitch = 15.9, .roll = -5.2 },
    .{ .frame = 39, .at = .{ -0.247, -0.348, -0.805 }, .yaw = 12.0, .pitch = 13.9, .roll = -1.0 },
    .{ .frame = 47, .at = .{ -0.086, -0.349, -0.68 }, .yaw = 25.3, .pitch = 14.8, .roll = 6.6 },
    .{ .frame = 51, .at = .{ 0.0653, -0.334, -0.707 }, .yaw = 27.9, .pitch = 18.3, .roll = 10.3 },
    .{ .frame = 55, .at = .{ 0.192, -0.278, -0.831 }, .yaw = 22.5, .pitch = 20.9, .roll = 3.9 },
    .{ .frame = 59, .at = .{ 0.161, -0.272, -0.847 }, .yaw = 15.9, .pitch = 24.6, .roll = -10.1 },
};
/// Likewise his left shoulder and the way that arm points.
const bright_arm = [_]stage.Key{
    .{ .frame = 5, .at = .{ -0.3, 0.05, 0.35 }, .yaw = -95, .pitch = 5, .roll = 80 },
    .{ .frame = 10, .at = .{ -0.274, 0.0468, 0.262 }, .yaw = -16.8, .pitch = -5.1, .roll = 80.0 },
    .{ .frame = 13, .at = .{ -0.366, 0.0325, 0.106 }, .yaw = 11.0, .pitch = -17.9, .roll = 91.4 },
    .{ .frame = 16, .at = .{ -0.363, 0.0514, 0.0717 }, .yaw = 21.6, .pitch = -26.0, .roll = 103.3 },
    .{ .frame = 19, .at = .{ -0.357, 0.0652, 0.0664 }, .yaw = 22.3, .pitch = -29.8, .roll = 105.2 },
    .{ .frame = 23, .at = .{ -0.373, 0.0398, 0.071 }, .yaw = 13.4, .pitch = -27.8, .roll = 91.9 },
    .{ .frame = 27, .at = .{ -0.358, 0.0308, 0.0848 }, .yaw = -0.8, .pitch = -24.7, .roll = 73.1 },
    .{ .frame = 31, .at = .{ -0.334, 0.0855, 0.0803 }, .yaw = -15.8, .pitch = -9.4, .roll = 46.5 },
    .{ .frame = 35, .at = .{ -0.294, 0.133, -0.0396 }, .yaw = -2.3, .pitch = -8.2, .roll = 26.5 },
    .{ .frame = 39, .at = .{ -0.276, 0.147, -0.138 }, .yaw = 39.7, .pitch = -35.2, .roll = 18.7 },
    .{ .frame = 43, .at = .{ -0.179, 0.193, -0.189 }, .yaw = 70.4, .pitch = -63.2, .roll = 34.3 },
    .{ .frame = 47, .at = .{ -0.258, 0.198, -0.0335 }, .yaw = 41.3, .pitch = -60.0, .roll = 72.5 },
    .{ .frame = 51, .at = .{ -0.35, 0.243, 0.024 }, .yaw = 22.2, .pitch = -46.3, .roll = 102.4 },
    .{ .frame = 55, .at = .{ -0.356, 0.222, 0.101 }, .yaw = -7.7, .pitch = -22.8, .roll = 100.2 },
    .{ .frame = 59, .at = .{ -0.32, 0.05, 0.04 }, .yaw = -81.6, .pitch = 15.9, .roll = 70.0 },
};

/// The surfer whom tools/person makes, where the build has him: his feet on the board and his arm by its shoulder.
fn wearer(s: *Stage, board_keys: []const stage.Key, arm_keys: []const stage.Key) !void {
    // He looks along z, with x to his left.
    const about = turned(180, 0, 0);
    const ankle = 0.86; // behind the nose
    const shoulder: V = .{ 0.21, 1.10, -0.02 };
    var all: std.ArrayList(Held) = .empty;
    try all.appendSlice(s.a, held);
    if (try s.model("surfer")) |him| try all.append(s.a, .{ .part = try s.addAt(him, stage.place.still), .keys = board_keys, .on = .{ .position = .{ 0, decked(0, ankle, false), ankle }, .scale = 1, .rotation = about } });
    if (try s.model("surfer_arm")) |arm| try all.append(s.a, .{ .part = try s.addAt(arm, stage.place.still), .keys = arm_keys, .on = .{ .position = -math.rotate(about, shoulder), .scale = 1, .rotation = about } });
    held = all.items;
}

pub fn duskBarrel(s: *Stage) !void {
    s.sun(4, 9, .{ .cirrus = 0.6 });
    s.environment.exposure_compensation = -1.2;
    s.environment.grade.white = .{ 0.55, 0.85, 1.5 };
    const wave: bagel.WorldSea.Plunge = .{ .height = 2.6, .peel = 6.5 };
    try ride(s, wave, -1.2, &.{ .{ .frame = 0, .at = .{ -1.2, 1.1, 1.5 }, .yaw = -2, .pitch = -2, .roll = 0 }, .{ .frame = 55, .at = .{ -1.2, 1.1, 1 }, .yaw = -2, .pitch = -2, .roll = 0 } });
    barrel(s, false, wave);
    const surfer = try kit.person(s, .{ .top = kit.black, .legs = kit.black, .bare = true }, .crouched);
    const at = s.seen(0, 0.385, 0.62, 5.5);
    try surfer.put(s, .{ .position = at, .scale = 0.95, .rotation = turned(150, 0, 0) });
    var land = s.shape();
    try land.ball(.{ 90, -20, -700 }, .{ 330, 120, 60 });
    _ = try s.add(.{ 0.02, 0.03, 0.035 }, land);
}

pub fn brightBarrel(s: *Stage) !void {
    s.sun(-80, 40, .{ .cloud_cover = 0.4, .cloud_depth = 6, .cloud_height = 1800, .cloud_size = 0.5 });
    const wave: bagel.WorldSea.Plunge = .{ .height = 2.6, .peel = 6.5 };
    // From the film: the turns by the horizon in the mouth, the places by the mouth's outline.
    try ride(s, wave, -1.2, &.{
        .{ .frame = 2, .at = .{ -1.57, 0.8, -0.44 }, .yaw = 20, .pitch = -24.1, .roll = -5.4 },
        .{ .frame = 11, .at = .{ -1.52, 0.78, -0.1 }, .yaw = 16.2, .pitch = -22.7, .roll = -5.8 },
        .{ .frame = 21, .at = .{ -1.5, 0.8, 0.25 }, .yaw = 12.7, .pitch = -20.1, .roll = -6.8 },
        .{ .frame = 32, .at = .{ -1.75, 0.95, 0.25 }, .yaw = 6.1, .pitch = -17.1, .roll = -7.1 },
        .{ .frame = 42, .at = .{ -2, 1.1, 0.3 }, .yaw = 2.7, .pitch = -16.7, .roll = -6.8 },
        .{ .frame = 52, .at = .{ -1.95, 1, 1.8 }, .yaw = 1.7, .pitch = -20.5, .roll = -6 },
        .{ .frame = 63, .at = .{ -1.84, 0.84, 3.6 }, .yaw = 7, .pitch = -24.7, .roll = -5 },
    });
    barrel(s, true, wave);
    s.environment.grade = .{ .white = .{ 1, 0.95, 1.2 }, .slope = @splat(1.2), .power = @splat(1.8) };
    try board(s, &bright_board);
    try wearer(s, &bright_board, &bright_arm);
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
    s.sun(29, 7, low_sun);
    s.environment.lens.droplets = 0.23;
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
            if (up and (u < 0.14 or u > 0.8)) splash(st, .{ from[0] + 5 * u + (if (t > 100) @as(f32, 6) else 0), 0, from[2] }, .{ 0.65, 0, 0.2 }, 3, 9000);
            try st.put(st.movers[1], .{ .position = .{ from[0] + 5 * u + (if (t > 100) @as(f32, 6) else 0), -1.6 + 9.6 * u * (1 - u), from[2] }, .scale = if (up) 1 else 0, .rotation = turned(-90, 60 - 120 * u, 0) });
        }
    }.move;
}

fn below(s: *Stage, level: f32, absorption: Colour, scattering: Colour) void {
    s.sun(10, 62, .clear);
    s.sea = .{ .level = level, .wind_speed = 3, .fetch = 400, .swell = 0, .medium = .{ .absorption = absorption, .scattering = scattering } };
    s.environment.exposure = 14.3;
}

pub fn sharkSchool(s: *Stage) !void {
    below(s, 15, .{ 0.27, 0.026, 0.016 }, .{ 0.003, 0.028, 0.038 });
    s.keys = &.{ .{ .pitch = 24 }, .{ .frame = 61, .at = .{ 0.4, 0, -0.6 }, .pitch = 24 } };
    var one = s.shape();
    try shark(&one);
    const mesh = try s.solid(.{ 0.02, 0.05, 0.07 }, one);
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
    below(s, 8, .{ 0.47, 0.038, 0.043 }, .{ 0.009, 0.083, 0.07 });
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
    below(s, 5.0, .{ 0.26, 0.07, 0.013 }, .{ 0.004, 0.017, 0.033 });
    s.environment.exposure = 14.0;
    s.keys = &.{ .{ .pitch = 6 }, .{ .frame = 48, .at = .{ 0, 4.7, -2 }, .pitch = 12 } };
    try humpback(s, 0, 1);
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const u = t / 48;
            const at = V{ 0.5 - 0.6 * u, 0.6 + 4.5 * u, -15 + 5 * u };
            for (st.movers[0..2]) |part| try st.put(part, .{ .position = at, .scale = 0.62, .rotation = turned(40, 48 + 26 * u, 0) });
        }
    }.move;
}

const grey: bagel.Weather = .{ .cloud_cover = 0.92, .cloud_depth = 22, .cloud_height = 900, .cloud_thickness = 400, .cloud_size = 0.7, .fog_density = 0.0009, .fog_falloff = 200 };

pub fn whaleBreach(s: *Stage) !void {
    s.sun(15, 38, grey);
    s.environment.grade.saturation = 0.35;
    s.environment.lens.droplets = 0.5;
    s.sea = .{ .wind_speed = 9, .fetch = 12000, .swell = 0 };
    s.keys = &.{ .{ .at = .{ 0, 0.35, 0 }, .pitch = 4 }, .{ .frame = 60, .at = .{ 0.2, 0.4, -0.4 }, .pitch = 5, .roll = -2 }, .{ .frame = 193, .at = .{ 0.5, 0.45, -1 }, .pitch = 4, .roll = 3 } };
    s.turns = &.{};
    try humpback(s, 0, 1);
    try humpback(s, 2, 3);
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
            const force = smooth(47, 64, t) * smooth(104, 73, t);
            const at = st.seen(60, 0.55, 0.55, 17);
            const impact = V{ at[0], 0, at[2] };
            if (force > 0) {
                splash(st, impact, .{ 4.5, 0, 1.3 }, 13, 51000 * force);
                // The sheet throws off fine drops as it rises and spreads out under gravity.
                const age = @max(0, (t - 48) / @import("shots.zig").rate);
                for (0..9) |j| {
                    const side = @as(f32, @floatFromInt(j)) / 4 - 1;
                    const launch = 11 - 3 * side * side + 2 * stage.hash(@intCast(j), 42);
                    const h = @max(0, launch * age - 4.905 * age * age);
                    const centre = impact + V{ side * (4 + age * 5), 0.6 + 0.55 * h, age * 3 };
                    st.app.throwGrains(.{ .kind = @import("snow.zig").grains.len + 2, .count = @intFromFloat(3400 * force * @min(st.app.frame_seconds, 0.05)), .at = centre, .along = .{ side * 0.7, h * 0.55, 0.7 }, .round = 1.2, .velocity = .{ side * 4, launch - 9.81 * age, 3 }, .scatter = 3, .size = .{ 0.00016, 0.00065 } });
                }
                st.app.renderer.water.?.live.setPours(&.{.{ .at = .{ impact[0], impact[2] }, .radius = 2.3, .weight = 0.65 * force }});
            } else st.app.renderer.water.?.live.setPours(&.{});
        }
    }.move;
}

pub fn dolphinPod(s: *Stage) !void {
    s.sun(8, 38, .clear);
    s.sea = .{ .wind_speed = 2.5, .fetch = 8500, .swell = 0, .medium = .{ .absorption = .{ 0.32, 0.07, 0.12 }, .scattering = .{ 0.009, 0.041, 0.04 } } };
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
            splash(st, .{ at[0], 0, at[2] + 0.75 }, .{ 0.22, 0, 0.18 }, 1.2, 3000);
            st.app.renderer.water.?.live.setPours(&.{.{ .at = .{ at[0], at[2] + 0.75 }, .radius = 0.2, .weight = 0.08 }});
            for (st.movers[5..11], 0..) |part, i| {
                const n: i32 = @intCast(i);
                const u = @mod(t / 30 + 0.5 + 0.5 * stage.hash(n, 1), 1);
                const x = 0.5 + 4.2 * stage.hash(n, 2);
                if (u > 0.72 and u < 0.9) splash(st, .{ x, 0, e.at[2] - 10 - 3.5 * stage.hash(n, 3) - 3 * u }, .{ 0.14, 0, 0.4 }, 1.7, 3000);
                try st.put(part, .{ .position = .{ x, -1.0 + 5.2 * u * (1 - u), e.at[2] - 10 - 3.5 * stage.hash(n, 3) - 3 * u }, .scale = 0.8, .rotation = turned(180 + 10 * stage.hash(n, 4), 38 - 76 * u, 0) });
            }
        }
    }.move;
}

pub fn seabed(s: *Stage) !void {
    below(s, 1.35, .{ 0.43, 0.046, 0.077 }, .{ 0.016, 0.09, 0.074 });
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
    s.environment.lens.droplets = 0.72;
    s.sea = .{ .wind_speed = 8, .fetch = 6000, .swell = 0 };
    s.move = struct {
        fn move(st: *Stage, _: f32) !void {
            splash(st, .{ -0.4, 0, -1.4 }, .{ 1.1, 0, 0.3 }, 2.8, 8500);
            st.app.renderer.water.?.live.setPours(&.{.{ .at = .{ 0, -1.8 }, .radius = 0.65, .weight = 0.28 }});
        }
    }.move;
    s.keys = &.{ .{ .at = .{ 0, 0.75, 0 }, .roll = 14, .pitch = 2 }, .{ .frame = 24, .at = .{ 0, 0.7, 0.2 }, .roll = 10, .pitch = 2 } };
    const man = try kit.person(s, .{ .top = kit.skin, .legs = kit.black, .head = kit.skin, .bare = true }, .{ .elbow = .{ .{ 0.45, 1.25, 0.15 }, .{ -0.3, 1.2, 0.2 } }, .hand = .{ .{ 0.42, 1.6, 0.45 }, .{ -0.3, 1.1, 0.7 } } });
    try man.put(s, .{ .position = .{ 0.0, -0.95, -0.85 }, .scale = 1, .rotation = turned(0, 6, 0) });
}

pub fn kayak(s: *Stage) !void {
    s.environment.lens.droplets = 0.53;
    s.sun(20, 40, .{ .cloud_cover = 0.8, .cloud_depth = 14, .cloud_height = 900, .cloud_thickness = 500 });
    s.keys = &.{ .{ .at = .{ 0, 0, 0 }, .pitch = -12, .yaw = 6 }, .{ .frame = 26, .at = .{ 0.4, -0.6, -4.5 }, .pitch = -12, .yaw = 6 }, .{ .frame = 48, .at = .{ 0.6, -1.9, -8.5 }, .pitch = -24, .yaw = 6 } };
    const H = struct {
        fn water(x: f32, z: f32) f32 {
            return -0.93 + 0.14 * z - 0.85 * smooth(-5, -9, z) + 0.14 * stage.hills(x / 1.4, z / 1.4);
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
    try foam.ground(0, -11, 32, 320, H.water);
    _ = try s.add(.{ 0.44, 0.53, 0.55 }, foam);
    const rapids = try s.a.alloc(bagel.Sheet, 28);
    for (rapids, 0..) |*strip, i| {
        const x = -2.0 + @as(f32, @floatFromInt(i % 4)) * 1.9;
        const z = 2 - @as(f32, @floatFromInt(i / 4)) * 3.3;
        strip.* = .{ .from = .{ x, H.water(x, z), z }, .to = .{ x, H.water(x, z - 4), z - 4 }, .outward = .{ 0, 1, 0 }, .width = 2.8, .foam = 1, .depth = 0.32 };
    }
    s.sheets = rapids;
    s.move = struct {
        fn move(st: *Stage, t: f32) !void {
            const bow = st.eye(t).at + V{ 0, -0.7, -1.6 };
            splash(st, bow, .{ 0.53, 0, 0.15 }, 2.8, 6500);
        }
    }.move;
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
    s.sun(-29, 25.5, .clear);
    // The way flown and the lip, as places on it followed through the film give them: 32 m in two seconds.
    s.keys = &.{
        .{ .at = .{ 0, 8, 0 }, .yaw = 11.54, .pitch = -2.59, .roll = -5.85 },
        .{ .frame = 16, .at = .{ 1.7, 8.7, -6.7 }, .yaw = 11.92, .pitch = -2.46, .roll = -5.62 },
        .{ .frame = 32, .at = .{ 3.39, 9.44, -14.56 }, .yaw = 12.48, .pitch = -2.29, .roll = -5.29 },
        .{ .frame = 48, .at = .{ 4.79, 10.3, -23.17 }, .yaw = 13.03, .pitch = -2.14, .roll = -4.97 },
        .{ .frame = 63, .at = .{ 5.58, 11.26, -31.57 }, .yaw = 13.38, .pitch = -2.03, .roll = -4.74 },
    };
    const Rim = struct {
        const falls: std.meta.Child(@FieldType(bagel.WorldSea, "cascade")) = .{
            .centre = .{ -95, -60 },
            .radius = 130,
            .crest = 16,
            .speed = 2.2,
            .flow = 2.6,
            .foam = .{ 0.46, 0.665, 0.77 },
            .clear = .{ 0.13, 0.36, 0.38 },
            .parcels = 32 << 20,
            .bends = .{ 45, 45, 45, 45, 45, 45, 45, 45, 45, 45, 44.7, 38.2, 31.5, 24.4, 17, 9.2, 0.9, -7.9, -12.9, -14.8, -16.8, -18.5, -19, -17.9, -18.1, -18, -18.9, -18.8, -18.5, -19.2, -19.7, -18.7, -15.4, -11.3, -6.5, -1, 3.8, 8.1, 11.6, 14.4, 18, 22.1, 26.4, 30.9, 35.5, 40.2, 44.7, 48.9, 52.3, 54.7, 55.8, 55.6, 54.2, 52.1, 49.6, 47.2, 44.8, 42.5, 40.2, 37.9, 35.6, 33.4, 31.2, 28.9 },
        };
        fn round(degrees: f32, back: f32, y: f32) V {
            const r = falls.lip((105 - degrees) / 285) + back;
            return .{ falls.centre[0] + r * @cos(degrees * std.math.rad_per_deg), y, falls.centre[1] + r * @sin(degrees * std.math.rad_per_deg) };
        }
        fn at(_: void, u: f32, v: f32) V {
            return round(105 - 285 * u, 4 + 1.1 * stage.hills(100 * u, v * 5) + 4.8 * v, 14.1 - 57.6 * v + 0.7 * stage.noise(110 * u, v));
        }
        fn shore(_: void, u: f32, v: f32) V {
            return round(-103 - 77 * u, 3 + 90 * v, bank(60 * u, 60 * v) - 2 * (1 - smooth(0, 0.05, v)));
        }
        fn bank(x: f32, z: f32) f32 {
            return falls.crest + 0.9 + 0.6 * stage.hills(x / 20, z / 20);
        }
        fn grows(x: f32, z: f32) bool {
            const dx = x - falls.centre[0];
            const dz = z - falls.centre[1];
            const degrees = std.math.atan2(dz, dx) / std.math.rad_per_deg;
            const back = @sqrt(dx * dx + dz * dz) - falls.lip((105 - degrees) / 285);
            return degrees < -105 and back > 9 + 5 * stage.hills(degrees / 3, 0) and back < 50;
        }
    };
    s.sea = .{ .level = -38.4, .swell = 0, .wind_speed = 8, .wind_direction = 225 * std.math.rad_per_deg, .cascade = Rim.falls };
    s.environment.exposure_compensation = 0.45;
    s.environment.lens.glare = 0.02;
    s.environment.lens.shutter = 1.0 / 90.0; // behind a dark filter
    var stone = s.shape();
    try stone.sheet(700, 32, {}, Rim.at);
    try stone.sheet(120, 24, {}, Rim.shore);
    _ = try s.add(.{ 0.032, 0.036, 0.025 }, stone);
    // The wood on the far shore.
    try kit.trees(s, .broad, .{ 0.05, 0.085, 0.045 }, 9000, -240, -220, 130, 5, Rim.bank, Rim.grows);
}

pub fn forestPool(s: *Stage) !void {
    s.sun(120, 55, .clear);
    s.environment.exposure_compensation = 0.75;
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
    s.sea = .{ .level = -8.3, .wind_speed = 1.8, .fetch = 25, .swell = 0, .medium = .{ .absorption = .{ 0.81, 0.45, 0.35 }, .scattering = .{ 0.045, 0.09, 0.08 } } };
    s.strands = try s.a.dupe(bagel.Strand, &.{try pour(s, .{ .from = .{ 2.8, -2.2, -2.4 }, .velocity = .{ -1.6, 0, -3.8 }, .width = 0.9, .spread = 1.15, .threads = 6 }, -8.3, 85000, 0.45, 53)});
    var ledge = s.shape();
    try ledge.ball(.{ -0.3, -2.4, 0.1 }, .{ 1.5, 0.75, 1.1 });
    _ = try s.add(.{ 0.2, 0.17, 0.12 }, ledge);
    try kit.trees(s, .broad, .{ 0.035, 0.085, 0.015 }, 900, 0, -8, 26, 3, H.at, H.grows);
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
