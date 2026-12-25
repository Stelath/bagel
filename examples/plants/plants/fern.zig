//! A wood fern: a shuttlecock of fronds, each a rib with leaflets in two ranks, cut nearly to their own ribs.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .stem = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.005, 0.05 }, .deep = 0.0003, .plate = .{ 0.004, 0.012 }, .lift = 0.0002, .furrow = .{ 0.05, 0.045, 0.012 }, .side = .{ 0.10, 0.11, 0.025 }, .crest = .{ 0.13, 0.15, 0.04 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{
        .long = 0.12,
        .texels = 1024,
        .wide = 0.26,
        .widest = 0.25,
        .foot = 0.4,
        .tip = 0.75,
        .stalk = 0.01,
        .lobes = 15,
        .cut = 0.86,
        .slant = 1.15,
        .curl = 0.35,
        .roll = -0.15,
        .fold = 0.12,
        .rows = 3,
        .tones = &.{ .{ .young = .{ 0.050, 0.110, 0.014 }, .old = .{ 0.080, 0.155, 0.020 }, .vein = .{ 0.11, 0.17, 0.04 } }, .{ .young = .{ 0.038, 0.090, 0.013 }, .old = .{ 0.062, 0.125, 0.018 }, .vein = .{ 0.10, 0.15, 0.04 } } },
    }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..11) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        // The youngest stand up in the middle.
        const age = @as(f32, @floatFromInt(11 - i)) / 11;
        const lean = 0.2 + 0.75 * age;
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const frond = try p.grow(.{ .at = out * plant.splat(0.025) - plant.V{ 0, 0.02, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)), .long = p.between(0.6, 0.8), .thick = .{ 0.0035, 0.0007 }, .wander = 0.1, .pull = out * plant.splat(0.7) - plant.V{ 0, 0.5 + 0.4 * age, 0 }, .steps = 10 });
        try p.wood("stem", frond);
        for (try p.along(frond, .{ .count = 26, .from = 0.2, .each = 2, .turn = 0, .start = 0, .stray = 0.05 })) |l| {
            // Longest a third of the way up.
            const q = (l.t - 0.2) / 0.8;
            const long = 0.155 * std.math.pow(f32, @min(q / 0.3, 1), 0.5) * std.math.pow(f32, @max(1 - q, 0), 0.8) + 0.012;
            const face = plant.cross(l.way, l.out) * plant.splat(if (plant.cross(l.way, l.out)[1] < 0) -1 else 1);
            try p.leaf("leaf", l.at, l.lean(1.3 - 0.35 * q), face + p.stray(0.08), long * p.between(0.92, 1.05));
        }
    }
}
