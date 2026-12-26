//! A hazel of the shrub layer: arching stems from one stool, thin branches and big toothed leaves. `-Dwilt` turns them and
//! lets them fall; at 1 it is winter's bare brush with a few brown ones left.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.2, 0.4 }, .texels = 1024, .ridge = .{ 0.014, 0.1 }, .deep = 0.0004, .plate = .{ 0.01, 0.02 }, .lift = 0.0003, .furrow = .{ 0.035, 0.024, 0.015 }, .side = .{ 0.083, 0.060, 0.037 }, .crest = .{ 0.125, 0.099, 0.065 }, .algae = 0.35, .lichen = 0.35 }),
    .leaf = plant.Leaf(.{ .long = 0.12, .texels = 2048, .wide = 0.8, .widest = 0.56, .foot = 0.36, .tip = 0.62, .stalk = 0.1, .teeth = 14, .bite = 0.09, .veins = 7, .curl = 0.45, .fold = 0.1, .wave = 0.03, .rows = 3, .tones = &.{
        .{ .young = .{ 0.050, 0.118, 0.026 }, .old = .{ 0.078, 0.160, 0.036 }, .vein = .{ 0.13, 0.20, 0.06 } },
        .{ .young = .{ 0.040, 0.100, 0.024 }, .old = .{ 0.064, 0.138, 0.032 }, .vein = .{ 0.11, 0.17, 0.05 } },
        .{ .young = .{ 0.058, 0.122, 0.024 }, .old = .{ 0.092, 0.168, 0.034 }, .vein = .{ 0.15, 0.21, 0.06 }, .dry = 0.015, .spots = 0.2 },
    }, .fading = &.{
        .{ .young = .{ 0.19, 0.23, 0.030 }, .old = .{ 0.30, 0.29, 0.035 }, .vein = .{ 0.17, 0.22, 0.05 }, .dry = 0.02, .spots = 0.35 },
        .{ .young = .{ 0.38, 0.28, 0.030 }, .old = .{ 0.44, 0.30, 0.035 }, .vein = .{ 0.33, 0.27, 0.06 }, .edge = .{ 0.16, 0.08, 0.03 }, .dry = 0.05, .spots = 0.6 },
        .{ .young = .{ 0.15, 0.080, 0.032 }, .old = .{ 0.21, 0.12, 0.050 }, .vein = .{ 0.12, 0.07, 0.035 }, .edge = .{ 0.08, 0.045, 0.02 }, .dry = 0.08, .spots = 0.7 },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    const stems: u32 = @intFromFloat(4 + 8 * @min(p.age, 1.5));
    const fallen = 0.999 * material.smooth(0.3, 1, p.wilt);
    for (0..stems) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const lean = 0.12 + 0.8 * @sqrt(@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(stems)));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const stem = try p.grow(.{ .at = out * plant.splat(0.09 * p.age) - plant.V{ 0, 0.08, 0 }, .way = plant.up + out * plant.splat(@tan(lean)), .long = p.between(1.8, 3) * p.age, .thick = .{ 0.013 * p.age, 0.0032 }, .wander = 0.45, .pull = .{ 0, -0.12, 0 }, .steps = 9 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 9, .from = 0.2 })) |b| {
            const branch = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t > 0.99) 0 else 0.75), .long = p.between(0.4, 0.9) * (1.15 - 0.5 * b.t) * @sqrt(p.age), .thick = .{ 0.0044, 0.0016 }, .wander = 0.45, .pull = .{ 0, 0.3, 0 }, .steps = 5 });
            try p.wood("bark", branch);
            for (try p.along(branch, .{ .count = 5, .from = 0.25, .turn = std.math.pi, .stray = 0.5 })) |t| {
                const twig = try p.grow(.{ .at = t.at, .way = t.lean(if (t.t > 0.99) 0 else 0.8), .long = p.between(0.12, 0.3), .thick = .{ 0.0018, 0.0009 }, .wander = 0.3, .pull = .{ 0, 0.25, 0 }, .steps = 3 });
                try p.wood("bark", twig);
                for (try p.along(twig, .{ .count = 4, .from = 0.2, .turn = std.math.pi, .start = 0, .stray = 0.3 })) |l| {
                    if (p.random.float(f32) < fallen) continue;
                    try p.leaf("leaf", l.at, l.lean(1.1 - 0.7 * l.t), plant.up + p.stray(0.35), p.between(0.07, 0.13));
                }
            }
        }
    }
}
