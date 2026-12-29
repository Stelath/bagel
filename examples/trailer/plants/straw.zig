//! A tuft of the dry country's bunch grass in late summer, bleached to straw: fine blades to the knee that arch out and over.

const plant = @import("plant");
const turf = @import("turf.zig");
const V = plant.V;

pub const materials = .{ .blade = plant.Leaf(blade) };

const blade: plant.Shape = shape: {
    var l = turf.shape(&.{
        .{ .young = .{ 0.128, 0.104, 0.068 }, .old = .{ 0.182, 0.152, 0.104 }, .dry = 0 },
        .{ .young = .{ 0.112, 0.082, 0.048 }, .old = .{ 0.164, 0.122, 0.075 }, .dry = 0 },
        .{ .young = .{ 0.080, 0.054, 0.033 }, .old = .{ 0.116, 0.082, 0.050 }, .dry = 0 },
        .{ .young = .{ 0.078, 0.080, 0.042 }, .old = .{ 0.120, 0.114, 0.062 }, .dry = 0 },
    });
    l.texels = 1024;
    l.wide = 0.014;
    l.curl = 1.0;
    // A dry blade is rolled up, so light crosses several layers of it: far less comes through than through one flat dead leaf, whose share turns a whole tuft to brass against the sun. A guess, not a measurement.
    l.through = .{ 0.25, 0.19, 0.13 };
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
