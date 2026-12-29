//! What feet and frost leave of fallen leaves on a path: torn bits, most of them bleached, and small stones among them. A
//! metre of it.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");

const tones = [_]plant.Tone{
    .{ .young = .{ 0.301, 0.273, 0.241 }, .old = .{ 0.364, 0.339, 0.310 }, .vein = .{ 0.231, 0.189, 0.144 }, .edge = .{ 0.210, 0.154, 0.101 }, .dry = 0.03, .spots = 0.3 },
    .{ .young = .{ 0.266, 0.217, 0.158 }, .old = .{ 0.336, 0.294, 0.238 }, .vein = .{ 0.210, 0.161, 0.108 }, .edge = .{ 0.154, 0.105, 0.058 }, .dry = 0.03, .spots = 0.5 },
    .{ .young = .{ 0.17, 0.10, 0.05 }, .old = .{ 0.25, 0.16, 0.085 }, .vein = .{ 0.13, 0.08, 0.04 }, .edge = .{ 0.08, 0.05, 0.025 }, .dry = 0.05, .spots = 0.6 },
    .{ .young = .{ 0.07, 0.042, 0.024 }, .old = .{ 0.11, 0.065, 0.035 }, .vein = .{ 0.05, 0.03, 0.02 }, .edge = .{ 0.035, 0.022, 0.014 }, .dry = 0.05, .spots = 0.6 },
};

pub const materials = .{
    .bit = plant.Leaf(.{ .lying = true, .eaten = 0, .long = 0.02, .texels = 512, .wide = 0.62, .widest = 0.42, .foot = 0.35, .tip = 0.3, .stalk = 0, .teeth = 1, .bite = 0.22, .veins = 3, .curl = 0.8, .roll = -0.5, .fold = 0.15, .wave = 0.14, .stray = 3, .rows = 2, .across = 2, .roughness = 0.8, .through = plant.dead, .tones = &tones }),
    .strip = plant.Leaf(.{ .lying = true, .eaten = 0, .long = 0.03, .texels = 512, .wide = 0.16, .widest = 0.6, .foot = 0.3, .tip = 0.5, .stalk = 0, .veins = 0.6, .slant = 0.05, .curl = 0.9, .roll = -0.2, .fold = 0.2, .wave = 0.05, .stray = 3, .rows = 3, .across = 1, .roughness = 0.8, .through = plant.dead, .tones = &tones }),
    .stone = plant.Bark(.{ .size = .{ 0.1, 0.1 }, .texels = 256, .ridge = .{ 0.02, 0.02 }, .deep = 0.0003, .plate = .{ 0.012, 0.012 }, .lift = 0.0002, .furrow = .{ 0.12, 0.11, 0.095 }, .side = .{ 0.20, 0.19, 0.17 }, .crest = .{ 0.30, 0.29, 0.265 }, .algae = 0, .lichen = 0 }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..170) |i| {
        const turn = p.between(0, std.math.tau);
        const out = plant.V{ @cos(turn), 0, @sin(turn) } * plant.splat(0.55 * @sqrt(p.random.float(f32)));
        const first = p.mesh.positions.items.len;
        // Many small and few large, as with all that breaks.
        const size = std.math.pow(f32, p.random.float(f32), 2.2);
        const stone = i % 6 == 0;
        if (stone) {
            const half = 0.003 + 0.011 * size;
            try p.mesh.boulder("stone", .init(p.random, .{ half, half * p.between(0.45, 0.8), half * p.between(0.6, 1) }), 5, .{ 0.1, 0.1 });
        } else {
            const way = p.between(0, std.math.tau);
            try p.leaf(if (i % 3 == 0) "strip" else "bit", .{ 0, 0, 0 }, .{ @cos(way), 0.1 * p.random.floatNorm(f32), @sin(way) }, plant.up + p.stray(0.2), 0.008 + 0.024 * size);
        }
        var low: f32 = 1;
        for (p.mesh.positions.items[first..]) |q| low = @min(low, q[1]);
        // Stones are trodden in.
        const lift = if (stone) 0.6 * low else 0.0008 - low;
        for (p.mesh.positions.items[first..]) |*q| q.* = @as(plant.V, q.*) + out + plant.V{ 0, lift, 0 };
    }
}
