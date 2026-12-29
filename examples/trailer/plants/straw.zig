//! A tuft of the dry country's bunch grass in late summer, bleached to straw: fine blades to the knee that arch out and over.

const plant = @import("plant");
const turf = @import("turf.zig");
const V = plant.V;

pub const materials = .{ .blade = plant.Leaf(blade) };

const blade: plant.Shape = shape: {
    var l = turf.shape(&.{
        .{ .young = .{ 0.094, 0.084, 0.060 }, .old = .{ 0.136, 0.123, 0.091 }, .dry = 0 },
        .{ .young = .{ 0.080, 0.065, 0.042 }, .old = .{ 0.118, 0.098, 0.066 }, .dry = 0 },
        .{ .young = .{ 0.058, 0.044, 0.029 }, .old = .{ 0.085, 0.066, 0.044 }, .dry = 0 },
        .{ .young = .{ 0.056, 0.064, 0.036 }, .old = .{ 0.086, 0.090, 0.054 }, .dry = 0 },
    });
    l.texels = 1024;
    l.wide = 0.014;
    l.curl = 1.0;
    // Without this it sends light on as green leaves do, next to no blue in it, and is brass yellow against the sun.
    l.through = plant.dead;
    break :shape l;
};

pub fn make(p: *plant.Plant) !void {
    const lie = p.stray(0.3) * V{ 1, 0, 1 };
    for (0..460) |i| {
        const f = @sqrt(@as(f32, @floatFromInt(i)) / 460);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: V = .{ @cos(turn), 0, @sin(turn) };
        const way = plant.up + out * plant.splat(0.10 + 0.70 * f) + lie + p.stray(0.28);
        try p.leaf("blade", out * plant.splat(0.09 * f) + p.stray(0.012) * V{ 1, 0, 1 } - V{ 0, 0.015, 0 }, way, plant.up * plant.splat(0.5) - out + p.stray(0.4), p.between(0.20, 0.46) * (1.1 - 0.3 * f));
    }
}
