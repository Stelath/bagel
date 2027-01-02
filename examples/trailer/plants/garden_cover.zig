const plant = @import("plant");
const V = plant.V;

pub const materials = .{
    .stalk = plant.Bark(.{ .size = .{ 0.05, 0.1 }, .texels = 256, .ridge = .{ 0.003, 0.03 }, .deep = 0.0001, .plate = .{ 0.003, 0.01 }, .lift = 0.0001, .furrow = .{ 0.055, 0.050, 0.024 }, .side = .{ 0.100, 0.110, 0.050 }, .crest = .{ 0.150, 0.155, 0.080 }, .algae = 0, .lichen = 0 }),
    .leaf = plant.Leaf(.{
        .long = 0.03,
        .texels = 1024,
        .wide = 1.10,
        .widest = 0.50,
        .foot = 0.50,
        .tip = 0.50,
        .heart = 0.12,
        .stalk = 0.07,
        .scallops = 13,
        .bite = 0.10,
        .veins = 4,
        .slant = 0.75,
        .fold = 0.12,
        .curl = -0.10,
        .roll = 0.28,
        .wave = 0.07,
        .stray = 0.7,
        .varied = 0.08,
        .rows = 6,
        .across = 6,
        .roughness = 0.46,
        .tones = &.{
            .{ .young = .{ 0.066, 0.118, 0.048 }, .old = .{ 0.096, 0.152, 0.068 }, .vein = .{ 0.170, 0.225, 0.125 }, .edge = .{ 0.190, 0.240, 0.140 }, .dry = 0.04, .spots = 0.02 },
            .{ .young = .{ 0.048, 0.092, 0.038 }, .old = .{ 0.072, 0.122, 0.054 }, .vein = .{ 0.140, 0.190, 0.105 }, .edge = .{ 0.160, 0.205, 0.120 }, .dry = 0.03, .spots = 0 },
            .{ .young = .{ 0.078, 0.132, 0.042 }, .old = .{ 0.112, 0.170, 0.060 }, .vein = .{ 0.170, 0.215, 0.110 }, .edge = .{ 0.200, 0.235, 0.120 }, .dry = 0.04, .spots = 0.05 },
            .{ .young = .{ 0.058, 0.104, 0.052 }, .old = .{ 0.088, 0.136, 0.076 }, .vein = .{ 0.180, 0.225, 0.150 }, .edge = .{ 0.210, 0.250, 0.175 }, .dry = 0.05, .spots = 0 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    const leaves = 46;
    for (0..leaves) |i| {
        const f = @sqrt((@as(f32, @floatFromInt(i)) + 0.5) / leaves);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: V = .{ @cos(turn), 0, @sin(turn) };
        const foot = out * plant.splat(0.07 * f) + p.stray(0.008) * V{ 1, 0, 1 };
        const long = p.between(0.015, 0.030);
        const lean = out * plant.splat(0.10 + 0.55 * f) + p.stray(0.35) * V{ 1, 0, 1 };
        const top = foot + V{ 0, 0.3 * long + p.between(0.002, 0.030) * (1.1 - 0.5 * f), 0 } + lean * plant.splat(0.016);
        try p.wood("stalk", .{ .points = try p.gpa.dupe(V, &.{ foot - V{ 0, 0.01, 0 }, plant.splat(0.5) * (foot + top) + p.stray(0.002), top }), .radii = try p.gpa.dupe(f32, &.{ 0.0008, 0.0007, 0.0006 }) });
        const way = plant.unit(lean + p.stray(0.7) * V{ 1, 0, 1 }) - V{ 0, p.between(0.05, 0.40), 0 };
        try p.leaf("leaf", top - plant.unit(way) * plant.splat(0.10 * long), way, plant.up + lean * plant.splat(0.6) + p.stray(0.22), long);
    }
}
