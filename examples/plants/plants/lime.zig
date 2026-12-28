//! A large-leaved lime that stands free: a short trunk that soon parts into steep dark stems, boughs from a metre up to the
//! top, and fans of thin twigs that arch over at their ends, hung with round leaves in two rows down to the grass.

const std = @import("std");
const plant = @import("plant");
const smooth = @import("material").smooth;

pub const materials = .{
    // Brown-grey, with long flat ridges that lichen makes paler here and there.
    .bark = plant.Bark(.{ .size = .{ 0.6, 1.2 }, .ridge = .{ 0.022, 0.16 }, .deep = 0.0055, .plate = .{ 0.018, 0.07 }, .lift = 0.002, .furrow = .{ 0.026, 0.022, 0.019 }, .side = .{ 0.066, 0.058, 0.050 }, .crest = .{ 0.112, 0.102, 0.090 }, .algae = 0.3, .lichen = 0.45 }),
    .twig = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 256, .ridge = .{ 0.006, 0.05 }, .deep = 0.0001, .plate = .{ 0.005, 0.015 }, .lift = 0.00005, .furrow = .{ 0.066, 0.062, 0.040 }, .side = .{ 0.085, 0.082, 0.052 }, .crest = .{ 0.105, 0.100, 0.066 }, .algae = 0.1, .lichen = 0, .pores = 0.2 }),
    .leaf = plant.Leaf(leaf(&.{
        .{ .young = .{ 0.044, 0.087, 0.040 }, .old = .{ 0.051, 0.096, 0.043 }, .vein = .{ 0.060, 0.100, 0.040 }, .dry = 0.002 },
        .{ .young = .{ 0.038, 0.076, 0.039 }, .old = .{ 0.044, 0.084, 0.040 }, .vein = .{ 0.055, 0.090, 0.038 }, .dry = 0.002 },
    })),
    // What has the sky over it all day is lighter and yellower.
    .sun = plant.Leaf(leaf(&.{
        .{ .young = .{ 0.065, 0.110, 0.038 }, .old = .{ 0.073, 0.119, 0.040 }, .vein = .{ 0.075, 0.115, 0.042 }, .dry = 0.004 },
        .{ .young = .{ 0.083, 0.128, 0.040 }, .old = .{ 0.094, 0.134, 0.043 }, .vein = .{ 0.090, 0.128, 0.046 }, .dry = 0.006, .spots = 0.1 },
    })),
};

fn leaf(tones: []const plant.Tone) plant.Shape {
    return .{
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
        .roughness = 0.5,
        .under = .{ 2, 1.6, 1.9, 1.5 },
        .tones = tones,
    };
}

const high = 13.0;
const wide = 10.6;

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{
        .high = high,
        .wide = wide,
        .clear = 1.2,
        .leafy = 0.9,
        .trunk = 0.29,
        .outline = full,
        .limbs = 28,
        .leader = 0.75,
        .wander = 0.05,
        .spread = .{ 0.85, 0.25 },
        .mass = 1.05,
        .flat = 0.62,
        .gap = 1.2,
        .apart = 0.46,
        .branch = 1.05,
        .foot = .{ .roots = 6, .reach = 0.65, .high = 0.35 },
    });
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |given| {
        // Up and out, then over: the last of it hangs.
        const branch = try p.grow(.{ .at = given.points[0], .way = given.way(0) + plant.up * plant.splat(0.45), .long = 1.15 * given.long(), .thick = .{ given.radii[0], 0.0016 }, .wander = 0.25, .pull = .{ 0, -0.9, 0 }, .steps = 6, .on = given.on });
        try p.wood("twig", branch);
        for (try p.along(branch, .{ .count = 9, .from = 0.24, .turn = std.math.pi, .start = 0, .stray = 0.25 })) |b| {
            const last = b.t > 0.99;
            const shoot = try p.grow(.{ .at = b.at, .way = b.lean(if (last) 0.1 else 0.8), .long = p.between(0.28, 0.6) * (1.15 - 0.45 * b.t), .thick = .{ 0.0017, 0.0009 }, .wander = 0.15, .pull = .{ 0, -0.55, 0 }, .steps = 4 });
            try p.wood("twig", shoot);
            const tip = shoot.at(1);
            const q = std.math.clamp(tip[1] / high, 0, 0.95);
            const sunny = p.random.float(f32) < smooth(0.7, 1.05, 2 * @sqrt(tip[0] * tip[0] + tip[2] * tip[2]) / (wide * full(q))) * smooth(0.05, 0.55, q);
            const many: u32 = @intFromFloat(@max(4, shoot.long() / 0.045));
            // A shoot's leaves lie over each other like tiles and face one way, so that light and shade fall on the whole spray.
            const face = plant.up + shoot.way(0.5) * plant.splat(0.25) + p.stray(0.25);
            for (try p.along(shoot, .{ .count = many, .from = 0.12, .turn = std.math.pi, .start = 0, .stray = 0.2 })) |l|
                try p.leaf(if (sunny) "sun" else "leaf", l.at, l.lean(if (l.t > 0.99) 0.2 else 1.0) - plant.up * plant.splat(p.between(0.15, 0.55)), face + l.out * plant.splat(0.2) + p.stray(0.15), p.between(0.07, 0.115));
        }
    }
}

/// Widest less than a third of the way up, and from there a blunt cone.
fn full(q: f32) f32 {
    if (q < 0.28) return @sqrt(1 - 3 * (q - 0.28) * (q - 0.28));
    return std.math.pow(f32, @max(1 - std.math.pow(f32, (q - 0.28) / 0.73, 1.4), 0), 0.85);
}
