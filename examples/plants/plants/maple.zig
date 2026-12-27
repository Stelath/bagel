//! A maple that stands free: a short trunk that forks low into steep stems, boughs from there down to the grass, whose ends bend
//! over with the weight of large lobed leaves on long stalks, two and two opposite each other.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.6, 1.2 }, .ridge = .{ 0.02, 0.12 }, .deep = 0.0045, .plate = .{ 0.016, 0.05 }, .lift = 0.002, .furrow = .{ 0.034, 0.029, 0.023 }, .side = .{ 0.085, 0.076, 0.062 }, .crest = .{ 0.135, 0.125, 0.105 }, .algae = 0.35, .lichen = 0.35 }),
    .twig = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.006, 0.05 }, .deep = 0.0001, .plate = .{ 0.005, 0.015 }, .lift = 0.00005, .furrow = .{ 0.055, 0.045, 0.030 }, .side = .{ 0.075, 0.062, 0.042 }, .crest = .{ 0.095, 0.080, 0.055 }, .algae = 0.1, .lichen = 0, .pores = 0.2 }),
    .leaf = plant.Leaf(.{
        // Blade and stalk: 8 to 25 cm by 7 to 16, on 6 to 20 (Trees and Shrubs Online, Acer platanoides).
        .long = 0.22,
        .wide = 0.62,
        .widest = 0.42,
        .foot = 0.42,
        .tip = 1.1,
        .drawn = 0.06,
        .heart = 0.04,
        .stalk = 0.42,
        .lobes = 2.3,
        .cut = 0.5,
        .teeth = 9,
        .bite = 0.1,
        .veins = 3,
        .slant = 0.75,
        .fold = 0.12,
        .curl = 0.6,
        .roll = -0.25,
        .tilt = .{ 34, 17 },
        .rows = 3,
        .roughness = 0.6,
        .tones = &.{
            .{ .young = .{ 0.047, 0.098, 0.028 }, .old = .{ 0.055, 0.106, 0.028 }, .vein = .{ 0.085, 0.120, 0.045 } },
            .{ .young = .{ 0.038, 0.085, 0.028 }, .old = .{ 0.045, 0.092, 0.028 }, .vein = .{ 0.075, 0.110, 0.042 } },
            .{ .young = .{ 0.070, 0.122, 0.028 }, .old = .{ 0.085, 0.130, 0.030 }, .vein = .{ 0.110, 0.140, 0.045 }, .spots = 0.15 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{ .high = 13, .wide = 10.6, .clear = 1.1, .leafy = 0.35, .trunk = 0.31, .outline = full, .limbs = 13, .leader = 0.5, .wander = 0.05, .spread = .{ 1.35, 0.22 }, .mass = 1.15, .flat = 0.7, .gap = 1.1, .apart = 0.52, .branch = 0.9, .foot = .{ .roots = 6, .reach = 0.7, .high = 0.35 } });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("twig", branch);
        for (try p.along(branch, .{ .count = 4, .from = 0.3, .each = 2, .turn = 0.5 * std.math.pi })) |b| {
            const last = b.t > 0.99;
            const shoot = try p.grow(.{ .at = b.at, .way = b.lean(if (last) 0.35 else 0.85), .long = p.between(0.16, 0.34), .thick = .{ 0.0028, 0.0016 }, .pull = .{ 0, -0.35, 0 }, .steps = 3 });
            try p.wood("twig", shoot);
            for (try p.along(shoot, .{ .count = 3, .from = 0.35, .each = 2, .turn = 0.5 * std.math.pi })) |l|
                // Out on their stalks, the more level the further in, and hanging.
                try p.leaf("leaf", l.at, l.lean(1.2 - 0.55 * l.t) - plant.up * plant.splat(0.35), plant.up + l.out * plant.splat(0.4) + p.stray(0.25), p.between(0.13, 0.23));
        }
    }
}

/// Widest low down, and round on top.
fn full(q: f32) f32 {
    return std.math.pow(f32, @max(1 - std.math.pow(f32, @abs(q - 0.3) / 0.72, 1.8), 0), 0.6);
}
