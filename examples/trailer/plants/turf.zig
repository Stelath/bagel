//! A sod of mountain turf half a metre across: short grass laid over by wind and snow, olive and straw, thick enough to hide the ground.

const plant = @import("plant");

pub const materials = .{ .blade = blade(&.{
    .{ .young = .{ 0.150, 0.181, 0.097 }, .old = .{ 0.207, 0.220, 0.139 }, .dry = 0 },
    .{ .young = .{ 0.112, 0.147, 0.080 }, .old = .{ 0.161, 0.184, 0.114 }, .dry = 0 },
    .{ .young = .{ 0.170, 0.160, 0.106 }, .old = .{ 0.237, 0.206, 0.164 }, .dry = 0.002, .spots = 0.2 },
    .{ .young = .{ 0.142, 0.136, 0.122 }, .old = .{ 0.207, 0.187, 0.195 }, .dry = 0.002, .spots = 0.3 },
}) };

pub fn blade(comptime tones: []const plant.Tone) type {
    return plant.Leaf(shape(tones));
}

pub fn shape(tones: []const plant.Tone) plant.Shape {
    return .{ .long = 0.2, .texels = 512, .wide = 0.036, .widest = 0.3, .foot = 0.25, .tip = 1.1, .stalk = 0, .veins = 0.6, .slant = 0.035, .fold = 0.35, .curl = 1.7, .roll = 0, .stray = 1.3, .wave = 0, .rows = 4, .tones = tones };
}

pub fn make(p: *plant.Plant) !void {
    const lie = p.stray(0.45) * plant.V{ 1, 0, 1 };
    for (0..520) |i| {
        const f = @sqrt(@as(f32, @floatFromInt(i)) / 520);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const way = plant.up + out * plant.splat(0.35 * f) + lie + p.stray(0.55);
        try p.leaf("blade", out * plant.splat(0.27 * f) + p.stray(0.02) * plant.V{ 1, 0, 1 } - plant.V{ 0, 0.015, 0 }, way, plant.up * plant.splat(0.5) - out + p.stray(0.4), p.between(0.11, 0.27) * (1.1 - 0.35 * f));
    }
}
