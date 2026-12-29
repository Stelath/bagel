//! A bush of the dry coast: many stems from one root, a dense dome of small stiff leaves.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.4, 0.8 }, .texels = 1024, .ridge = .{ 0.012, 0.08 }, .deep = 0.002, .plate = .{ 0.01, 0.03 }, .lift = 0.0012, .furrow = .{ 0.05, 0.035, 0.024 }, .side = .{ 0.13, 0.095, 0.065 }, .crest = .{ 0.21, 0.17, 0.125 }, .algae = 0, .lichen = 0.2 }),
    .leaf = plant.Leaf(.{
        .long = 0.03,
        .texels = 1024,
        .wide = 0.52,
        .widest = 0.66,
        .foot = 1.1,
        .tip = 0.55,
        .stalk = 0.06,
        .teeth = 3,
        .bite = 0.12,
        .veins = 3,
        .slant = 0.6,
        .curl = 0.15,
        .roll = -0.1,
        .rows = 1,
        .across = 1,
        .roughness = 0.6,
        .tones = &.{
            .{ .young = .{ 0.060, 0.092, 0.024 }, .old = .{ 0.090, 0.125, 0.034 }, .vein = .{ 0.16, 0.18, 0.07 } },
            .{ .young = .{ 0.045, 0.074, 0.020 }, .old = .{ 0.070, 0.100, 0.030 }, .vein = .{ 0.13, 0.15, 0.06 } },
            .{ .young = .{ 0.085, 0.110, 0.028 }, .old = .{ 0.130, 0.145, 0.040 }, .vein = .{ 0.19, 0.19, 0.08 }, .dry = 0.03, .spots = 0.3 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    try grown(p, 13);
}

/// With so many leaves to a twig.
pub fn grown(p: *plant.Plant, leaves: u32) !void {
    for (0..18) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const lean = 0.18 + 0.95 * @sqrt(@as(f32, @floatFromInt(i)) / 18);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const stem = try p.grow(.{ .at = out * plant.splat(0.05) - plant.V{ 0, 0.06, 0 }, .way = out * plant.splat(@sin(lean)) + plant.up * plant.splat(@cos(lean)), .long = p.between(1.0, 1.35), .thick = .{ 0.016, 0.004 }, .wander = 0.45, .pull = .{ 0, 0.5, 0 }, .steps = 8, .gnarl = 0.08 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 14, .from = 0.25 })) |b| {
            const branch = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else 0.75), .long = p.between(0.25, 0.42) * (1.2 - 0.4 * b.t), .thick = .{ 0.0045, 0.002 }, .wander = 0.4, .pull = .{ 0, 0.6, 0 }, .steps = 4 });
            try p.wood("bark", branch);
            for (try p.along(branch, .{ .count = 11, .from = 0.15 })) |t| {
                const twig = try p.grow(.{ .at = t.at, .way = t.lean(0.7), .long = p.between(0.07, 0.15), .thick = .{ 0.0014, 0.0008 }, .pull = .{ 0, 0.5, 0 }, .steps = 2 });
                try p.wood("bark", twig);
                for (try p.along(twig, .{ .count = leaves, .from = 0.1 })) |l|
                    try p.leaf("leaf", l.at, l.lean(0.85), l.way + plant.up + p.stray(0.3), p.between(0.020, 0.036));
            }
        }
    }
}
