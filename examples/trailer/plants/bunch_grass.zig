const plant = @import("plant");
const turf = @import("turf.zig");
const V = plant.V;

pub const materials = .{ .blade = plant.Leaf(blade) };

const blade: plant.Shape = shape: {
    var l = turf.shape(&.{
        .{ .young = .{ 0.285, 0.255, 0.128 }, .old = .{ 0.390, 0.340, 0.190 }, .dry = 0 },
        .{ .young = .{ 0.330, 0.270, 0.155 }, .old = .{ 0.450, 0.370, 0.225 }, .dry = 0 },
        .{ .young = .{ 0.185, 0.190, 0.078 }, .old = .{ 0.255, 0.250, 0.115 }, .dry = 0 },
        .{ .young = .{ 0.215, 0.175, 0.105 }, .old = .{ 0.300, 0.250, 0.155 }, .dry = 0 },
    });
    l.texels = 1024;
    l.wide = 0.0065;
    l.curl = 1.5;
    l.through = .{ 0.25, 0.19, 0.11 };
    break :shape l;
};

pub fn make(p: *plant.Plant) !void {
    const lie = p.stray(0.35) * V{ 1, 0, 1 };
    for (0..1700) |i| {
        const f = @sqrt(@as(f32, @floatFromInt(i)) / 1700);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: V = .{ @cos(turn), 0, @sin(turn) };
        const way = plant.up + out * plant.splat(0.08 + 0.85 * f) + lie + p.stray(0.42);
        try p.leaf("blade", out * plant.splat(0.16 * f) + p.stray(0.02) * V{ 1, 0, 1 } - V{ 0, 0.015, 0 }, way, plant.up * plant.splat(0.5) - out + p.stray(0.5), p.between(0.14, 0.58) * (1.1 - 0.35 * f));
    }
}
