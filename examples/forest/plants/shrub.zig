//! The forest's shrub, nearly 2 m high: several leaning stems from one root under a rounded crown.

const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.4, 0.8 }, .texels = 512, .ridge = .{ 0.02, 0.1 }, .deep = 0.0008, .plate = .{ 0.012, 0.03 }, .lift = 0.0006, .furrow = .{ 0.05, 0.036, 0.024 }, .side = .{ 0.12, 0.09, 0.062 }, .crest = .{ 0.18, 0.15, 0.115 }, .lichen = 0.3 }),
    .leaf = plant.Leaf(.{ .long = 0.12, .texels = 512, .wide = 0.8, .widest = 0.5, .foot = 0.4, .tip = 0.7, .stalk = 0.1, .teeth = 11, .bite = 0.1, .rows = 2, .across = 1, .tones = &.{ .{ .young = .{ 0.056, 0.135, 0.058 }, .old = .{ 0.085, 0.182, 0.077 } }, .{ .young = .{ 0.045, 0.116, 0.050 }, .old = .{ 0.068, 0.159, 0.069 } } } }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..9) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const lean = 0.6 * @sqrt(@as(f32, @floatFromInt(i)) / 9);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const stem = try p.grow(.{ .at = out * plant.splat(0.06) - plant.V{ 0, 0.05, 0 }, .way = plant.up + out * plant.splat(@tan(lean)), .long = p.between(1.3, 1.7), .thick = .{ 0.02, 0.005 }, .wander = 0.3, .pull = .{ 0, 0.2, 0 }, .steps = 6 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 16, .from = 0.15 })) |b| {
            const branch = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0 else 0.9), .long = p.between(0.3, 0.5), .thick = .{ 0.005, 0.002 }, .wander = 0.3, .steps = 3 });
            try p.wood("bark", branch);
            for (try p.along(branch, .{ .count = 20, .from = 0.1, .turn = 3.14159, .stray = 0.5, .start = 0 })) |l|
                try p.leaf("leaf", l.at, l.lean(1.1 - 0.5 * l.t), plant.up + p.stray(0.35), p.between(0.065, 0.105));
        }
    }
}
