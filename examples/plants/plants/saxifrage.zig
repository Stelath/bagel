//! A mat of strawberry saxifrage, ground cover in shade: round scalloped leaves a few centimetres across, veined in silver, each level on its own hairy stalk and
//! laid over its neighbours like tiles. A patch about 30 cm across; set many side by side.

const plant = @import("plant");
const V = plant.V;

pub const materials = .{
    .stalk = plant.Bark(.{ .size = .{ 0.05, 0.1 }, .texels = 256, .ridge = .{ 0.003, 0.03 }, .deep = 0.0001, .plate = .{ 0.003, 0.01 }, .lift = 0.0001, .furrow = .{ 0.10, 0.045, 0.035 }, .side = .{ 0.16, 0.085, 0.055 }, .crest = .{ 0.20, 0.13, 0.08 }, .algae = 0, .lichen = 0 }),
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
        .lobes = 4,
        .cut = 0.17,
        .veins = 4,
        .slant = 0.70,
        .fold = -0.10,
        .curl = 0.45,
        .roll = -0.35,
        .wave = 0.035,
        .rows = 5,
        .across = 4,
        .roughness = 0.42,
        .tones = &.{
            .{ .young = .{ 0.082, 0.160, 0.070 }, .old = .{ 0.120, 0.205, 0.100 }, .vein = .{ 0.340, 0.410, 0.290 }, .edge = .{ 0.10, 0.12, 0.06 }, .spots = 0 },
            .{ .young = .{ 0.060, 0.128, 0.056 }, .old = .{ 0.092, 0.170, 0.080 }, .vein = .{ 0.300, 0.370, 0.260 }, .edge = .{ 0.09, 0.09, 0.05 }, .spots = 0 },
            .{ .young = .{ 0.085, 0.175, 0.050 }, .old = .{ 0.120, 0.220, 0.075 }, .vein = .{ 0.290, 0.360, 0.200 }, .edge = .{ 0.12, 0.13, 0.06 }, .spots = 0.05 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..150) |i| {
        const f = @sqrt((@as(f32, @floatFromInt(i)) + 0.5) / 150);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: V = .{ @cos(turn), 0, @sin(turn) };
        const foot = out * plant.splat(0.15 * f) + p.stray(0.012) * V{ 1, 0, 1 };
        const long = p.between(0.020, 0.040);
        // The large ones stand highest, and the mat is lower at its rim.
        const high = (0.022 + 0.75 * long) * (1.15 - 0.45 * f * f) + p.between(-0.006, 0.010);
        const lean = out * plant.splat(0.25 + 0.5 * f) + p.stray(0.35) * V{ 1, 0, 1 };
        const top = foot + V{ 0, high, 0 } + lean * plant.splat(0.022);
        try p.wood("stalk", .{ .points = try p.gpa.dupe(V, &.{ foot - V{ 0, 0.01, 0 }, plant.splat(0.5) * (foot + top) + p.stray(0.002), top }), .radii = try p.gpa.dupe(f32, &.{ 0.0011, 0.0009, 0.0008 }) });
        // Round on its stalk: the blade goes out from there, its face to the sky and a little outwards.
        const way = plant.unit(lean + p.stray(0.8) * V{ 1, 0, 1 }) - V{ 0, p.between(0.0, 0.3), 0 };
        try p.leaf("leaf", top - plant.unit(way) * plant.splat(0.25 * long), way, plant.up + lean * plant.splat(0.35) + p.stray(0.22), long);
    }
}
