//! The forest's fir, 20 m high: whorls of boughs that droop low down and rise near the top, with flat sprays to both sides.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .texels = 512, .ridge = .{ 0.05, 0.09 }, .deep = 0.003, .plate = .{ 0.022, 0.028 }, .furrow = .{ 0.035, 0.024, 0.017 }, .side = .{ 0.095, 0.068, 0.05 }, .crest = .{ 0.145, 0.118, 0.095 }, .algae = 0.2, .lichen = 0.45 }),
    .needles = plant.Leaf(.{ .long = 0.3, .texels = 512, .wide = 0.26, .stalk = 0.03, .needles = 62, .needle = 0.0115, .slant = 0.85, .curl = 0.3, .roll = 0, .fold = 0, .wave = 0, .rows = 1, .across = 1, .roughness = 0.75, .tones = &.{
        .{ .young = .{ 0.020, 0.060, 0.024 }, .old = .{ 0.033, 0.090, 0.032 }, .vein = .{ 0.08, 0.06, 0.025 } },
        .{ .young = .{ 0.026, 0.074, 0.027 }, .old = .{ 0.043, 0.112, 0.037 }, .vein = .{ 0.09, 0.065, 0.03 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const trunk = try p.grow(.{ .at = .{ 0, -0.3, 0 }, .long = 20.5, .thick = .{ 0.3, 0.012 }, .wander = 0.03, .pull = .{ 0, 0.5, 0 }, .steps = 16, .foot = .{ .reach = 0.6, .high = 0.4 } });
    try p.wood("bark", trunk);
    for (try p.along(trunk, .{ .count = 70, .from = 0.1, .to = 0.985, .each = 5, .turn = 0.6 })) |b| {
        const low = 1 - b.t;
        const long = 0.25 + 4 * low * p.between(0.85, 1.05);
        const bough = try p.grow(.{ .at = b.at, .way = b.lean(1.0 + 0.7 * low), .long = long, .thick = .{ 0.006 + 0.011 * long, 0.003 }, .wander = 0.12, .pull = .{ 0, 0.1 + 0.3 * low, 0 }, .steps = 4 });
        try p.wood("bark", bough);
        // Sprays of sprays, the widest a third of the way out, and close to the trunk as well, or the sky shows through.
        for (try p.along(bough, .{ .count = @intFromFloat(@max(3, long / 0.13)), .from = 0.12, .each = 2, .turn = 0, .start = 0 })) |t| {
            const reach = 0.12 + 0.3 * long * (1 - t.t) * @min(0.5 + t.t / 0.6, 1);
            const twig = try p.grow(.{ .at = t.at, .way = t.lean(if (t.t == 1) 0.4 else 0.95), .long = reach, .thick = .{ 0.003, 0.002 }, .pull = .{ 0, -0.4 * low, 0 }, .steps = 1 });
            for (try p.along(twig, .{ .count = @intFromFloat(@max(1, reach / 0.09)), .from = 0, .turn = 3.14159, .start = 0, .stray = 0.4 })) |s|
                try p.leaf("needles", s.at, s.lean(if (s.t > 0.9) 0.1 else 0.6), plant.up + p.stray(0.35), p.between(0.22, 0.32));
        }
    }
}
