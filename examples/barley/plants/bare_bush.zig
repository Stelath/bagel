const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.2, 0.4 }, .texels = 512, .ridge = .{ 0.02, 0.1 }, .deep = 0.0006, .plate = .{ 0.012, 0.03 }, .lift = 0.0004, .furrow = .{ 0.050, 0.040, 0.030 }, .side = .{ 0.095, 0.080, 0.062 }, .crest = .{ 0.140, 0.122, 0.098 }, .lichen = 0.4 }),
    .leaf = plant.Leaf(.{ .long = 0.04, .texels = 512, .wide = 0.6, .widest = 0.5, .foot = 0.5, .tip = 0.7, .stalk = 0.1, .tones = &.{.{ .young = .{ 0.060, 0.110, 0.026 }, .old = .{ 0.080, 0.130, 0.030 } }} }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..15) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const outward = @sqrt((@as(f32, @floatFromInt(i)) + 0.5) / 15);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const stem = try p.grow(.{ .at = out * plant.splat(0.5 * outward) - plant.V{ 0, 0.1, 0 }, .way = plant.up + out * plant.splat(0.42 * outward), .long = p.between(4.9, 6.0) * (1 - 0.22 * outward), .thick = .{ 0.055, 0.010 }, .wander = 0.18, .pull = .{ 0, 0.1, 0 }, .steps = 10 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 20, .from = 0.3 })) |b| {
            const branch = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t > 0.99) 0 else 0.55), .long = p.between(0.6, 1.3) * (1.25 - 0.55 * b.t), .thick = .{ 0.011, 0.005 }, .wander = 0.2, .pull = .{ 0, 0.35, 0 }, .steps = 4 });
            try p.wood("bark", branch);
            for (try p.along(branch, .{ .count = 6, .from = 0.25 })) |t| {
                const twig = try p.grow(.{ .at = t.at, .way = t.lean(if (t.t > 0.99) 0 else 0.6), .long = p.between(0.2, 0.5), .thick = .{ 0.005, 0.003 }, .wander = 0.2, .pull = .{ 0, 0.2, 0 }, .steps = 2 });
                try p.wood("bark", twig);
                if (p.random.float(f32) < 0.25) for (try p.along(twig, .{ .count = 3, .from = 0.5 })) |l| try p.leaf("leaf", l.at, l.lean(0.8), plant.up + p.stray(0.5), p.between(0.03, 0.05));
            }
        }
    }
}
