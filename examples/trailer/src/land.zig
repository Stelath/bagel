//! Shots on dirt, roads and trails, and in towns.
const std = @import("std");
const bagel = @import("bagel");
const kit = @import("kit.zig");
const stage = @import("stage.zig");
const math = bagel.math;
const trail = @import("trail.zig");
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
    s.sun(40, 35, .{ .cloud_cover = 1, .cloud_depth = 16, .fog_density = 0.004, .fog_falloff = 80, .fog_tint = .{ 0.95, 1, 1.05 }, .fog_shadow_range = 60, .wetness = 0.5, .snow = 0.008, .wind_speed = 1 });
    // The wood's own light, not that over it: the sky between the crowns goes white.
    s.environment.exposure -= 3.0;
    s.environment.lens.shutter = 1.0 / 100.0; // darker under the trees than the exposure says, for the grade lifts it
    s.environment.lens.glare = 0.06; // wet glass under a white sky
    s.environment.lens.softness = 0.9;
    s.environment.lens.corner_softness = 2.2;
    s.environment.grade.saturation = 0.86;
    s.environment.grade.slope = .{ 1.22, 1.3, 1.36 };
    s.environment.grade.offset = .{ -0.123, -0.121, -0.129 };
    s.environment.grade.power = @splat(1.12);
    try ride(s, trail.height, trail.aside, 8, 0.146, 1.5, -38.4);
    inline for (0..trail.stretches + 1) |i| _ = try s.addAt((try s.detail(std.fmt.comptimePrint("trail_floor_{d}", .{i}), 0)).?, stage.place.still);

    // First what one walks round, over all that is seen of the wood, then what grows about its feet beside the trail.
    var kinds = [_]bagel.Settler{
        .{ .tries = 0.012, .grows = Wood.stands, .apart = 6, .foot = 0.4, .crown = 2, .shade = 0.3 },
        .{ .by_hand = &.{Wood.marked}, .tries = 0.1, .grows = Wood.stands, .apart = 1.9, .foot = 0.25, .crown = 1.6, .shade = 0.3, .scale = .{ 0.85, 1.1 } },
        .{ .by_hand = &.{on(-2.9, -1.9, 40, 2.5)}, .tries = 0.1, .grows = Wood.stands, .apart = 1.9, .foot = 0.25, .crown = 1.6, .shade = 0.3, .scale = .{ 0.85, 1.1 } },
        .{ .tries = 0.12, .grows = Wood.squeezed, .apart = 0.9, .foot = 0.1, .scale = .{ 0.7, 1.2 } },
        .{ .tries = 0.035, .grows = Wood.outer, .apart = 2.6, .foot = 0.4, .crown = 2.4, .shade = 0.5, .scale = .{ 0.5, 1.1 } },
        .{ .tries = 0.2, .grows = Wood.young, .apart = 1.3, .foot = 0.3, .crown = 1.2, .shade = 0.4, .scale = .{ 0.6, 1.1 } },
        .{ .tries = 0.006, .grows = Wood.stands, .apart = 5, .foot = 0.3 },
        .{ .tries = 0.012, .grows = Wood.stands, .apart = 4, .foot = 0.35 },
        .{ .by_hand = &.{ on(-1.35, -21.5, 25, 0.35), on(-1.7, -23.6, 70, 0.3) }, .tries = 0.03, .grows = Wood.fell, .apart = 3, .foot = 0.2, .lies = true, .sink = 0.03, .scale = .{ 0.3, 0.6 } },
        .{ .by_hand = &.{ on(-2.75, -12.7, 24, 0.8), leant(-3.25, -12.2, 70, 14, 0.7), on(-3.2, -10.9, 10, 0.6) }, .tries = 0, .foot = 0.3, .lies = true },
        .{ .by_hand = &.{ leant(-2.5, -12.2, 38, 6, 1), leant(-2.85, -12.35, 52, -20, 0.9), leant(-2.6, -12.65, 12, 24, 0.8), leant(-3.0, -11.95, 95, -12, 0.75), leant(-2.2, -12.9, 120, 9, 0.6), leant(-3.05, -11.1, 150, 18, 0.7), leant(-1.2, -16.6, 100, 10, 0.6) }, .tries = 0, .foot = 0.3, .lies = true },
        .{ .tries = 0.7, .grows = Wood.brush, .apart = 0.7, .foot = 0.1, .crown = 1.4, .shade = 0.15, .clump = 6, .scale = .{ 0.9, 1.4 } },
        .{ .tries = 0.7, .grows = Wood.brush, .apart = 0.5, .foot = 0.1, .crown = 1, .shade = 0.1, .clump = 6, .scale = .{ 1, 1.7 } },
        .{ .tries = 1.4, .grows = Wood.scrub, .apart = 0.45, .foot = 0.1, .crown = 0.5, .shade = 0.1, .clump = 5, .scale = .{ 0.7, 1.3 } },
        .{ .tries = 0.5, .grows = Wood.fallen, .apart = 0.8, .foot = 0.1, .crown = 1, .shade = 0.1, .lies = true, .scale = .{ 0.8, 1.3 } },
        .{ .tries = 0.5, .grows = Wood.fallen, .apart = 0.9, .foot = 0.1, .crown = 1, .shade = 0.1, .lies = true, .scale = .{ 0.8, 1.3 } },
    };
    const large = [_]Wood.Mesh{ .{ "pole_old", null, 1 }, .{ "pole", null, 1 }, .{ "pole_other", null, 1 }, .{ "pole_thin", null, 1 }, .{ "spruce", null, 1 }, .{ "spruce_trail", null, 1 }, .{ "snag", null, 0 }, .{ "stump", null, 0 }, .{ "log", null, 0 }, .{ "cut_log", null, 0 }, .{ "split_log", null, 0 }, .{ "brush", 5, 3 }, .{ "brush_other", 5, 3 }, .{ "brush_low", 5, 3 }, .{ "windfall", 4, 0 }, .{ "windfall_other", 4, 0 } };
    const found = try bagel.settle(s.a, .{ -36, trail.end + 2 }, .{ 34, trail.begin - 1 }, {}, Wood.height, &kinds, 20);
    try Wood.put(s, &large, found);
    for (&kinds, found) |*k, those| {
        k.tries = 0;
        k.by_hand = those;
    }
    const low = [_]bagel.Settler{
        .{ .tries = 28, .grows = Wood.green, .clump = 1.3, .scale = .{ 0.3, 0.65 } },
        .{ .tries = 0.35, .grows = Wood.pale, .clump = 1.4, .scale = .{ 0.4, 1.2 } },
        .{ .tries = 1, .grows = Wood.pale, .clump = 1.7, .scale = .{ 0.4, 1 } },
        .{ .tries = 6.5, .grows = Wood.sticks, .lies = true },
        .{ .tries = 14, .grows = Wood.litter, .lies = true, .clump = 1.2, .scale = .{ 0.55, 0.9 } },
        .{ .tries = 36, .grows = Wood.edge, .lies = true, .sink = -0.01, .clump = 0.7, .scale = .{ 0.3, 0.55 } },
        .{ .tries = 1.2, .grows = Wood.crumbs, .lies = true, .clump = 0.8 },
        // And up on the green, whose leaves hold it.
        .{ .tries = 2.4, .grows = Wood.green, .lies = true, .sink = -0.02 },
        .{ .tries = 3, .grows = Wood.blades, .clump = 1.7, .scale = .{ 0.25, 0.5 } },
        .{ .tries = 1, .grows = Wood.green, .clump = 2.6, .scale = .{ 0.5, 0.9 } },
        .{ .tries = 4, .grows = Wood.straw, .clump = 2, .scale = .{ 0.4, 0.9 } },
    };
    const lowest = try bagel.settle(s.a, .{ -9, trail.end + 2 }, .{ 11, trail.begin - 1 }, {}, Wood.height, &(kinds ++ low), 21);
    try Wood.put(s, &.{ .{ "archangel", 6, 3 }, .{ "archangel_pale", 6, 3 }, .{ "archangel_fading", 6, 3 }, .{ "sticks", 6, 0 }, .{ "litter", 8, 0 }, .{ "litter", 8, 0 }, .{ "crumbs", 8, 0 }, .{ "crumbs", 8, 0 }, .{ "grass", 6, 3 }, .{ "ground_ivy", 6, 1 }, .{ "grass_dead", 6, 2 } }, lowest[kinds.len..]);
    var mark = s.shape();
    for ([_]f32{ 1.5, 1.6 }) |up| for (0..6) |i| {
        const turn = turned(14 * (@as(f32, @floatFromInt(i)) - 2.5), 0, 0);
        try mark.box(@as(V, Wood.marked.position) + V{ 0, up, 0 } + math.rotate(turn, V{ 0, 0, 0.16 }), .{ 0.05, 0.05, 0.08 }, turn);
    };
    _ = try s.add(.{ 0.28, 0.29, 0.27 }, mark);
    s.move = snowing;
}

/// Soft hail and small flakes, falling.
pub const flakes: bagel.GrainKind = .{ .count = 30_000, .colour = .{ 0.8, 0.82, 0.86 }, .density = 25, .forward = 0.2, .bounce = 0, .flies = 1.4, .lies = 0 };

/// Keeps as many in the air to either side ahead, for those right before the lens would be bars; at a cut, all at once.
fn snowing(s: *Stage, t: f32) !void {
    const State = struct {
        var last: f32 = -1000;
    };
    const gone = t - State.last;
    State.last = t;
    const share = if (gone < 0 or gone > 3) 1 else @min(s.app.frame_seconds, 0.05) / flakes.flies;
    const e = s.eye(t);
    for ([_]f32{ -4.5, 4.5 }) |side| s.app.throwGrains(.{ .kind = @import("snow.zig").grains.len + @import("sea.zig").spray.len + @import("craft.zig").flecks.len, .count = @intFromFloat(@round(3500 * share)), .at = e.at + V{ side, 1, -7.5 }, .round = 4.2, .velocity = .{ 0, -1.4, 0 }, .scatter = 0.9, .size = .{ 0.002, 0.0055 }, .uneven = 0 });
}

/// Something of the trail's wood put there by hand, `turn` degrees round.
fn on(x: f32, z: f32, turn: f32, scale: f32) bagel.Instance {
    return .{ .position = .{ x, trail.height(x, z), z }, .scale = scale, .rotation = turned(turn, 0, 0) };
}

/// The same, rolled over by `roll` degrees and as far up as that lifts it.
fn leant(x: f32, z: f32, turn: f32, roll: f32, scale: f32) bagel.Instance {
    var it = on(x, z, turn, scale);
    it.rotation = turned(turn, roll, 0);
    it.position[1] += 0.004 * @abs(roll) * scale;
    return it;
}

/// What grows where beside the dog's trail.
const Wood = struct {
    /// The one with a hikers' mark on it.
    const marked = on(1.0, -11.8, 0, 1.4);
    /// Its name, the pixels under which it is left out if it is small, and how far it bends in the wind.
    const Mesh = struct { []const u8, ?f32, f32 };

    fn put(s: *Stage, meshes: []const Mesh, found: []const []const bagel.Instance) !void {
        for (meshes, found) |m, those| {
            const mesh = (if (m[1]) |px| try s.detail(m[0], px) else try s.model(m[0])).?;
            if (m[2] > 0) s.app.setWind(mesh, .{ .bend = m[2], .branch = 1 }, .{ .bend = m[2], .branch = 1, .flutter = 1 });
            for (those) |at| _ = try s.addAt(mesh, at);
        }
    }

    fn height(_: void, x: f32, z: f32) f32 {
        return trail.top(x, z);
    }

    fn stands(s: bagel.Site) f32 {
        return @max(smooth(2.9, 3.6, trail.off(s.x, s.z)), across(s)) * smooth(0.6, 1.4, s.clear) * belt(s);
    }
    /// Far off the wood closes over the trail.
    fn across(s: bagel.Site) f32 {
        return smooth(-40, -46, s.z);
    }
    /// The wood is a belt along the dam, thinning out, with the sky behind its crowns.
    fn belt(s: bagel.Site) f32 {
        return if (s.x < 0) (0.6 + 0.4 * smooth(13, 7, -s.x)) * smooth(28, 22, -s.x) else smooth(14, 9, s.x);
    }
    /// Young ones, their boughs hanging with the wet: in the light where it ends on the left, too low to hide more of the sky than
    /// what is between the stems, and on the right between the first of them.
    fn young(s: bagel.Site) f32 {
        return (if (s.x < 0) smooth(17, 24, -s.x) else smooth(4.2, 5.5, s.x) * smooth(14, 10, s.x)) * smooth(0.4, 1, s.clear);
    }
    /// Where light comes in from the side they keep their boughs down to the ground, and far off they shut out the sky.
    fn outer(s: bagel.Site) f32 {
        return @max(across(s), if (s.x < 0) 0.25 * smooth(9, 12, -s.x) * smooth(20, 16, -s.x) else smooth(4.5, 6.5, s.x) * smooth(18, 15, s.x)) * smooth(0.5, 1.2, s.clear);
    }
    /// The thin ones are those that got too little light.
    fn squeezed(s: bagel.Site) f32 {
        return smooth(2.1, 2.6, trail.off(s.x, s.z)) * smooth(0.2, 0.6, s.clear) * (0.25 + 0.75 * smooth(0.95, 0.6, s.light)) * belt(s);
    }
    fn fell(s: bagel.Site) f32 {
        return smooth(2.4, 3.2, trail.off(s.x, s.z)) * smooth(0.5, 1.2, s.clear);
    }
    /// A tangle to the right; on the left here and there, and thick where the trees end.
    fn brush(s: bagel.Site) f32 {
        return (if (s.x > 0) 0.4 * smooth(2.8, 3.8, s.x) else 0.12 * smooth(4.5, 6, -s.x) + 0.6 * smooth(9, 12, -s.x)) * smooth(-1, -0.1, s.patch);
    }
    /// Dead boughs, in a tangle under those to the right.
    fn fallen(s: bagel.Site) f32 {
        return (if (s.x > 0) smooth(2.8, 3.8, s.x) * smooth(9, 7, s.x) else 0.25 * smooth(3.4, 5, -s.x)) * smooth(-1, 0.2, s.patch);
    }
    /// Knee-high, bare stems, where the green ends.
    fn scrub(s: bagel.Site) f32 {
        return if (s.x > 0) smooth(2.5, 3.1, s.x) else smooth(2.7, 3.8, -s.x);
    }
    /// The carpet on either side, thin at the trail, frayed where the brown begins.
    fn green(s: bagel.Site) f32 {
        const d = trail.off(s.x, s.z);
        // Where the ride begins the left is brown yet, and about the marked tree and beyond there is little of it.
        const from: f32 = (if (s.x < 0) 1.2 * smooth(-4.5, -1.5, s.z) - 1.2 else -1.5) + 0.9 * smooth(-9.5, -12.5, s.z);
        return smooth(0.6, 0.95, d) * smooth(4.2, 2.8, d - 0.7 * s.patch) * smooth(from, from + 0.8, s.patch);
    }
    /// Little of it on the left.
    fn blades(s: bagel.Site) f32 {
        return green(s) * (if (s.x < 0) @as(f32, 0.3) else 1);
    }
    fn pale(s: bagel.Site) f32 {
        return green(s) * smooth(0.45, 0.7, s.patch);
    }
    fn sticks(s: bagel.Site) f32 {
        return smooth(1.2, 2, trail.off(s.x, s.z)) * (0.3 + 0.7 * smooth(1.2, 0.3, s.clear)) * (if (s.x < 0) @as(f32, 1) else 0.6);
    }
    /// Thinning out where the ground's own picture will do.
    fn litter(s: bagel.Site) f32 {
        const d = trail.off(s.x, s.z);
        return (0.75 + 0.25 * s.patch - 0.65 * green(s)) * (if (s.x < 0) @as(f32, 1) else 0.65) * smooth(9, 5, d) * (0.04 + 0.96 * smooth(0.65, 1.1, d));
    }
    /// Small and torn beside the trodden earth, where feet and the wind sweep it.
    fn edge(s: bagel.Site) f32 {
        const d = trail.off(s.x, s.z);
        return smooth(0.6, 1, d) * smooth(3, 1.8, d) * (0.65 + 0.35 * s.patch) * (1 - 0.95 * green(s));
    }
    /// Where people walk, and down to the left where the wind has it.
    fn crumbs(s: bagel.Site) f32 {
        const d = trail.off(s.x, s.z);
        return smooth(if (s.x < 0) 6 else 2.4, 0.9, d) * (0.8 + 0.4 * s.patch);
    }
    /// Last year's grass, where the green ends and under the brush.
    fn straw(s: bagel.Site) f32 {
        const d = trail.off(s.x, s.z);
        return (if (s.x > 0) smooth(2.2, 3.6, d) else 0.4 * smooth(2.4, 4, d)) * smooth(-0.5, 0.5, s.patch) + 0.3 * green(s);
    }
};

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
