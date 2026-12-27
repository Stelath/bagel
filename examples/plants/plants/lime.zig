//! A large-leaved lime that stands free: a short trunk that soon parts into steep dark stems, boughs from a metre up to the
//! top, and fans of thin twigs that arch over at their ends, hung with round leaves in two rows down to the grass.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    // Brown-grey, with long flat ridges that lichen makes paler here and there.
    .bark = plant.Bark(.{ .size = .{ 0.6, 1.2 }, .ridge = .{ 0.022, 0.16 }, .deep = 0.0055, .plate = .{ 0.018, 0.07 }, .lift = 0.002, .furrow = .{ 0.026, 0.022, 0.019 }, .side = .{ 0.066, 0.058, 0.050 }, .crest = .{ 0.112, 0.102, 0.090 }, .algae = 0.3, .lichen = 0.45 }),
    .twig = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.006, 0.05 }, .deep = 0.0001, .plate = .{ 0.005, 0.015 }, .lift = 0.00005, .furrow = .{ 0.045, 0.036, 0.027 }, .side = .{ 0.062, 0.050, 0.037 }, .crest = .{ 0.080, 0.066, 0.049 }, .algae = 0.1, .lichen = 0, .pores = 0.2 }),
    .leaf = plant.Leaf(.{
        // Blades of 6 to 11 cm by 6 to 10, all but round, on stalks of 2 to 5 (Trees and Shrubs Online, Tilia platyphyllos).
        .long = 0.115,
        .wide = 0.74,
        .widest = 0.4,
        .foot = 0.45,
        .tip = 0.62,
        .drawn = 0.07,
        .heart = 0.05,
        .stalk = 0.27,
        .teeth = 24,
        .bite = 0.04,
        .veins = 7,
        .slant = 0.8,
        .pleat = 0.006,
        .fold = 0.12,
        .curl = 0.6,
        // Its sides hang.
        .roll = 0.35,
        .wave = 0.03,
        .rows = 3,
        // A guess: between the hornbeam's 13 and the sycamore's 34 that were measured, and it hangs more.
        .tilt = .{ 34, 20 },
        .roughness = 0.5,
        .under = .{ 2, 1.6, 1.9, 1.5 },
        .tones = &.{
            .{ .young = .{ 0.036, 0.080, 0.028 }, .old = .{ 0.041, 0.087, 0.029 }, .vein = .{ 0.060, 0.100, 0.040 }, .dry = 0.002 },
            .{ .young = .{ 0.031, 0.070, 0.028 }, .old = .{ 0.036, 0.077, 0.028 }, .vein = .{ 0.055, 0.090, 0.038 }, .dry = 0.002 },
            .{ .young = .{ 0.050, 0.098, 0.029 }, .old = .{ 0.056, 0.104, 0.030 }, .vein = .{ 0.075, 0.115, 0.042 }, .dry = 0.006, .spots = 0.1 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{
        .high = 13,
        .wide = 10.6,
        .clear = 1.2,
        .leafy = 0.75,
        .trunk = 0.29,
        .outline = full,
        .limbs = 28,
        .leader = 0.75,
        .wander = 0.05,
        .spread = .{ 0.85, 0.25 },
        .mass = 1.05,
        .flat = 0.62,
        .gap = 1.2,
        .apart = 0.43,
        .branch = 1.05,
        .foot = .{ .roots = 6, .reach = 0.65, .high = 0.35 },
    });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |given| {
        // Up and out, then over: the last of it hangs.
        const branch = try p.grow(.{ .at = given.points[0], .way = given.way(0) + plant.up * plant.splat(0.45), .long = 1.15 * given.long(), .thick = .{ given.radii[0], 0.0016 }, .wander = 0.25, .pull = .{ 0, -1.5, 0 }, .steps = 6, .on = given.on });
        try p.wood("twig", branch);
        for (try p.along(branch, .{ .count = 9, .from = 0.24, .turn = std.math.pi, .start = 0, .stray = 0.35 })) |b| {
            const last = b.t > 0.99;
            const shoot = try p.grow(.{ .at = b.at, .way = b.lean(if (last) 0.1 else 0.8), .long = p.between(0.28, 0.6) * (1.15 - 0.45 * b.t), .thick = .{ 0.0017, 0.0009 }, .wander = 0.15, .pull = .{ 0, -0.9, 0 }, .steps = 4 });
            try p.wood("twig", shoot);
            const many: u32 = @intFromFloat(@max(4, shoot.long() / 0.045));
            for (try p.along(shoot, .{ .count = many, .from = 0.12, .turn = std.math.pi, .start = 0, .stray = 0.3 })) |l|
                try p.leaf("leaf", l.at, l.lean(if (l.t > 0.99) 0.2 else 1.0) - plant.up * plant.splat(0.35), plant.up + l.out * plant.splat(0.3) + p.stray(0.2), p.between(0.07, 0.115));
        }
    }
}

/// Widest less than a third of the way up, and from there a blunt cone.
fn full(q: f32) f32 {
    if (q < 0.28) return @sqrt(1 - 3 * (q - 0.28) * (q - 0.28));
    return std.math.pow(f32, @max(1 - std.math.pow(f32, (q - 0.28) / 0.73, 1.4), 0), 0.85);
}
