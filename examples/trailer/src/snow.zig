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
const all_snow: bagel.Finish = .{ .cloth_roughness = 3, .specular = 0.6 };
fn settled(much: f32) bagel.Finish {
    return .{ .cloth_roughness = 1 + much, .specular = 0.8 };
}

/// A place on the snowed-in range: the shot's origin, on the snow, and what turns the range to it.
const Spot = struct {
    at: V,
    turn: bagel.math.Quat,

    /// How high the snow lies at `x`, `z` of the shot; its own height where no closer piece reaches.
    fn height(spot: Spot, x: f32, z: f32) f32 {
        return spot.known(x, z) orelse 0;
    }
    fn known(spot: Spot, x: f32, z: f32) ?f32 {
        const q = spot.turn;
        const p = spot.at + bagel.math.rotate(.{ -q[0], -q[1], -q[2], q[3] }, .{ x, 0, z });
        return (surveyed(p[0], p[2]) orelse return null) - spot.at[1];
    }

    /// `n` keys, `step` frames apart, `tall` above the snow under `path(frame)`, and never much below the line between.
    fn over(spot: Spot, s: *Stage, n: usize, step: f32, tall: f32, look: stage.Key, comptime path: fn (f32) [2]f32) !void {
        const keys = try s.a.alloc(stage.Key, n);
        for (keys, 0..) |*k, i| {
            k.* = look;
            k.frame = step * @as(f32, @floatFromInt(i));
            const p = path(k.frame);
            k.at = .{ p[0], spot.height(p[0], p[1]) + tall, p[1] };
        }
        s.keys = keys;
    }
};

/// The closer pieces' heights, as assets/alps.py writes them: for each its place and size, then 512 by 512.
const survey align(4) = @embedFile("ground").*;

/// The snow's height at `x`, `z` of the range, where a closer piece has it.
fn surveyed(x: f32, z: f32) ?f32 {
    const n = 512;
    const all = std.mem.bytesAsSlice(f32, survey[0..]);
    var i: usize = 0;
    while (i + 4 + n * n <= all.len) : (i += 4 + n * n) {
        const u = ((x - all[i]) / all[i + 2] + 0.5) * n - 0.5;
        const v = ((z - all[i + 1]) / all[i + 2] + 0.5) * n - 0.5;
        if (!(u >= 0 and v >= 0 and u < n - 1 and v < n - 1)) continue;
        const h = all[i + 4 ..];
        const c: usize = @intFromFloat(u);
        const r: usize = @intFromFloat(v);
        const fu = u - @floor(u);
        const fv = v - @floor(v);
        return std.math.lerp(std.math.lerp(h[r * n + c], h[r * n + c + 1], fu), std.math.lerp(h[r * n + n + c], h[r * n + n + c + 1], fu), fv);
    }
    return null;
}

/// The range about the shot, `x` metres east and `z` south of its middle at the origin and what lies `azimuth` degrees from
/// north straight ahead. Null without its models.
fn alps(s: *Stage, x: f32, z: f32, azimuth: f32) !?Spot {
    const at: V = .{ x, surveyed(x, z) orelse return null, z };
    // A meter that sees snow alone makes it grey, and an action camera makes it blue.
    s.environment.exposure -= 0.7;
    // shortcut: no bounced light, whose cones take open snow for a hollow and shade it brown; until gi.slang sees a slope's sky.
    s.bounce = false;
    s.environment.grade.white = .{ 0.92, 0.99, 1.10 };
    const spot: Spot = .{ .at = at, .turn = turned(-azimuth, 0, 0) };
    return if (try stands(s, spot, @splat(0), &.{ "alps", "alps_far", "alps_gully", "alps_face", "alps_crest", "alps_ridge", "alps_wood", "alps_field" })) spot else null;
}

/// The snowed-in models `names` about the shot, their own origin at `from` of the survey. False without them.
fn stands(s: *Stage, spot: Spot, from: V, names: []const []const u8) !bool {
    for (names) |name| if (try s.model(name) == null) return false;
    for (names) |name| {
        try s.app.setFinish((try s.model(name)).?, 0, snowy);
        _ = try s.use(name, .ground, .{ .position = bagel.math.rotate(spot.turn, from - spot.at), .scale = 1, .rotation = spot.turn });
    }
    return true;
}

/// What a skier sees of himself in `outfit` (assets/dress.py): legs, both arms with their poles, and the skis he stands on, if any, along the slope,
/// `down` degrees below level. He sits back, so that he has his knees in the picture.
fn wears(s: *Stage, outfit: enum { pine, night, teal }, ski: ?[]const u8, down: f32) !bool {
    s.lean = turned(0, 17, 0);
    // His arms hang lower than that brings them, and wider.
    inline for (.{ "legs", "left", "right" }, .{ 0, -15, 15 }) |part, out| switch (outfit) {
        inline else => |o| if (!try s.use(@tagName(o) ++ "_" ++ part, .body, .{ .position = @splat(0), .scale = 1, .rotation = turned(out, if (out == 0) 0 else -20, 0) })) return false,
    };
    if (ski) |name| for ([_]f32{ -1, 1 }) |side| {
        _ = try s.use(name, .body, .{ .position = .{ 0.162 * side, -1.39, 0.02 }, .scale = 1, .rotation = turned(1.5 * side, -17 - down, 0) });
    };
    return true;
}

/// Young firs bent under snow about (`x`, `z`), or tall ones that shook most of it off, `count` tried within `reach`, where `grows` lets them.
fn firs(s: *Stage, spot: Spot, size: enum { young, tall }, count: i32, x: f32, z: f32, reach: f32, comptime grows: fn (f32, f32) bool) !void {
    const names = [_][2][]const u8{ .{ "spruce_young_a", "laden_sapling_a" }, .{ "spruce_young_b", "laden_sapling_b" }, .{ "spruce_young_c", "laden_sapling_c" } };
    for (names) |pair| {
        for (0..3) |m| try s.app.setFinish(try s.model(pair[0]) orelse return, @intCast(m), settled(0.4));
        try s.app.setFinish(try s.model(pair[1]) orelse return, 0, all_snow);
    }
    var i: i32 = 0;
    while (i < count) : (i += 1) {
        const px = x + reach * stage.hash(i, 11);
        const pz = z + reach * stage.hash(i, 23);
        if (!grows(px, pz)) continue;
        const y = spot.known(px, pz) orelse continue;
        const at: bagel.Instance = .{ .position = .{ px, y - 0.25, pz }, .scale = if (size == .tall) 1.7 + 0.6 * stage.hash(i, 37) else 0.85 + 0.4 * stage.hash(i, 37), .rotation = turned(180 * stage.hash(i, 41), 3 * stage.hash(i, 43), 0) };
        for (names[@intCast(@mod(i, 3))]) |name| {
            _ = try s.use(name, .ground, at);
            if (size == .tall) break;
        }
    }
}

const saplings = [3][]const u8{ "spruce_young_a", "spruce_young_b", "spruce_young_c" };

/// `count` trees tried within `reach` of `middle`, as thick as assets/lake.py has them stand there, and elsewhere in clumps as thick as `sparse`, none lower than `low`, each about `tall` times as large as its model.
fn forest(s: *Stage, spot: Spot, middle: V, reach: f32, count: usize, trees: [3][]const u8, tall: f32, sparse: f32, low: f32) !void {
    for (trees) |name| if (try s.model(name) == null) return;
    const q = spot.turn;
    // The first piece east of the range is the lake's, and how thick trees stand is written as far south of each as it lies east.
    const east = 20000 * @round(spot.at[0] / 20000);
    for (0..count) |n| {
        const i: i32 = @intCast(n);
        const p = middle + V{ reach * stage.hash(i, 3), 0, reach * stage.hash(i, 5) };
        const g = spot.at + bagel.math.rotate(.{ -q[0], -q[1], -q[2], q[3] }, p);
        const clump = sparse * (0.1 + 0.9 * smooth(0, 0.6, stage.hills(p[0] / 130, p[2] / 130)));
        if (spot.height(p[0], p[2]) < low or @max(clump, surveyed(g[0], g[2] + east) orelse 0) < 0.5 + 0.5 * stage.hash(i, 7)) continue;
        _ = try s.use(trees[n % 3], .ground, .{ .position = .{ p[0], spot.height(p[0], p[2]) - 0.3, p[2] }, .scale = tall * (1 + 0.56 * stage.hash(i, 9)), .rotation = turned(180 * stage.hash(i, 11), 0, 0) });
    }
}

/// Snow thrown up by something at `from` of the way the camera goes: lumps that fly `way` metres a frame, give or take
/// `wide`, for as long as they fall. It starts before the shot, so that some is in the air.
/// shortcut: lumps alone, no dust that hangs and fills the picture; when the engine has powder, use that.
/// What flies off loose snow: dust that hangs in the air, powder, clods.
pub const grains = [_]bagel.GrainKind{
    .{ .count = 160_000, .colour = .{ 0.95, 0.97, 0.99 }, .density = 700, .forward = 0.5, .many = 16000, .apart = .{ 0.015, 0.06 }, .bounce = 0, .friction = 0.8, .flies = 4, .lies = 0 },
    .{ .count = 700_000, .colour = .{ 0.93, 0.95, 0.97 }, .density = 700, .forward = 0.6, .glint = 1, .bounce = 0.05, .friction = 0.7, .flies = 1.6, .lies = 0 },
    .{ .count = 160_000, .colour = .{ 0.60, 0.56, 0.50 }, .density = 280, .forward = 0.05, .bounce = 0.12, .friction = 0.62, .flies = 5, .lies = 2 },
    // A wall of it: puffs of a hand's width and more, so many grains in each that a few hide what is behind.
    .{ .count = 160_000, .colour = .{ 0.95, 0.97, 0.99 }, .density = 700, .forward = 0.5, .many = 1_000_000, .apart = .{ 0.08, 0.1 }, .bounce = 0, .friction = 0.8, .flies = 4, .lies = 0 },
};
const sizes = [_][2]f32{ .{ 0.00004, 0.0002 }, .{ 0.0004, 0.003 }, .{ 0.007, 0.035 }, .{ 0.00004, 0.0002 } };
/// How much higher loose snow lies than the snow it is laid on.
const loose = 0.35;
const pack_side = 257;

/// Loose snow as high as `at` over its square about x = 0, z = -10. Always as many heights, so that it stays in the same memory.
fn lay(s: *Stage, at: Loose) !void {
    const heights = try s.a.alloc(f32, pack_side * pack_side);
    const step = at.wide / @as(f32, pack_side - 1);
    for (heights, 0..) |*h, i| h.* = at.at(@as(f32, @floatFromInt(i % pack_side)) * step - at.wide / 2, @as(f32, @floatFromInt(i / pack_side)) * step - at.wide / 2 - 10);
    try s.app.layPack(.{ .corner = .{ -at.wide / 2, -at.wide / 2 - 10 }, .spacing = step, .size = @splat(pack_side), .heights = heights, .deep = loose - 0.05, .colour = .{ 0.86, 0.88, 0.9 }, .uneven = at.uneven, .stands = 4, .flies = &.{
        .{ .kind = 0, .part = 0.008, .size = sizes[0] },
        .{ .kind = 1, .part = 0.12, .size = sizes[1] },
        .{ .kind = 2, .part = 0.2, .size = sizes[2] },
    } });
}

/// Loose snow over what lies there already, sunk into it towards its rim.
const Loose = struct {
    spot: Spot,
    /// Metres across.
    wide: f32 = 64,
    /// How rough the wind left it.
    uneven: f32 = 0.004,
    /// How high the wind heaped it into low swells, a metre or two long and three times as wide.
    swells: f32 = 0,
    /// Where along x something has gone by at z, pressed it down and heaped it up on both sides.
    way: ?*const fn (f32) f32 = null,
    pub fn at(l: Loose, x: f32, z: f32) f32 {
        const off = if (l.way) |way| @abs(x - way(z)) else 100;
        const pressed = 0.06 * smooth(0.5, 0.15, off) - 0.02 * smooth(0.35, 0.6, off) * smooth(1.1, 0.65, off);
        return l.spot.height(x, z) + l.swells * stage.noise(x / 2.6 + 0.3 * z, z / 0.9) - 0.1 + (loose + 0.1) * smooth(l.wide / 2 - 2, l.wide / 2 - 10, @abs(x)) * smooth(l.wide / 2 - 2, l.wide / 2 - 8, @abs(z + 10)) - pressed;
    }
};

const Thrown = struct { from: V, way: V, wide: f32, size: f32, first: usize, count: usize, every: f32 };
var thrown: [stage.shots]Thrown = undefined;

fn throws(s: *Stage, from: V, way: V, wide: f32, size: f32, count: usize) !void {
    const first = s.parts.items.len;
    for ([_][]const u8{ "clod_a", "clod_b", "clod_c" }) |name| try s.app.setFinish(try s.model(name) orelse return, 0, all_snow);
    for (0..count) |i| _ = try s.use(switch (i % 3) {
        0 => "clod_a",
        1 => "clod_b",
        else => "clod_c",
    }, .ground, stage.place.still);
    thrown[s.number] = .{ .from = from, .way = way, .wide = wide, .size = size, .first = first, .count = count, .every = 30 / @as(f32, @floatFromInt(count)) };
    s.move = fly;
}

fn fly(s: *Stage, t: f32) !void {
    const it = thrown[s.number];
    for (0..it.count) |i| {
        const k: i32 = @intCast(i);
        // Each lump is thrown again every thirty frames.
        const born = @floor((t - it.every * @as(f32, @floatFromInt(i))) / 30) * 30 + it.every * @as(f32, @floatFromInt(i));
        const age = t - born;
        const again: i32 = k + 977 * @as(i32, @intFromFloat(@round(born)));
        const eye = s.eye(@max(born, 0));
        const by = s.upright(eye);
        const drift: V = .{ stage.hash(again, 1), 0.8 * stage.hash(again, 2), stage.hash(again, 3) };
        const at = eye.at + bagel.math.rotate(by, it.from + drift * splat(0.12)) + bagel.math.rotate(by, it.way + drift * splat(it.wide)) * splat(age) - V{ 0, 0.5 * 9.8 / (30.0 * 30.0) * age * age, 0 };
        const small = 0.5 + 0.5 * stage.hash(again, 4);
        try s.put(it.first + i, .{ .position = at, .scale = it.size * (0.12 + small * small * small), .rotation = turned(9 * age * drift[0] + 60 * drift[1], 14 * age * drift[1], 0) });
    }
}

/// A boulder three metres long at a `scale` of 1, with its cap of snow.
fn boulder(s: *Stage, at: V, scale: f32, turn: bagel.math.Quat) !void {
    try s.app.setFinish(try s.model("boulder") orelse return, 0, settled(0.3));
    try s.app.setFinish(try s.model("boulder_cap") orelse return, 0, all_snow);
    for ([_][]const u8{ "boulder", "boulder_cap" }) |name| _ = try s.use(name, .ground, .{ .position = at, .scale = scale, .rotation = turn });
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
    s.sun(98, 21, .{ .cloud_cover = 0.35, .cloud_depth = 14, .cloud_height = 700, .cloud_thickness = 300, .cloud_size = 0.6, .wind_speed = 6 });
    // The middles of the closer pieces are in README.md.
    if (try alps(s, 470 + 2, -866 + 17, 0)) |spot| {
        s.keys = &.{ .{ .at = .{ 0, 1.7, 0 }, .pitch = 14, .yaw = -8 }, .{ .frame = 122, .at = .{ 0, 1.75, -0.6 }, .pitch = 14, .yaw = -8 } };
        for ([_][3]f32{ .{ 0.6, -6.6, 0 }, .{ 1.2, -8.2, 0 }, .{ -0.6, 9, 180 } }) |c| _ = try s.use(if (c[1] == -8.2) "climber_ochre" else "climber", .ground, .{ .position = .{ c[0], spot.height(c[0], c[1]), c[1] }, .scale = 1, .rotation = turned(c[2], 0, 0) });
        // The meter saw more cloud than there is over the sun.
        s.environment.exposure += 1.0;
        var line = s.shape();
        for ([_][2]f32{ .{ -6.4, 0.55 }, .{ 8.8, -0.5 } }) |end| {
            var points: [17]V = undefined;
            for (&points, 0..) |*p, k| {
                const u = @as(f32, @floatFromInt(k)) / 16;
                const x = std.math.lerp(0.35, end[1], u) + 0.05 * stage.noise(9 * u, end[0]);
                const z = end[0] * u;
                // From his harness, along the snow, and up to the other's.
                p.* = .{ x, spot.height(x, z) + 0.02 + 0.95 * smooth(0.14, 0, u) + 0.95 * smooth(0.88, 1, u), z };
            }
            try line.tube(&points, &.{0.0055});
        }
        _ = try s.add(.{ 0.30, 0.42, 0.10 }, line);
        return;
    }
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
    s.sun(-45, 40, .clear);
    if (try alps(s, -2076, 3450 + 8, 0)) |spot| {
        s.keys = try s.a.dupe(stage.Key, &.{ .{ .at = .{ 0, 1.45, 0 }, .pitch = 4, .roll = -4 }, .{ .frame = 58, .at = .{ 0.3, spot.height(0.3, -14) + 1.45, -14 }, .pitch = 4, .yaw = 8, .roll = -4 } });
        try firs(s, spot, .young, 260, -42, -62, 34, struct {
            fn at(x: f32, z: f32) bool {
                return x < -14 and z < -30;
            }
        }.at);
        _ = try s.use("mate", .body, .{ .position = .{ -0.76, -1.70, -0.38 }, .scale = 1, .rotation = turned(8, 0, 0) });
        if (!try s.use("sledge", .body, .{ .position = .{ 0.05, -1.42, -0.95 }, .scale = 1, .rotation = turned(0, 16, 0) })) try machine(s);
        return;
    }
    s.keys = &.{ .{ .pitch = 10, .roll = -4 }, .{ .frame = 58, .at = .{ 0.4, 2.2, -7 }, .pitch = 10, .yaw = 8, .roll = -4 } };
    var white = s.shape();
    try white.ground(0, -10, 200, 260, H.at);
    _ = try s.add(kit.snow, white);
    try kit.trees(s, .conifer, kit.pine, 260, -45, -50, 34, 7, H.at, H.grows);
    try machine(s);
}

/// The front of a snow machine, its bars, and the one who rides beside.
fn machine(s: *Stage) !void {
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
    if (try alps(s, -1131 + 14, 1462 - 3, 255)) |spot| {
        s.keys = &.{.{ .at = .{ 0, 1.72, 0 }, .pitch = -50 }};
        for ([_][3]f32{ .{ -3, -13, 160 }, .{ 0.5, -14, 200 }, .{ 2.5, -14.5, 150 } }) |c| _ = try s.use("skier", .ground, .{ .position = .{ c[0], spot.height(c[0], c[1]), c[1] }, .scale = 1, .rotation = turned(c[2], 0, 0) });
        _ = try wears(s, .pine, "ski_dark", 20);
        return;
    }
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
    if (try alps(s, -136, 1376, 133)) |spot| {
        s.sun(-118, 50, fair);
        s.environment.exposure -= 0.3;
        try spot.over(s, 25, 10, 1.7, .{ .pitch = -42 }, struct {
            fn at(f: f32) [2]f32 {
                return .{ 2.4 * @sin(f / 26) * smooth(40, 90, f), -0.29 * @max(0, f - 40) };
            }
        }.at);
        _ = try wears(s, .night, "ski_blue", 45);
        try throws(s, .{ 0, -1.45, -0.9 }, .{ 0.03, 0.045, -0.20 }, 0.05, 0.028, 420);
        return;
    }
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
    s.sun(-95, 24, fair);
    if (try alps(s, -1131 + 14, 1462 + 3.5, 257)) |spot| {
        try spot.over(s, 9, 10, 1.7, .{ .pitch = -52 }, struct {
            fn at(f: f32) [2]f32 {
                return .{ 0, -0.005 * f * f };
            }
        }.at);
        _ = try wears(s, .pine, "ski_dark", 45);
        s.environment.exposure -= 1.1; // all of it lies in the shade
        try throws(s, .{ 0, -1.45, -0.8 }, .{ 0.02, 0.03, -0.12 }, 0.05, 0.028, 420);
        return;
    }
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

/// The machine that tows him in `snowTow`, which leaves its way to the right and so throws a wall of snow up on his left, between
/// him and the sun; and what he sits on.
const Tow = struct {
    /// Metres a frame, and from the machine's bars to him.
    const pace = 0.48;
    const rope = 10.7;
    /// Metres a frame that the machine and he go to the right meanwhile: he hangs behind on its left, where what it threw up comes to him.
    const aside = 0.19;
    const drifts = 0.12;
    /// The machine's way, in degrees from the shot's.
    const slews = 21.6;
    /// Where the camera on his helmet is over the snow, and the bar he holds from there, and its size.
    const eye = 1.2;
    const holds: V = .{ -0.13, -0.41, -0.47 };
    const wide = 1.14;
    /// From the bar's middle: the way its cords and the rope go, the rope's two ends that far along.
    const drawn: V = .{ 0.0004, -0.06, -1 };
    const line = [2]f32{ 0.58, 8.9 };
    var spot: Spot = undefined;
    var puller: ?usize = null;
    var driver: usize = 0;
    var tube: ?usize = null;
    var held: [2]?usize = @splat(null);
    /// Himself, one of ../people/looks/, if the build made him.
    var sitter: ?bagel.Person = null;
    var sits: usize = 0;
    /// His helmet and the camera on it, which it does not show, for his shadow: lumps of snow, since only baked models throw one.
    var helmet: [2]?usize = @splat(null);
    var last: f32 = 0;

    /// Which way his head looks, frame by frame, as the far hills and his own shadow turn in the reel: yaw, pitch, roll.
    const looks = [_][4]f32{ .{ 0, 1.3, 1.3, 1.9 }, .{ 3, 2.1, 1.4, 2.3 }, .{ 6, 3.1, 1.4, 2.6 }, .{ 14, 5.5, 1.1, 2.2 }, .{ 17, 6.2, 0.8, 1.7 }, .{ 20, 6.9, 0.5, 1.3 }, .{ 23, 7.8, 0, 0.75 }, .{ 26, 8.6, -0.5, 0.2 }, .{ 30, 9.7, -1, -0.4 } };

    fn look(f: f32) [4]f32 {
        var i: usize = 0;
        while (i + 2 < looks.len and f > looks[i + 1][0]) i += 1;
        const a: @Vector(4, f32) = looks[i];
        const b: @Vector(4, f32) = looks[i + 1];
        return a + (b - a) * @as(@Vector(4, f32), @splat(std.math.clamp((f - a[0]) / (b[0] - a[0]), 0, 1)));
    }
    fn side(t: f32) f32 {
        return drifts * t;
    }
    fn on(x: f32, z: f32) V {
        return .{ x, spot.height(x, z) + loose, z };
    }
    /// Where the machine went by at `z`.
    fn went(z: f32) f32 {
        return 0.1 + aside * (-z - rope) / pace;
    }
    /// Degrees to the right and up that `to` lies from the origin.
    fn aims(to: V) @Vector(2, f32) {
        return .{ std.math.atan2(to[0], -to[2]) / std.math.rad_per_deg, std.math.atan2(to[1], @sqrt(to[0] * to[0] + to[2] * to[2])) / std.math.rad_per_deg };
    }
    fn move(s: *Stage, t: f32) !void {
        const frames = std.math.clamp(t - last, 0, 2);
        last = t;
        const z = -pace * t;
        const x = side(t);
        const way: V = .{ 30 * (x - side(t - 1)), 0, -30 * pace };
        s.app.setSolids(&.{.{ .at = on(x, z - 0.5) + V{ 0, 0.14, 0 }, .half = .{ 0.4, 0.09, 0.5 }, .velocity = way }});

        const sled = on(0.1 + aside * t, z - rope);
        const heading = turned(slews, 0, 0);
        const ahead = bagel.math.rotate(heading, V{ 0, 0, -1 });
        const right = bagel.math.rotate(heading, V{ 1, 0, 0 });
        const rests = sled - V{ 0, 0.12, 0 };
        if (puller) |i| try s.put(i, .{ .position = rests, .scale = 1, .rotation = heading });
        try s.put(driver, .{ .position = rests, .scale = 1, .rotation = heading });

        // The tube rides nose up, and its rope turns the bar to the machine as he leans on it.
        if (tube) |i| try s.put(i, .{ .position = on(x, z) + V{ 0, 0, 0.26 }, .scale = 1.05, .rotation = turned(0, 5, 0) });
        const bar = on(x, z) + V{ 0, eye, 0 } + holds;
        const lean = -6.5 + 13 * smooth(0, 14, t) - 28 * smooth(14, 30, t);
        const aim = aims(rests - ahead * splat(1.25) + V{ 0, 0.5, 0 } - bar) - aims(bagel.math.rotate(turned(0, 0, lean), drawn));
        for (held, [_]f32{ wide, 1 }) |h, scale| if (h) |i| try s.put(i, .{ .position = bar, .scale = scale, .rotation = turned(aim[0], aim[1], lean) });
        // He was made with the bar 12 degrees over, of which its model has 15.5, and leans about it.
        if (sitter != null) {
            const leans = turned(0, 0, 0.6 * (lean + 3.5));
            for (helmet, [_]V{ .{ 0, -0.2, 0.34 }, .{ 0, -0.02, 0.12 } }, [_]f32{ 0.28, 0.07 }) |h, from, across| if (h) |i| try s.put(i, .{ .position = on(x, z) + V{ 0, eye, 0 } + bagel.math.rotate(leans, from), .scale = across, .rotation = leans });
            try s.put(sits, .{ .position = bar + bagel.math.rotate(leans, on(x, z) + V{ -0.08, 0.04, -0.07 } - bar), .scale = 1, .rotation = stage.times(leans, turned(180, 0, 0)) });
        }

        // The wall stands as high as it is thrown from the first, for so fine a powder hardly flies; then what falls out of it, and lumps.
        const moved: V = .{ aside * frames, 0, -pace * frames };
        if (s.app.renderer.plume == null) try s.app.drawPlume(.{ .cells = .{ 128, 48, 288 }, .cell = 0.08, .from = .{ -7.7, -0.2, -14.5 }, .ground = on(0, z)[1], .torn = 1, .thins = 1.5, .colour = .{ 0.960, 0.953, 0.951 } });
        s.app.renderer.plume.?.box.ground = on(0, z)[1];
        // It turns harder and throws his way, 22 frames before that comes by him: what stands over him at the end is near, not high.
        const grows = smooth(-8, 8, t);
        if (frames > 0) {
            // Off its track's left side and its left ski, and a low fan past its right ski.
            s.app.throwPlume(.{ .at = sled - ahead * splat(0.4) - right * splat(1.05) + V{ 0, 0.35, 0 }, .along = ahead * splat(0.7) - V{ 0, 0.15, 0 }, .round = 0.6 + 0.3 * grows, .moved = moved, .velocity = V{ 0, 4.7 + 0.4 * grows, -3 } + right * splat(3.2 + 1.2 * grows), .turmoil = 8 + 4.5 * grows, .thick = 22, .uneven = 2 });
            // What it flings highest is thin, and one sees the sky through it.
            s.app.throwPlume(.{ .at = sled - ahead * splat(0.4) - right * splat(1.05) + V{ 0, 0.35, 0 }, .along = ahead * splat(0.7), .round = 0.8, .moved = moved, .velocity = V{ 0, 6 + 4 * grows, -3 } + right * splat(3.2 + 1.2 * grows), .turmoil = 9, .thick = 1, .uneven = 1.4 });
            s.app.throwPlume(.{ .at = sled + ahead * splat(0.2) + right * splat(0.6) + V{ 0, 0.12, 0 }, .along = ahead * splat(0.4), .round = 0.4, .moved = moved, .velocity = V{ 0, 0.8, -4 } + right * splat(5), .turmoil = 3, .thick = 20, .uneven = 0.6 });
        }
        // About the dense of it a thin veil that one sees through.
        if (frames > 0) s.app.throwPlume(.{ .at = sled - ahead * splat(0.9) - right * splat(1.5) + V{ 0, 0.7, 0 }, .along = ahead * splat(0.8), .round = 0.9, .moved = moved, .velocity = V{ 0, 2.2, -2 } + right * splat(1.6), .turmoil = 4.5, .thick = 28 * (1 - 0.6 * grows), .uneven = 0.15 });
        const from = sled - ahead * splat(0.6) - right * splat(0.4) + V{ 0, 0.4, 0 };
        s.app.throwGrains(.{ .kind = 2, .count = @intFromFloat(60 * frames), .at = from, .along = ahead * splat(0.5), .round = 0.2, .moved = moved, .velocity = V{ 0, 5, -4 } - right * splat(2.5), .scatter = 2.2, .size = sizes[2], .uneven = 0.8 });
        // Lumps that the wall lets go as he comes by.
        s.app.throwGrains(.{ .kind = 2, .count = @intFromFloat((4800 + 7200 * smooth(8, 20, t)) * frames), .at = on(Tow.went(z - 4) - 1.2, z - 4) + V{ 0, 1.1, 0 }, .along = .{ 0, 0, 5 }, .round = 0.9, .moved = moved, .velocity = .{ -0.8, 1.4, -3 }, .scatter = 1.8, .size = .{ 0.002, 0.012 }, .uneven = 0.9 });
        // Coarse ones outfly the powder, in streaks out of its crest.
        s.app.throwGrains(.{ .kind = 1, .count = @intFromFloat(1500 * frames), .at = from, .along = ahead * splat(0.5), .round = 0.3, .moved = moved, .velocity = V{ 0, 4.8, -3 } - right * splat(2.6), .scatter = 1.3, .size = .{ 0.003, 0.009 }, .uneven = 0.9 });
        s.app.throwGrains(.{ .kind = 1, .count = @intFromFloat(45_000 * (1 + 6 * grows) * frames), .at = from, .along = ahead * splat(0.5), .round = 0.3, .moved = moved, .velocity = V{ 0, 5.5, -4 } - right * splat(2.5), .scatter = 2.2, .size = sizes[1], .uneven = 0.8 });
    }
};

// Towed over a snowed-in lake beside the wall of powder the machine throws up, and into it.
pub fn snowTow(s: *Stage) !void {
    // Behind the wall, right across from the shadow of his camera, which the reel shows as well.
    s.sun(-79.6, 10.4, .{ .cirrus = 0.15, .cirrus_cover = 0.15, .wind_speed = 1.5, .wind_direction = std.math.pi });
    // Two kilometres up and cold: a quarter less air, and hardly any haze.
    s.environment.atmosphere.rayleigh_scattering = .{ 4.4e-6, 10.3e-6, 25e-6 };
    s.environment.atmosphere.mie_scattering = 1e-6;
    s.environment.atmosphere.mie_absorption = 0.4e-6;
    s.environment.ground_albedo = @splat(0.8);
    // Sunlit snow is white to the reel's camera.
    s.environment.grade.white = .{ 0.78, 1, 1.27 };
    // Its blues are deep in the sky alone, and its shade nearly grey.
    s.environment.sky_tint = .{ 2.24, 1.1, 0.44 };
    s.environment.tone_curve = .aces;
    s.environment.grade.saturation = 1.3;
    // Its camera burns out what is bright, and yellow first.
    s.environment.grade.slope = .{ 1.03, 1.03, 0.98 };
    s.environment.grade.power = .{ 1.25, 1.25, 1.14 };
    s.environment.exposure -= 0.9;
    // Snow melted on the camera's glass.
    s.environment.lens.droplets = 0.055;
    s.environment.lens.droplet_blur = 0.022;
    s.environment.lens.droplet_odd = 1;
    s.environment.lens.glare = 0.05;
    // The lake of assets/lake.py, which lies this far east of the range in the survey; and trees as thick on its hills as the survey has it so far south.
    const lake: V = .{ 20000, 0, 0 };
    // Where on it, and which way, the hills stand as they do in the reel: within half a degree all round.
    const spot: Spot = .{ .at = lake + V{ -180, 0, 0 }, .turn = turned(-289, 0, 0) };
    if (try stands(s, spot, lake, &.{ "lake", "lake_far" })) {
        // Thickest on the ridge at the right, the one that is near.
        try forest(s, spot, .{ 550, 0, -100 }, 700, 100_000, .{ "far_juniper_a", "far_juniper_b", "far_juniper_c" }, 4.2, 0.06, 4);
        try forest(s, spot, @splat(0), 1500, 70_000, .{ "far_juniper_a", "far_juniper_b", "far_juniper_c" }, 4.4, 0.06, 4);
    } else {
        var flat = s.shape();
        try flat.ground(0, -40, 900, 240, struct {
            fn at(x: f32, z: f32) f32 {
                return 34 * smooth(140, 420, x * 0.7 - z) * (0.7 + 0.3 * stage.noise(x / 80, z / 80));
            }
        }.at);
        _ = try s.add(kit.snow, flat);
    }
    const keys = try s.a.alloc(stage.Key, 48);
    for (keys, 0..) |*k, i| {
        const f = 3 * @as(f32, @floatFromInt(i)) - 105;
        const x = Tow.side(f);
        const z = -Tow.pace * f;
        k.* = .{ .frame = f, .at = .{ x, spot.height(x, z) + loose + Tow.eye, z }, .yaw = Tow.look(f)[1], .pitch = Tow.look(f)[2], .roll = Tow.look(f)[3] };
    }
    s.keys = keys;
    // As long as his whole way there, so that he never comes from the lake's own snow onto it in the picture.
    const lies: Loose = .{ .spot = spot, .wide = 128, .uneven = 0.0012, .swells = 0.015, .way = Tow.went };
    try lay(s, lies);
    s.snows = true;
    Tow.spot = spot;
    // Crumbs that the machine threw, the more and larger the nearer its way.
    for ([_][]const u8{ "clod_a", "clod_b", "clod_c" }) |name| if (try s.model(name)) |m| try s.app.setFinish(m, 0, all_snow);
    for (0..1400) |n| {
        const i: i32 = @intCast(n);
        const z = -11 + 23 * stage.hash(i, 21);
        const far = stage.hash(i, 23);
        const x = Tow.went(z) + 0.2 + 3 * far * far * far + 0.35 * stage.hash(i, 25);
        const small = 0.5 + 0.5 * stage.hash(i, 27);
        const size = (0.012 + 0.06 * small * small * small) * (1.2 - @abs(far));
        _ = try s.use(([_][]const u8{ "clod_a", "clod_b", "clod_c" })[n % 3], .ground, .{ .position = .{ x, lies.at(x, z) + 0.15 * size, z }, .scale = size, .rotation = turned(180 * far, 90 * small, 0) });
    }
    Tow.last = -std.math.inf(f32);
    s.move = Tow.move;
    // Off: it throws the tube's red on the snow beside it.
    s.bounce = false;
    Tow.tube = if (try s.use("tow_tube", .ground, stage.place.still)) s.parts.items.len - 1 else null;
    Tow.held[0] = if (try s.use("tow_bar", .ground, stage.place.still)) s.parts.items.len - 1 else null;
    if (Tow.sitter == null) Tow.sitter = s.app.addPerson("tuber", 0.06) catch |e| if (e == error.FileNotFound) null else return e;
    if (Tow.sitter) |he| {
        Tow.sits = try s.addAt(he.mesh, stage.place.still);
        s.app.stand(he, .{});
        for (&Tow.helmet) |*h| h.* = if (try s.use("clod_a", .ground, stage.place.still)) s.parts.items.len - 1 else null;
    }
    Tow.puller = if (try s.use("sledge", .ground, stage.place.still)) s.parts.items.len - 1 else null;
    // The machine's driver, seated, all in black, and the track under both.
    var driver = s.shape();
    try driver.box(.{ 0, 0.2, 0.5 }, .{ 0.4, 0.34, 1.5 }, turned(0, 0, 0));
    try driver.tube(&.{ .{ 0, 0.82, 0.6 }, .{ 0, 1.1, 0.52 }, .{ 0, 1.36, 0.4 }, .{ 0, 1.5, 0.36 } }, &.{ 0.2, 0.22, 0.21, 0.09 });
    try driver.ball(.{ 0, 1.66, 0.33 }, .{ 0.12, 0.15, 0.14 });
    for ([_]f32{ -1, 1 }) |d| {
        try driver.tube(&.{ .{ 0.2 * d, 1.36, 0.4 }, .{ 0.36 * d, 1.12, 0.26 }, .{ 0.36 * d, 1.03, 0.02 } }, &.{ 0.1, 0.085, 0.06 });
        try driver.tube(&.{ .{ 0.1 * d, 0.84, 0.55 }, .{ 0.27 * d, 0.76, 0.14 }, .{ 0.29 * d, 0.36, 0.24 } }, &.{ 0.13, 0.1, 0.08 });
    }
    Tow.driver = try s.add(.{ 0.004, 0.0045, 0.006 }, driver);
    // Thicker the farther, or it would be lost.
    var rope = s.shape();
    try rope.tube(&.{ Tow.drawn * splat(Tow.line[0]), Tow.drawn * splat(Tow.line[1]) }, &.{ 0.004, 0.006 });
    Tow.held[1] = try s.add(kit.black, rope);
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
    s.sun(-130, 41, fair);
    if (try alps(s, -959 + 15.8, 2387 - 24, 300)) |_| {
        s.keys = &.{ .{ .at = .{ 0, 5, 0 }, .pitch = -25, .yaw = 2 }, .{ .frame = 71, .at = .{ 0.1, 5, -0.25 }, .pitch = -25, .yaw = 2 } };
        for ([_][]const u8{ "lip", "tower" }) |name| if (try s.model(name)) |m| {
            try s.app.setFinish(m, if (name[0] == 'l') 0 else 1, all_snow);
            _ = try s.use(name, .ground, if (name[0] == 'l') .{ .position = .{ 0, 5, 0 }, .scale = 1, .rotation = turned(-4, 0, 0) } else .{ .position = .{ 3.4, -3.4, -15 }, .scale = 1, .rotation = turned(-20, 0, 0) });
        };
        _ = try wears(s, .night, null, 0);
        // The skis under his right arm, held where a strap ties them.
        const lies = stage.times(turned(76, 1, 0), turned(0, 0, 62));
        for ([_]f32{ 0, 0.022 }) |over| _ = try s.use("ski_wood", .camera, .{ .position = V{ 1.12, -0.24, -0.95 } + bagel.math.rotate(lies, V{ 0, over, 0 }), .scale = 1, .rotation = lies });
        _ = try s.use("night_hand", .camera, .{ .position = .{ 0.98, -0.25, -0.98 }, .scale = 1, .rotation = stage.times(turned(-12, -32, -14), turned(0, -25, 0)) });
        var strap = s.shape();
        var from: V = .{ 0.76, -0.215, -0.985 };
        for (0..12) |k| {
            const drift = 0.004 + 0.0016 * @as(f32, @floatFromInt(k));
            const to = from + V{ -drift, -0.028, 0 };
            try strap.box((from + to) * splat(0.5), .{ 0.024, 0.034, 0.003 }, turned(20, 0, std.math.atan(drift / 0.028) / std.math.rad_per_deg));
            from = to;
        }
        try s.hold(.{ 0.01, 0.75, 0.06 }, strap);
        return;
    }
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

/// Two great boulders a body's width apart at `z`, the snow on them and what has fallen between.
/// Two boulders with a way between them, `far` metres ahead and `right` of where he stands and looks at `t`, and others about.
fn slot(s: *Stage, spot: Spot, t: f32, far: f32, right: f32) !void {
    const e = s.eye(t);
    const ahead = s.upright(e);
    for ([_][4]f32{ .{ -4.55, 0, 3.0, 4 }, .{ 4.5, 0.6, 2.9, 176 }, .{ 1.2, -6.5, 1.5, 20 }, .{ -10.6, 1.5, 1.8, 140 }, .{ 10.8, -1.2, 1.7, 300 } }, 0..) |b, i| {
        const p = e.at + bagel.math.rotate(ahead, .{ b[0] + right, 0, b[1] - far });
        // The two stand as high as he does, whichever way the ground falls.
        const y = @max(spot.height(p[0], p[2]) - 0.5, if (i < 2) e.at[1] - 3.1 else -1000);
        try boulder(s, .{ p[0], y, p[2] }, b[2], stage.times(ahead, turned(b[3], 0, 0)));
    }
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
    if (try alps(s, 1204 + 22.7, -1196 + 32.1, 40)) |spot| {
        const down = [_][3]f32{ .{ 0, 0, 1.7 }, .{ 28, -5, 1.6 }, .{ 46, -10, 1.7 }, .{ 58, -13, 1.2 }, .{ 100, -14.5, 0.9 }, .{ 150, -16, 1.0 }, .{ 226, -16.6, 1.0 } };
        const looks = [_][2]f32{ .{ -8, 6 }, .{ -6, 6 }, .{ -25, 0 }, .{ -70, 0 }, .{ -35, 0 }, .{ -12, 0 }, .{ -12, 0 } };
        const keys = try s.a.alloc(stage.Key, down.len);
        for (keys, down, looks) |*k, d, l| k.* = .{ .frame = d[0], .at = .{ 0, spot.height(0, d[1]) + d[2], d[1] }, .pitch = l[0], .yaw = l[1] };
        s.keys = keys;
        const e = s.eye(200);
        if (try s.use("chute", .ground, .{ .position = e.at, .scale = 1, .rotation = s.upright(e) })) {
            try s.app.setFinish((try s.model("chute")).?, 0, settled(0.12));
            try s.app.setFinish((try s.model("chute")).?, 1, all_snow);
        }
        try firs(s, spot, .young, 160, 0, -60, 40, struct {
            fn at(_: f32, z: f32) bool {
                return z < -34 or z > 18;
            }
        }.at);
        _ = try wears(s, .night, "ski_dark", 15);
        try throws(s, .{ 0, -1.4, -0.7 }, .{ 0, 0.02, -0.17 }, 0.04, 0.028, 480);
        return;
    }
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

/// A white slope low over the ground, `to_right` degrees from -z.
fn whiteSlope(to_right: f32) Stage.Glow {
    const turn = turned(to_right, 5, 0);
    return .{ .at = bagel.math.rotate(turn, .{ 0, 0, -80 }), .size = 48, .turn = turn };
}

// Out of the snow beside a rock with moss on it, and up at the gap he came down.
pub fn rockGully(s: *Stage) !void {
    s.sun(-136, 17, .{ .cloud_cover = 0.3, .cloud_height = 2600, .cloud_thickness = 250 });
    // On a hillside over the basin of assets/lake.py that lies this far east of the range.
    const basin: V = .{ 40000, 0, 0 };
    const above: Spot = .{ .at = .{ basin[0] + 200, (surveyed(basin[0] + 200, -4400) orelse 0) + 4, -4400 }, .turn = turned(-285, 0, 0) };
    const outside = try stands(s, above, basin, &.{ "basin", "basin_far" });
    const spot: ?Spot = if (outside) above else try alps(s, 1204 + 39.4, -1196 + 12.2, 25);
    if (outside) try forest(s, above, bagel.math.rotate(turned(-32, 0, 0), .{ 0, 0, -1750 }), 1450, 45_000, .{ "far_fir_a", "far_fir_b", "far_fir_c" }, 17, 0.7, -std.math.inf(f32));
    if (try s.use("crack", .ground, .{ .position = .{ 0.2, 1.9, 0 }, .scale = 1, .rotation = turned(64.3, -25.5, -8.6) })) {
        // Where the reel's own stood and how it turned, found from what moves how far from one picture to the next, and level by the far skyline.
        s.turns = &.{};
        s.keys = &.{
            .{ .frame = 0, .at = .{ -0.078, 1.661, -1.103 }, .yaw = 7.3, .pitch = -23.7, .roll = -2.1 },
            .{ .frame = 2, .at = .{ -0.005, 1.656, -1.079 }, .yaw = 10.0, .pitch = -22.8, .roll = -2.4 },
            .{ .frame = 4, .at = .{ 0.051, 1.644, -1.075 }, .yaw = 12.5, .pitch = -21.9, .roll = -2.7 },
            .{ .frame = 6, .at = .{ 0.090, 1.618, -1.086 }, .yaw = 15.1, .pitch = -20.9, .roll = -3.0 },
            .{ .frame = 8, .at = .{ 0.090, 1.594, -1.075 }, .yaw = 17.8, .pitch = -19.8, .roll = -3.5 },
            .{ .frame = 10, .at = .{ 0.052, 1.607, -1.025 }, .yaw = 20.6, .pitch = -18.8, .roll = -3.7 },
            .{ .frame = 12, .at = .{ 0.015, 1.662, -0.952 }, .yaw = 23.4, .pitch = -18.4, .roll = -3.3 },
            .{ .frame = 14, .at = .{ -0.015, 1.732, -0.863 }, .yaw = 26.6, .pitch = -17.7, .roll = -3.1 },
            .{ .frame = 16, .at = .{ -0.047, 1.795, -0.769 }, .yaw = 30.0, .pitch = -16.7, .roll = -2.9 },
            .{ .frame = 18, .at = .{ -0.070, 1.839, -0.682 }, .yaw = 34.5, .pitch = -15.3, .roll = -2.4 },
            .{ .frame = 20, .at = .{ -0.018, 1.883, -0.568 }, .yaw = 38.6, .pitch = -14.4, .roll = -1.9 },
            .{ .frame = 22, .at = .{ 0.155, 1.925, -0.370 }, .yaw = 41.2, .pitch = -13.8, .roll = -1.2 },
            .{ .frame = 24, .at = .{ 0.310, 1.935, -0.190 }, .yaw = 45.0, .pitch = -12.2, .roll = -0.2 },
            .{ .frame = 26, .at = .{ 0.406, 1.905, -0.135 }, .yaw = 51.0, .pitch = -10.6, .roll = 0.1 },
            .{ .frame = 28, .at = .{ 0.450, 1.885, -0.110 }, .yaw = 55.0, .pitch = -8.9, .roll = -0.1 },
            .{ .frame = 30, .at = .{ 0.500, 1.862, -0.108 }, .yaw = 57.2, .pitch = -7.6, .roll = -0.4 },
            .{ .frame = 32, .at = .{ 0.512, 1.855, -0.105 }, .yaw = 58.5, .pitch = -6.6, .roll = -0.4 },
            .{ .frame = 36, .at = .{ 0.495, 1.860, -0.080 }, .yaw = 59.2, .pitch = -5.8, .roll = -0.5 },
            .{ .frame = 40, .at = .{ 0.465, 1.858, -0.062 }, .yaw = 59.7, .pitch = -5.0, .roll = -0.7 },
            .{ .frame = 44, .at = .{ 0.457, 1.850, -0.060 }, .yaw = 60.3, .pitch = -4.0, .roll = -0.9 },
            .{ .frame = 48, .at = .{ 0.445, 1.850, -0.058 }, .yaw = 60.7, .pitch = -3.2, .roll = -1.0 },
            .{ .frame = 56, .at = .{ 0.403, 1.860, -0.062 }, .yaw = 61.0, .pitch = -1.3, .roll = -1.0 },
            .{ .frame = 64, .at = .{ 0.308, 1.877, -0.055 }, .yaw = 60.7, .pitch = 1.5, .roll = -0.4 },
            .{ .frame = 72, .at = .{ 0.204, 1.899, -0.004 }, .yaw = 60.0, .pitch = 4.1, .roll = 0.2 },
            .{ .frame = 80, .at = .{ 0.061, 1.920, 0.079 }, .yaw = 59.1, .pitch = 7.4, .roll = 0.9 },
            .{ .frame = 88, .at = .{ -0.006, 1.916, 0.152 }, .yaw = 58.0, .pitch = 10.4, .roll = 1.4 },
            .{ .frame = 96, .at = .{ -0.024, 1.912, 0.182 }, .yaw = 57.3, .pitch = 11.7, .roll = 1.6 },
            .{ .frame = 104, .at = .{ -0.024, 1.912, 0.192 }, .yaw = 56.5, .pitch = 12.3, .roll = 1.8 },
            .{ .frame = 112, .at = .{ -0.020, 1.914, 0.199 }, .yaw = 55.8, .pitch = 12.7, .roll = 2.0 },
            .{ .frame = 120, .at = .{ -0.025, 1.917, 0.207 }, .yaw = 55.3, .pitch = 13.0, .roll = 2.2 },
            .{ .frame = 128, .at = .{ -0.027, 1.918, 0.215 }, .yaw = 55.0, .pitch = 13.2, .roll = 2.2 },
            .{ .frame = 136, .at = .{ -0.027, 1.917, 0.226 }, .yaw = 54.7, .pitch = 13.5, .roll = 2.3 },
            .{ .frame = 142, .at = .{ -0.020, 1.916, 0.229 }, .yaw = 54.4, .pitch = 13.6, .roll = 2.4 },
        };
        s.bounce = true;
        s.app.renderer.gi.ray_detail = 0.003; // it is one mesh with the hill behind it, and rays must not meet the rock and snow before one's eyes as coarse as that
        s.environment.ground_albedo = @splat(0.4); // the basin, half of it woods
        // Clean winter air: a quarter of the haze; and more ozone than there is, or the camera's white balance leaves the sky green at the horizon.
        s.environment.atmosphere.mie_scattering *= 0.25;
        s.environment.atmosphere.mie_absorption *= 0.25;
        s.environment.atmosphere.ozone_absorption *= @splat(1.7);
        // White slopes in the sun, never in the picture, low, and nearly all the light there is: most of it from behind his left shoulder, a third as much from behind the right one, which lights the
        // bank and leaves its flank and the ground at its foot in the shade. Solved from the reel's brightness in 28 places, each light drawn by itself.
        s.environment.sky_light = 0.075;
        const glows = [_]Stage.Glow{ whiteSlope(270), whiteSlope(180) };
        try s.glow(.box, 0, .{ 20_500, 22_000, 23_500 }, glows[0..1]);
        try s.glow(.box, 1, .{ 6_500, 7_000, 7_500 }, glows[1..]);
        // The reel's camera takes snow in the shade for white.
        s.environment.grade = .{ .white = .{ 1.0, 1.15, 1.0 }, .power = @splat(1.6), .saturation = 1.42 };
        s.environment.lens.shutter = 1.0 / 800.0; // so bright is the snow
        s.environment.exposure = 8.9; // most of it lies in the shade, and the camera opens as the bright slope leaves its picture
        s.move = struct {
            /// The reel's camera sets itself anew all the while: frames, stops darker than `exposure`, and how much of `start`'s white balance there still is.
            const settings = [_][3]f32{ .{ 0, 3.55, 1 }, .{ 8, 2.95, 1 }, .{ 16, 2.3, 0.6 }, .{ 24, 2.35, 0.5 }, .{ 28, 2.0, 0.4 }, .{ 32, 1.21, 0.3 }, .{ 36, 0.79, 0.25 }, .{ 40, 0.56, 0.2 }, .{ 48, 0.42, 0.1 }, .{ 60, 0.77, 0 }, .{ 72, 0.98, 0 }, .{ 80, 1.1, 0 }, .{ 88, 1.37, 0 }, .{ 104, 1.75, 0 }, .{ 142, 1.84, 0 } };
            const start: V = .{ 1.09, 1.15, 0.98 };
            fn move(st: *Stage, t: f32) !void {
                var i: usize = 0;
                while (i + 2 < settings.len and t > settings[i + 1][0]) i += 1;
                const a, const b = .{ settings[i], settings[i + 1] };
                const along = std.math.clamp((t - a[0]) / (b[0] - a[0]), 0, 1);
                st.app.environment.exposure = st.environment.exposure + std.math.lerp(a[1], b[1], along);
                st.app.environment.grade.white = std.math.lerp(@as(V, st.environment.grade.white), start, @as(V, @splat(std.math.lerp(a[2], b[2], along))));
            }
        }.move;
        // The bent spruce beside the way, another's crown that leans over it, and two by themselves on the slope below.
        const white: bagel.Finish = .{ .specular = 0.3, .skin = .{ 0.10, 0.11, 0.12 }, .skin_depth = 0.03 };
        if (try s.model("spruce_snow")) |snow| try s.app.setFinish(snow, 0, white);
        for ([_]struct { V, f32, f32 }{ .{ .{ -0.63, 0.3, -4.97 }, 1.2, 20 }, .{ .{ -13.3, -7.0, -17.38 }, 2.15, 77 }, .{ .{ -18.86, -8.5, -35.41 }, 1.2, 140 } }) |tree| for ([_][]const u8{ "spruce_laden", "spruce_snow" }) |part| {
            _ = try s.use(part, .ground, .{ .position = tree[0], .scale = tree[1], .rotation = turned(tree[2], 0, 0) });
        };
        for ([_][]const u8{ "spruce_laden", "spruce_snow" }, [_]f32{ 0.72, 1 }) |part, scale| _ = try s.use(part, .ground, .{ .position = .{ -0.99, 4.24, -4.26 }, .scale = scale, .rotation = turned(43.1, 0, 88.2) }); // smaller, so that its load closes over it
        // Its shape has its materials' own relief: nothing may shift them on it, as their recipes ask for elsewhere, nor roughen the snow once more as snow.slang does.
        const rock = (try s.model("crack")).?;
        for ([_]bagel.Finish{ .{ .specular = 0.15 }, .{ .specular = 0.15 }, white, white, .{ .specular = 0.15 } }, 0..) |f, i| try s.app.setFinish(rock, @intCast(i), f);
        return;
    }
    if (spot) |there| {
        try slot(s, there, 40, 5.4, 0.9);
        return;
    }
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
    s.sun(85, 38, .{ .cloud_cover = 0.22, .cloud_depth = 10, .cloud_height = 1500, .cloud_thickness = 500 });
    if (try alps(s, 1204 - 39.9, -1196 + 47.5, 40)) |spot| {
        try spot.over(s, 14, 10, 1.7, .{ .pitch = -24 }, struct {
            fn at(f: f32) [2]f32 {
                return .{ 0.5 * @sin(f / 17), -0.34 * f };
            }
        }.at);
        const Lane = struct {
            fn young(x: f32, z: f32) bool {
                return @abs(x) > 2.7 + 6 * smooth(18, 40, -z) and spotless(x, z);
            }
            fn tall(x: f32, z: f32) bool {
                return @abs(x) > 5.5 + 5 * smooth(18, 40, -z) and spotless(x, z);
            }
            // None on the way to the pillows.
            fn spotless(x: f32, z: f32) bool {
                return !(x > 22 and x < 54 and z < -36 and z > -84);
            }
        };
        try firs(s, spot, .young, 450, 0, -40, 62, Lane.young);
        try firs(s, spot, .tall, 1700, 0, -45, 66, Lane.tall);
        s.environment.exposure -= 0.4;
        _ = try wears(s, .teal, "ski_dark", 30);
        try throws(s, .{ 0, -1.45, -0.9 }, .{ 0, 0.06, -0.30 }, 0.06, 0.03, 480);
        return;
    }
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
