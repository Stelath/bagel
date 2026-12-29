//! A wood fern: a shuttlecock of fronds, each a rib with leaflets in two ranks, cut nearly to their own ribs. `-Dwilt` turns
//! them from the oldest inwards: at 0.3 the outer ones are yellow and brown and hang, at 1 all are dead.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .stem = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.005, 0.05 }, .deep = 0.0003, .plate = .{ 0.004, 0.012 }, .lift = 0.0002, .furrow = .{ 0.05, 0.045, 0.012 }, .side = .{ 0.10, 0.11, 0.025 }, .crest = .{ 0.13, 0.15, 0.04 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{
        .long = 0.12,
        .texels = 1024,
        .wide = 0.18,
        .widest = 0.25,
        .foot = 0.4,
        .tip = 0.75,
        .stalk = 0.01,
        .lobes = 20,
        .cut = 0.86,
        .slant = 1.15,
        .curl = 0.35,
        .roll = -0.15,
        .fold = 0.12,
        .rows = 3,
        .tones = &.{ .{ .young = .{ 0.036, 0.090, 0.018 }, .old = .{ 0.060, 0.128, 0.024 }, .vein = .{ 0.09, 0.15, 0.04 } }, .{ .young = .{ 0.028, 0.074, 0.017 }, .old = .{ 0.047, 0.104, 0.022 }, .vein = .{ 0.08, 0.13, 0.04 }, .edge = .{ 0.15, 0.08, 0.03 }, .dry = 0.03 } },
        .fading = &.{
            .{ .young = .{ 0.17, 0.20, 0.022 }, .old = .{ 0.28, 0.26, 0.030 }, .vein = .{ 0.20, 0.20, 0.04 }, .edge = .{ 0.18, 0.10, 0.03 }, .dry = 0.02 },
            .{ .young = .{ 0.26, 0.17, 0.035 }, .old = .{ 0.33, 0.21, 0.050 }, .vein = .{ 0.20, 0.13, 0.04 }, .edge = .{ 0.13, 0.07, 0.025 }, .dry = 0.04, .spots = 0.4 },
            .{ .young = .{ 0.066, 0.040, 0.022 }, .old = .{ 0.102, 0.064, 0.036 }, .vein = .{ 0.06, 0.038, 0.024 }, .edge = .{ 0.06, 0.034, 0.018 }, .dry = 0.05, .spots = 0.5 },
        },
    }),
};

const fronds = 18;

pub fn make(p: *plant.Plant) !void {
    const wilt = p.wilt;
    for (0..fronds) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        // The youngest stand up in the middle, the oldest die first.
        const age = @as(f32, @floatFromInt(fronds - i)) / fronds;
        p.wilt = std.math.clamp(2 * wilt - 1 + age, 0, 1);
        const lean = 0.15 + 0.7 * age + 0.6 * p.wilt * p.wilt;
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const frond = try p.grow(.{ .at = out * plant.splat(0.025) - plant.V{ 0, 0.02, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)), .long = p.between(0.7, 0.95) * p.age, .thick = .{ 0.0035, 0.0007 }, .wander = 0.1, .pull = out * plant.splat(0.5) - plant.V{ 0, 0.8 + 0.4 * age + 0.8 * p.wilt * p.wilt, 0 }, .steps = 10 });
        // What has withered comes to lie on the ground.
        if (p.wilt > 0) for (frond.points[1..]) |*q| {
            q.*[1] = @max(q.*[1], 0.015);
        };
        try p.wood("stem", frond);
        for (try p.along(frond, .{ .count = 34, .from = 0.2, .each = 2, .turn = 0, .start = 0, .stray = 0.05 })) |l| {
            // Longest a third of the way up.
            const q = (l.t - 0.2) / 0.8;
            const long = 0.12 * std.math.pow(f32, @min(q / 0.3, 1), 0.5) * std.math.pow(f32, @max(1 - q, 0), 0.8) + 0.012;
            const face = plant.cross(l.way, l.out) * plant.splat(if (plant.cross(l.way, l.out)[1] < 0) -1 else 1);
            try p.leaf("leaf", l.at, l.lean(1.3 - 0.35 * q), face + p.stray(0.08), long * p.age * p.between(0.92, 1.05));
        }
    }
}
