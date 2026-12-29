//! A mat of heather and crowberry two feet across: low, close and dark, which lies in patches through the turf of a mountain.

const plant = @import("plant");
const turf = @import("turf.zig");

pub const materials = .{ .blade = turf.blade(&.{
    .{ .young = .{ 0.036, 0.046, 0.022 }, .old = .{ 0.050, 0.056, 0.028 }, .dry = 0 },
    .{ .young = .{ 0.052, 0.040, 0.026 }, .old = .{ 0.072, 0.054, 0.034 }, .dry = 0 },
    .{ .young = .{ 0.030, 0.036, 0.021 }, .old = .{ 0.044, 0.044, 0.027 }, .dry = 0 },
    .{ .young = .{ 0.085, 0.052, 0.040 }, .old = .{ 0.110, 0.070, 0.052 }, .dry = 0 },
}) };

pub fn make(p: *plant.Plant) !void {
    for (0..760) |i| {
        const f = @sqrt(@as(f32, @floatFromInt(i)) / 760);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const at = out * plant.splat(0.30 * f) + p.stray(0.03) + plant.up * plant.splat(0.10 * (1 - f * f) - 0.02);
        try p.leaf("blade", at, plant.up * plant.splat(0.7) + out * plant.splat(0.9 * f) + p.stray(0.6), plant.up * plant.splat(0.5) - out + p.stray(0.4), p.between(0.06, 0.12));
    }
}
