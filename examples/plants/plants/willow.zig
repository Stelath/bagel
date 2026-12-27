//! A purple willow: a loose bush of thin rods that go up from one stool, with narrow leaves, blue-green above and paler below.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.2, 0.4 }, .texels = 512, .ridge = .{ 0.02, 0.1 }, .deep = 0.0003, .plate = .{ 0.015, 0.05 }, .lift = 0.0001, .furrow = .{ 0.090, 0.080, 0.062 }, .side = .{ 0.115, 0.102, 0.078 }, .crest = .{ 0.140, 0.125, 0.096 }, .algae = 0.3, .lichen = 0.3, .pores = 0.2 }),
    .leaf = plant.Leaf(.{
        // Blades of 38 to 76 mm by 3 to 9 on stalks of 6 (Trees and Shrubs Online, Salix purpurea).
        .long = 0.07,
        .texels = 1024,
        .wide = 0.13,
        .widest = 0.62,
        .foot = 0.9,
        .tip = 0.8,
        .stalk = 0.09,
        .veins = 9,
        .slant = 0.6,
        .fold = 0.1,
        .curl = 0.25,
        .rows = 3,
        .roughness = 0.5,
        .under = .{ 1.8, 1.7, 2.2, 1.4 },
        .tones = &.{
            .{ .young = .{ 0.078, 0.120, 0.054 }, .old = .{ 0.084, 0.126, 0.055 }, .vein = .{ 0.090, 0.120, 0.060 } },
            .{ .young = .{ 0.068, 0.108, 0.051 }, .old = .{ 0.073, 0.113, 0.052 }, .vein = .{ 0.082, 0.110, 0.056 } },
            .{ .young = .{ 0.098, 0.136, 0.054 }, .old = .{ 0.105, 0.141, 0.055 }, .vein = .{ 0.105, 0.128, 0.060 } },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    const stems: u32 = @intFromFloat(10 + 14 * @min(p.age, 1));
    for (0..stems) |i| {
        // The outer ones lean out furthest and are the shortest.
        const outward = @sqrt((@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(stems)));
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const long = 3.4 * p.age * (1.05 - 0.4 * outward) * p.between(0.8, 1.1);
        const stem = try p.grow(.{ .at = out * plant.splat(0.16 * outward) - plant.V{ 0, 0.08, 0 }, .way = plant.up + out * plant.splat(0.62 * outward) + p.stray(0.08), .long = long, .thick = .{ 0.0058 * long, 0.002 }, .wander = 0.2, .pull = .{ 0, 0.1, 0 }, .steps = 10 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = @intFromFloat(@max(8, 9 * long)), .from = 0.14, .stray = 0.4 })) |b| {
            const rod = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t > 0.99) 0 else 0.6), .long = p.between(0.45, 1) * (1.15 - 0.6 * b.t), .thick = .{ @min(0.003, 0.7 * b.thick), 0.0011 }, .wander = 0.25, .pull = .{ 0, 0.15, 0 }, .steps = 5 });
            try p.wood("bark", rod);
            for (try p.along(rod, .{ .count = @intFromFloat(@max(4, rod.long() / 0.11)), .from = 0.2, .stray = 0.4 })) |t| {
                const twig = try p.grow(.{ .at = t.at, .way = t.lean(if (t.t > 0.99) 0 else 0.55), .long = p.between(0.12, 0.3), .thick = .{ 0.0011, 0.0007 }, .wander = 0.15, .steps = 3 });
                try p.wood("bark", twig);
                const many: u32 = @intFromFloat(@max(4, twig.long() / 0.016));
                for (try p.along(twig, .{ .count = many, .from = 0.08, .stray = 0.4 })) |l|
                    try p.leaf("leaf", l.at, l.lean(if (l.t > 0.99) 0.1 else 0.75), plant.up + l.out * plant.splat(0.4) + p.stray(0.3), p.between(0.05, 0.085));
            }
        }
    }
}
