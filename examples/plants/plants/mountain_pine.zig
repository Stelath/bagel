//! The low pine of high mountains: many stems out of one root that lie outwards and then rise, forked in whorls, and at the end of
//! each twig a brush of long needles that points at the light. Twice as wide as it is high.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.3, 0.6 }, .texels = 1024, .ridge = .{ 0.012, 0.03 }, .deep = 0.0015, .plate = .{ 0.012, 0.018 }, .lift = 0.0012, .furrow = .{ 0.040, 0.032, 0.026 }, .side = .{ 0.105, 0.088, 0.074 }, .crest = .{ 0.175, 0.155, 0.135 }, .algae = 0.03, .lichen = 0.35 }),
    // Needles in pairs, 3 to 4 cm long and over a millimetre wide.
    .needles = plant.Leaf(.{
        .long = 0.12,
        .texels = 1024,
        .wide = 0.35,
        .stalk = 0.03,
        .needles = 40,
        .needle = 0.014,
        .round = 190,
        .swept = .{ 1, 1 },
        .slant = 0.62,
        .curl = 0.2,
        .roll = 0,
        .fold = 0,
        .wave = 0,
        .through = .{ 0.4, 0.4, 0.15 },
        .roughness = 0.45,
        .tones = &.{
            .{ .young = .{ 0.052, 0.098, 0.020 }, .old = .{ 0.072, 0.122, 0.025 }, .vein = .{ 0.17, 0.12, 0.07 } },
            .{ .young = .{ 0.080, 0.132, 0.022 }, .old = .{ 0.110, 0.165, 0.030 }, .vein = .{ 0.20, 0.14, 0.08 } },
        },
    }),
};

/// How many twigs are drawn for all of its.
const kinds = 8;

pub fn make(p: *plant.Plant) !void {
    var drawn: [kinds]u32 = undefined;
    for (&drawn) |*d| d.* = try p.once(0, {}, tufted);
    const stems = 9;
    for (0..stems) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        // The first of them stand, the others lie outwards.
        const lean = 0.25 + 1.3 * @as(f32, @floatFromInt(i)) / stems;
        const long = p.age * p.between(1.1, 2.3);
        const stem = try p.grow(.{ .at = out * plant.splat(0.08) - plant.V{ 0, 0.05, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)), .long = long, .thick = .{ 0.017 * long, 0.005 }, .wander = 0.5, .pull = .{ 0, 0.9, 0 }, .steps = 12 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 7, .from = 0.3, .to = 0.97, .each = 3, .turn = 0.8, .stray = 0.4 })) |b| {
            const limb = try p.grow(.{ .at = b.at, .way = b.lean(p.between(0.8, 1.15)), .long = p.age * p.between(0.35, 0.65) * (1.2 - 0.75 * b.t), .thick = .{ @min(0.010, 0.6 * b.thick), 0.0035 }, .wander = 0.6, .pull = .{ 0, 0.8, 0 }, .steps = 5 });
            try p.wood("bark", limb);
            for (try p.along(limb, .{ .count = 3, .from = 0.45, .each = 2, .stray = 0.4 })) |s|
                try p.put(drawn[p.random.uintLessThan(u32, kinds)], s.at, s.lean(if (s.t == 1) 0.35 else p.between(0.6, 0.9)) + plant.up * plant.splat(0.35), plant.up + p.stray(0.4), p.between(0.85, 1.15));
        }
    }
}

/// Along x: a twig bare at its foot, then the needles of its last years, and at its end the shoots of the newest round its bud.
fn tufted(p: *plant.Plant, _: void) anyerror!void {
    const long = 0.2;
    const twig = try p.grow(.{ .long = long, .way = .{ 1, 0, 0 }, .thick = .{ 0.0036, 0.0026 }, .wander = 0.5, .pull = .{ 0, 0.5, 0 }, .steps = 5 });
    try p.wood("bark", twig);
    for ([_]f32{ 0.3, 0.68 }) |t| try p.leaf("needles", twig.at(t), twig.way(t), plant.up + p.stray(0.3), 0.4 * long);
    try p.leaf("needles", twig.at(1), twig.way(1), plant.up + p.stray(0.3), p.between(0.09, 0.13));
    for (try p.along(twig, .{ .count = 1, .from = 0.95, .to = 0.95, .each = 3, .stray = 0.3 })) |s|
        if (p.random.float(f32) < 0.8) try p.leaf("needles", s.at, s.lean(p.between(0.6, 0.85)), plant.up + p.stray(0.3), p.between(0.06, 0.10));
}
