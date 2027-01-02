const plant = @import("plant");
const turf = @import("turf.zig");
const V = plant.V;

pub const materials = .{ .blade = turf.blade(&.{
    .{ .young = .{ 0.048, 0.072, 0.016 }, .old = .{ 0.075, 0.098, 0.022 }, .dry = 0 },
    .{ .young = .{ 0.036, 0.055, 0.014 }, .old = .{ 0.056, 0.074, 0.018 }, .dry = 0 },
    .{ .young = .{ 0.080, 0.078, 0.022 }, .old = .{ 0.120, 0.104, 0.034 }, .dry = 0.02, .spots = 0.2 },
}) };

pub fn make(p: *plant.Plant) !void {
    for (0..900) |i| {
        const f = @sqrt(@as(f32, @floatFromInt(i)) / 900);
        const turn = plant.golden * @as(f32, @floatFromInt(i));
        const out: V = .{ @cos(turn), 0, @sin(turn) };
        const foot = out * plant.splat(0.6 * f) + p.stray(0.10) * V{ 1, 0, 1 };
        try p.leaf("blade", foot - V{ 0, 0.015, 0 }, plant.up + out * plant.splat(0.3 * f) + p.stray(0.5), plant.up * plant.splat(0.5) - out + p.stray(0.4), p.between(0.16, 0.42) * (1.1 - 0.5 * f));
    }
}
