//! A spruce with room about it: whorls of boughs that dip and rise again, down to the ground, hung with needled shoots.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{
        .size = .{ 0.8, 1.6 },
        .ridge = .{ 0.05, 0.09 },
        .deep = 0.003,
        .plate = .{ 0.022, 0.028 },
        .furrow = .{ 0.035, 0.022, 0.015 },
        .side = .{ 0.095, 0.062, 0.043 },
        .crest = .{ 0.145, 0.112, 0.088 },
        .algae = 0.2,
        .lichen = 0.45,
    }),
    .shoot = Shoot(40),
};

/// A shoot of so many needles, 18 mm long: of 120 or more each is as wide as a real one, of fewer wider.
pub fn Shoot(comptime needles: u32) type {
    return plant.Leaf(.{
        .long = 0.16,
        .texels = 1024,
        .wide = 0.19,
        .foot = 0.3,
        .tip = 0.35,
        .stalk = 0.03,
        .needles = 58,
        .needle = 0.009 * @max(1.0, 120.0 / @as(comptime_float, needles)),
        .round = needles,
        .slant = 0.9,
        .curl = 0.25,
        .roll = 0,
        .fold = 0,
        .wave = 0,
        .tones = &.{
            .{ .young = .{ 0.018, 0.045, 0.014 }, .old = .{ 0.032, 0.066, 0.018 }, .vein = .{ 0.12, 0.07, 0.035 } },
            .{ .young = .{ 0.024, 0.056, 0.018 }, .old = .{ 0.045, 0.085, 0.022 }, .vein = .{ 0.13, 0.08, 0.04 } },
        },
    });
}

/// Metres high, the lowest boughs' length, how many whorls of them, and how far a load of snow bends them, 1 to the ground.
const Shape = struct { high: f32 = 15, wide: f32 = 3.1, whorls: u32 = 38, load: f32 = 0 };

pub fn make(p: *plant.Plant) !void {
    try grown(p, .{});
}

pub fn grown(p: *plant.Plant, shape: Shape) !void {
    const small = shape.high / 15;
    const trunk = try p.grow(.{ .at = .{ 0, -0.3, 0 }, .long = shape.high, .thick = .{ 0.19 * small, 0.012 * @sqrt(small) }, .wander = 0.05, .pull = .{ 0, 0.5, 0 }, .steps = 24, .gnarl = 0.04, .foot = .{ .reach = 0.8, .high = 0.35 } });
    try p.wood("bark", trunk);
    for (try p.along(trunk, .{ .count = shape.whorls, .from = 0.05, .to = 0.985, .each = 5, .turn = 0.6 })) |b| {
        const long = shape.wide * @sqrt(1 - b.t) * (1.15 - 0.5 * b.t) * p.between(0.7, 1.1) + 0.12;
        const low = 1 - b.t;
        const bough = try p.grow(.{ .at = b.at, .way = b.lean(1.05 + 0.75 * low), .long = long, .thick = .{ 0.006 + 0.0075 * long, 0.003 }, .wander = 0.18, .pull = .{ 0, (0.25 + 0.55 * low) * (1 - shape.load) - 1.1 * shape.load, 0 }, .steps = 8, .on = &trunk });
        try p.wood("bark", bough);
        const pairs: u32 = @intFromFloat(@max(3, long / 0.078));
        try needled(p, bough, 0.6);
        for (try p.along(bough, .{ .count = pairs, .from = @min(0.3, 0.5 / long), .each = 2, .turn = 0, .start = 0 })) |t| {
            // They hang, the more the longer they are.
            const reach = @min(0.16 + 0.55 * long * (1 - t.t) * 0.45, 0.75) * p.between(0.75, 1.15);
            const twig = try p.grow(.{ .at = t.at, .way = t.lean(0.95), .long = reach, .thick = .{ 0.0032, 0.0014 }, .pull = .{ 0, -0.7 * low, 0 }, .steps = 3 });
            try p.wood("bark", twig);
            try needled(p, twig, 0.1);
            const shoots: u32 = @intFromFloat(@max(2, reach / 0.043));
            for (try p.along(twig, .{ .count = shoots, .from = 0.12, .turn = 3.14, .start = 0, .stray = 0.5 })) |s| {
                const way = s.lean(if (s.t == 1) 0 else 0.75);
                try p.leaf("shoot", s.at, way, plant.up + p.stray(0.3), p.between(0.13, 0.19));
            }
        }
    }
}

/// Needles on the wood itself, which keeps them for some years: shoots one behind the other from `from` on.
fn needled(p: *plant.Plant, a: plant.Axis, from: f32) !void {
    const count: u32 = @intFromFloat(@max(1, a.long() * (1 - from) / 0.14));
    for (0..count) |i| {
        const t = from + (1 - from) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(count));
        try p.leaf("shoot", a.at(t), a.way(t), plant.up + p.stray(0.3), 0.16);
    }
}
