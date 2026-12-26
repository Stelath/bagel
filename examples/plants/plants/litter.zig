//! Fallen leaves, a metre of them strewn over the ground, each curled its own way as it dried: bleached, brown and black
//! ones, of beeches and of oaks.

const std = @import("std");
const plant = @import("plant");

const tones = [_]plant.Tone{
    .{ .young = .{ 0.40, 0.33, 0.23 }, .old = .{ 0.50, 0.44, 0.34 }, .vein = .{ 0.30, 0.22, 0.13 }, .edge = .{ 0.22, 0.14, 0.07 }, .dry = 0.03, .spots = 0.4 },
    .{ .young = .{ 0.19, 0.105, 0.045 }, .old = .{ 0.27, 0.165, 0.08 }, .vein = .{ 0.14, 0.08, 0.04 }, .edge = .{ 0.09, 0.05, 0.02 }, .dry = 0.05, .spots = 0.6 },
    .{ .young = .{ 0.085, 0.048, 0.025 }, .old = .{ 0.13, 0.072, 0.036 }, .vein = .{ 0.06, 0.035, 0.02 }, .edge = .{ 0.04, 0.025, 0.014 }, .dry = 0.05, .spots = 0.6 },
    .{ .young = .{ 0.036, 0.024, 0.016 }, .old = .{ 0.06, 0.039, 0.025 }, .vein = .{ 0.03, 0.02, 0.014 }, .edge = .{ 0.02, 0.014, 0.01 }, .dry = 0.04, .spots = 0.5 },
};

pub const materials = .{
    .leaf = plant.Leaf(.{ .long = 0.06, .texels = 1024, .wide = 0.56, .widest = 0.45, .foot = 0.5, .tip = 0.8, .stalk = 0.12, .teeth = 9, .bite = 0.05, .veins = 7, .curl = 0.9, .roll = -0.6, .fold = 0.15, .wave = 0.07, .stray = 2, .rows = 6, .across = 4, .roughness = 0.45, .through = plant.dead, .tones = &tones }),
    .lobed = plant.Leaf(.{ .long = 0.1, .texels = 1024, .wide = 0.58, .widest = 0.62, .foot = 0.8, .tip = 0.5, .stalk = 0.06, .lobes = 4, .veins = 4, .curl = 1, .roll = -0.7, .fold = 0.15, .wave = 0.09, .stray = 2, .rows = 8, .across = 4, .roughness = 0.5, .through = plant.dead, .tones = &tones }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..110) |_| {
        const turn = p.between(0, std.math.tau);
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const way = p.between(0, std.math.tau);
        const face = plant.up * plant.splat(if (p.random.float(f32) < 0.4) -1 else 1);
        const first = p.mesh.positions.items.len;
        const oak = p.random.float(f32) < 0.3;
        try p.leaf(if (oak) "lobed" else "leaf", out * plant.splat(0.6 * @sqrt(p.random.float(f32))), .{ @cos(way), 0.2 * p.random.floatNorm(f32), @sin(way) }, face + p.stray(0.25), if (oak) p.between(0.055, 0.115) else p.between(0.028, 0.07));
        // It lies on its lowest point, some of them on others.
        var low: f32 = 1;
        for (p.mesh.positions.items[first..]) |q| low = @min(low, q[1]);
        const lift = 0.001 + 0.012 * std.math.pow(f32, p.random.float(f32), 1.5) - low;
        for (p.mesh.positions.items[first..]) |*q| q.*[1] += lift;
    }
}
