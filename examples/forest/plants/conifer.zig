//! The forest's fir, 20 m high: tiers of level boughs that droop at their ends, each a flat fan of needled sprays, with gaps
//! between the tiers at the outline and short boughs that fill them close to the trunk.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .texels = 512, .ridge = .{ 0.05, 0.09 }, .deep = 0.003, .plate = .{ 0.022, 0.028 }, .furrow = .{ 0.035, 0.024, 0.017 }, .side = .{ 0.095, 0.068, 0.05 }, .crest = .{ 0.145, 0.118, 0.095 }, .algae = 0.2, .lichen = 0.45 }),
    .needles = plant.Leaf(.{ .long = 0.5, .texels = 1024, .wide = 0.4, .widest = 0.3, .foot = 0.7, .tip = 0.8, .stalk = 0.06, .needles = 90, .needle = 0.0045, .shoots = 8, .slant = 0.85, .curl = 0.35, .roll = 0, .fold = 0, .wave = 0, .rows = 1, .across = 1, .roughness = 0.6, .tones = &.{
        .{ .young = .{ 0.034, 0.100, 0.039 }, .old = .{ 0.059, 0.162, 0.058 }, .vein = .{ 0.06, 0.06, 0.025 } },
        .{ .young = .{ 0.039, 0.116, 0.044 }, .old = .{ 0.070, 0.186, 0.065 }, .vein = .{ 0.07, 0.065, 0.03 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const trunk = try p.grow(.{ .at = .{ 0, -0.3, 0 }, .long = 20.5, .thick = .{ 0.25, 0.012 }, .wander = 0.03, .pull = .{ 0, 0.5, 0 }, .steps = 16, .foot = .{ .reach = 0.6, .high = 0.4 } });
    try p.wood("bark", trunk);
    for (try p.along(trunk, .{ .count = 32, .from = 0.09, .to = 0.985, .each = 7, .turn = 0.45 })) |b|
        try fan(p, b, 0.3 + 3.9 * (1 - b.t) * p.between(0.88, 1.05));
    // Shorter ones between them, so that the trunk is seen low down only.
    for (try p.along(trunk, .{ .count = 20, .from = 0.35, .to = 0.96, .each = 6, .turn = 0.7 })) |b|
        try fan(p, b, 0.3 + 2.4 * (1 - b.t) * p.between(0.85, 1.05));
    for (try p.along(trunk, .{ .count = 110, .from = 0.1, .to = 0.95 })) |b|
        try fan(p, b, 0.45 + 1.3 * (1 - b.t) * p.between(0.7, 1.1));
}

/// A bough at `b`, `long` metres: twigs in its own plane, the longest a third of the way out, and more that hang from it.
fn fan(p: *plant.Plant, b: plant.Place, long: f32) !void {
    const low = 1 - b.t;
    const size = @min(0.45, 0.27 + 0.1 * long);
    const bough = try p.grow(.{ .at = b.at, .way = b.lean(p.between(0.95, 1.15) + 0.6 * @sqrt(low)), .long = long, .thick = .{ 0.006 + 0.011 * long, 0.003 }, .wander = 0.08, .pull = .{ 0, -0.1 - 0.2 * low, 0 }, .steps = 4 });
    try p.wood("bark", bough);
    for (try p.along(bough, .{ .count = @intFromFloat(@max(2, long / 0.13)), .from = 0.06, .to = 0.96, .each = 2, .turn = 0, .start = 0, .stray = 0.12 })) |t| {
        const reach = 0.3 * long * (1 - t.t) * @min(0.4 + t.t / 0.5, 1);
        const twig = try p.grow(.{ .at = t.at, .way = t.lean(0.95), .long = @max(reach, 0.05), .thick = .{ 0.003, 0.002 }, .pull = .{ 0, -0.25, 0 }, .steps = 1 });
        for (try p.along(twig, .{ .count = @intFromFloat(@max(1, reach / 0.18)), .from = 0, .to = if (reach < 0.15) 0 else 1, .turn = 3.14159, .start = 0, .stray = 0.15 })) |s| {
            try p.leaf("needles", s.at, s.lean(if (s.t > 0.9 or reach < 0.15) 0 else 0.55), plant.up + p.stray(0.22), size * p.between(0.8, 1.2));
            if (p.random.float(f32) < 0.4) try p.leaf("needles", s.at, s.way * plant.splat(0.5) - plant.up + p.stray(0.2), b.out + p.stray(0.5), size * p.between(0.5, 0.9));
        }
    }
    const tip = bough.points[bough.points.len - 1];
    try p.leaf("needles", tip - plant.splat(0.1) * b.out, b.out + p.stray(0.1), plant.up + p.stray(0.2), size);
}
