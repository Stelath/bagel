//! A hazel of the shrub layer: arching stems from one stool, thin branches and big toothed leaves. `-Dwilt` turns them and
//! lets them fall; at 1 it is winter's bare brush.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.2, 0.4 }, .texels = 1024, .ridge = .{ 0.03, 0.12 }, .deep = 0.0002, .plate = .{ 0.02, 0.05 }, .lift = 0.00005, .furrow = .{ 0.120, 0.095, 0.070 }, .side = .{ 0.135, 0.108, 0.080 }, .crest = .{ 0.150, 0.122, 0.092 }, .algae = 0.25, .lichen = 0.55, .pores = 0.3 }),
    .twig = plant.Bark(.{ .size = .{ 0.05, 0.1 }, .texels = 512, .ridge = .{ 0.008, 0.03 }, .deep = 0.0001, .plate = .{ 0.006, 0.02 }, .lift = 0.00003, .furrow = .{ 0.095, 0.066, 0.038 }, .side = .{ 0.120, 0.086, 0.050 }, .crest = .{ 0.140, 0.104, 0.064 }, .algae = 0.1, .lichen = 0.05, .pores = 0.25 }),
    // Outline and how much comes through as four scanned leaves have them, and their colour but for a sixth less red, as photographs
    // have it; it holds them 20 degrees off level.
    .leaf = plant.Leaf(.{ .long = 0.1, .texels = 2048, .wide = 0.74, .widest = 0.62, .foot = 0.42, .tip = 0.5, .drawn = 0.035, .heart = 0.03, .stalk = 0.11, .teeth = 28, .bite = 0.075, .veins = 7, .slant = 0.8, .pleat = 0.0085, .curl = 0.35, .fold = 0.1, .wave = 0.04, .rows = 6, .across = 4, .tilt = .{ 20, 23 }, .roughness = 0.7, .through = .{ 1.4, 1.28, 0.06 }, .tones = &.{
        .{ .young = .{ 0.078, 0.130, 0.053 }, .old = .{ 0.080, 0.131, 0.053 }, .vein = .{ 0.080, 0.124, 0.054 }, .dry = 0.002, .spots = 0.2 },
        .{ .young = .{ 0.071, 0.121, 0.053 }, .old = .{ 0.074, 0.123, 0.053 }, .vein = .{ 0.076, 0.116, 0.053 }, .dry = 0.002, .spots = -0.3 },
        .{ .young = .{ 0.081, 0.133, 0.053 }, .old = .{ 0.087, 0.137, 0.054 }, .vein = .{ 0.086, 0.127, 0.055 }, .dry = 0.008, .spots = 0.4 },
    }, .fading = &.{
        .{ .young = .{ 0.19, 0.23, 0.030 }, .old = .{ 0.30, 0.29, 0.035 }, .vein = .{ 0.17, 0.22, 0.05 }, .dry = 0.02, .spots = 0.35 },
        .{ .young = .{ 0.38, 0.28, 0.030 }, .old = .{ 0.44, 0.30, 0.035 }, .vein = .{ 0.33, 0.27, 0.06 }, .edge = .{ 0.16, 0.08, 0.03 }, .dry = 0.05, .spots = 0.6 },
        .{ .young = .{ 0.15, 0.080, 0.032 }, .old = .{ 0.21, 0.12, 0.050 }, .vein = .{ 0.12, 0.07, 0.035 }, .edge = .{ 0.08, 0.045, 0.02 }, .dry = 0.08, .spots = 0.7 },
    } }),
};

/// A stool of slender stems, each with side shoots in two rows: 3 m high when grown, and about two thirds as wide.
pub fn make(p: *plant.Plant) !void {
    const stems: u32 = @intFromFloat(6 + 12 * @min(p.age, 1));
    const high = 3 * p.age;
    // The stool they all come out of, a low knob of old wood.
    const old = @sqrt(@min(p.age, 1));
    try p.wood("bark", try p.grow(.{ .at = .{ 0, -0.12, 0 }, .long = 0.12 + 0.07 * old, .thick = .{ 0.13 * old, 0.06 * old }, .wander = 0.1, .steps = 4, .gnarl = 0.3, .foot = .{ .roots = 5, .reach = 0.5, .high = 0.08 } }));
    for (0..stems) |i| {
        const outward = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(stems));
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const lean = 0.05 + 0.36 * @sqrt(outward) + p.between(-0.05, 0.05);
        // From wands to poles.
        const stout = 0.55 + 1.1 * p.random.float(f32) * p.random.float(f32) + 0.25 * (1 - outward);
        const stem = try p.grow(.{ .at = out * plant.splat(old * (0.02 + 0.09 * outward)) - plant.V{ 0, 0.02, 0 }, .way = plant.up + out * plant.splat(@tan(lean)), .long = high * (1 - 0.35 * outward) * @min(0.55 + 0.45 * stout, 1.05), .thick = .{ 0.0062 * high * stout, 0.0024 }, .wander = 0.2, .steps = 9, .foot = .{ .roots = 3, .reach = 0.8, .high = 0.06 } });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 9, .from = 0.2 })) |b| {
            const branch = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t > 0.99) 0 else 0.8), .long = p.between(0.35, 0.75) * (1.15 - 0.5 * b.t) * @sqrt(p.age), .thick = .{ @min(0.004, 0.8 * b.thick), 0.0018 }, .wander = 0.35, .pull = .{ 0, 0.2, 0 }, .steps = 5 });
            try p.wood("twig", branch);
            for (try p.along(branch, .{ .count = 5, .from = 0.2, .turn = std.math.pi, .start = 0, .stray = 0.4 })) |t|
                try shoot(p, t.at, t.lean(if (t.t > 0.99) 0 else 0.8), 3 + p.random.uintLessThan(u32, 3));
        }
    }
}

/// A side shoot, which goes in a zigzag from leaf to leaf: they stand in two rows, the largest at its end.
fn shoot(p: *plant.Plant, at: plant.V, way: plant.V, leaves: u32) !void {
    const side = plant.unit(plant.cross(plant.up, way) + p.stray(0.1));
    const fallen = material.smooth(0.3, 1, p.wilt);
    const large = p.between(0.65, 1.15);
    const twig: plant.Axis = .{ .points = try p.gpa.alloc(plant.V, leaves + 1), .radii = try p.gpa.alloc(f32, leaves + 1) };
    var hand: f32 = if (p.random.boolean()) 1 else -1;
    twig.points[0] = at;
    twig.radii[0] = 0.0016;
    for (1..leaves + 1) |i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(leaves));
        const ahead = plant.unit(way + plant.up * plant.splat(0.25 * t) + p.stray(0.06));
        twig.points[i] = twig.points[i - 1] + plant.unit(ahead + side * plant.splat(0.24 * hand)) * plant.splat(p.between(0.03, 0.06));
        twig.radii[i] = 0.0016 - 0.0007 * t;
        defer hand = -hand;
        const off = if (i == leaves) ahead else plant.unit(ahead * plant.splat(0.5) + side * plant.splat(0.85 * hand));
        // The bud in the angle.
        const bud: plant.V = twig.points[i] + ahead * plant.splat(0.001);
        try p.wood("twig", .{ .points = try p.gpa.dupe(plant.V, &.{ bud, bud + plant.unit(ahead + off) * plant.splat(0.005) }), .radii = try p.gpa.dupe(f32, &.{ 0.00145, 0.0006 }) });
        if (p.random.float(f32) < fallen) continue;
        try p.leaf("leaf", twig.points[i], off, plant.up, large * (0.06 + 0.075 * t) * p.between(0.8, 1.2));
    }
    try p.wood("twig", twig);
}
