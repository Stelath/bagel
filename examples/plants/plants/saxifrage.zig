//! A mat of strawberry saxifrage, ground cover in shade: round scalloped leaves a few centimetres across, veined in silver, each level on its own hairy stalk and
//! laid over its neighbours like tiles. A patch about 30 cm across; set many side by side.

const plant = @import("plant");
const V = plant.V;

pub const materials = .{
    .stalk = plant.Bark(.{ .size = .{ 0.05, 0.1 }, .texels = 256, .ridge = .{ 0.003, 0.03 }, .deep = 0.0001, .plate = .{ 0.003, 0.01 }, .lift = 0.0001, .furrow = .{ 0.055, 0.045, 0.024 }, .side = .{ 0.105, 0.090, 0.045 }, .crest = .{ 0.150, 0.135, 0.070 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{
        .long = 0.045,
        .texels = 1024,
        // Nearly round, its edge in shallow scallops.
        .wide = 1.12,
        .widest = 0.50,
        .foot = 0.42,
        .tip = 0.42,
        // Its sides hang down past the stalk.
        .heart = 0.09,
        .stalk = 0.09,
        .lobes = 6,
        .cut = 0.08,
        .veins = 4,
        .slant = 0.70,
        // A shallow saucer with a wavy rim.
        .fold = 0.10,
        .curl = -0.12,
        .roll = 0.22,
        .wave = 0.05,
        .stray = 0.7,
        .varied = 0.08,
        .rows = 5,
        .across = 4,
        // Hairs all over it scatter what a bare leaf would mirror.
        .roughness = 0.72,
        .tones = &.{
            .{ .young = .{ 0.088, 0.158, 0.066 }, .old = .{ 0.128, 0.202, 0.094 }, .vein = .{ 0.340, 0.400, 0.270 }, .edge = .{ 0.13, 0.12, 0.06 }, .spots = 0.02 },
            .{ .young = .{ 0.060, 0.118, 0.050 }, .old = .{ 0.090, 0.158, 0.072 }, .vein = .{ 0.290, 0.350, 0.240 }, .edge = .{ 0.10, 0.08, 0.05 }, .spots = 0 },
            .{ .young = .{ 0.112, 0.180, 0.056 }, .old = .{ 0.158, 0.226, 0.084 }, .vein = .{ 0.310, 0.360, 0.200 }, .edge = .{ 0.15, 0.13, 0.06 }, .spots = 0.08 },
            .{ .young = .{ 0.080, 0.132, 0.072 }, .old = .{ 0.122, 0.178, 0.112 }, .vein = .{ 0.360, 0.410, 0.310 }, .edge = .{ 0.12, 0.10, 0.06 }, .spots = 0 },
            .{ .young = .{ 0.150, 0.190, 0.058 }, .old = .{ 0.215, 0.240, 0.086 }, .vein = .{ 0.330, 0.340, 0.180 }, .edge = .{ 0.20, 0.13, 0.05 }, .dry = 0.03, .spots = 0.25 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    // Those below fill what the ones on top leave open.
    for (0..230) |i| {
        const low = i >= 150;
        const n: f32 = if (low) 80 else 150;
        const f = @sqrt((@as(f32, @floatFromInt(if (low) i - 150 else i)) + 0.5) / n);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: V = .{ @cos(turn), 0, @sin(turn) };
        const foot = out * plant.splat(0.15 * f) + p.stray(0.012) * V{ 1, 0, 1 };
        const long = if (low) p.between(0.014, 0.026) else p.between(0.020, 0.042);
        // The large ones stand highest, and the mat comes down to the ground at its rim.
        const high = (0.010 + 0.60 * long) * (1.15 - 0.75 * f * f) * @as(f32, if (low) 0.55 else 1) + p.between(-0.003, 0.007);
        const lean = out * plant.splat(0.15 + 0.75 * f * f) + p.stray(0.4) * V{ 1, 0, 1 };
        const top = foot + V{ 0, @max(high, 0.004), 0 } + lean * plant.splat(0.018);
        try p.wood("stalk", .{ .points = try p.gpa.dupe(V, &.{ foot - V{ 0, 0.01, 0 }, plant.splat(0.5) * (foot + top) + p.stray(0.002), top }), .radii = try p.gpa.dupe(f32, &.{ 0.0009, 0.0007, 0.0006 }) });
        // Round on its stalk: the blade goes out from there, its face to the light and outwards.
        const way = plant.unit(lean + p.stray(0.8) * V{ 1, 0, 1 }) - V{ 0, p.between(0.0, 0.25), 0 };
        try p.leaf("leaf", top - plant.unit(way) * plant.splat(0.25 * long), way, plant.up + lean * plant.splat(0.7) + p.stray(0.28), long);
    }
}
