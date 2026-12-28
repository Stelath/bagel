//! What the wind broke off: a few dead sticks on the ground, a metre or so of it.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .dead = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 512, .ridge = .{ 0.006, 0.03 }, .deep = 0.0003, .plate = .{ 0.005, 0.012 }, .lift = 0.0003, .furrow = .{ 0.032, 0.022, 0.015 }, .side = .{ 0.080, 0.060, 0.040 }, .crest = .{ 0.136, 0.112, 0.081 }, .algae = 0.35, .lichen = 0.4 }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..7) |i| {
        // One long one, and the rest short.
        const long = if (i == 0) p.between(0.9, 1.6) else p.between(0.12, 0.55);
        const thick = 0.0022 + 0.006 * long * p.between(0.6, 1.3);
        const turn = p.between(0, std.math.tau);
        const way: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const stick = try p.grow(.{ .at = p.stray(0.3) * plant.V{ 1, 0, 1 } + plant.V{ 0, 0.8 * thick, 0 } - way * plant.splat(0.5 * long), .way = way, .long = long, .thick = .{ thick, 0.4 * thick }, .wander = 0.3, .pull = .{ 0, 0, 0 }, .steps = 5 });
        // It lies, however crooked.
        for (stick.points) |*q| q.*[1] = 0.8 * thick + 0.25 * @abs(q.*[1] - 0.8 * thick);
        try p.wood("dead", stick);
        for (try p.along(stick, .{ .count = @intFromFloat(7 * long), .from = 0.25, .to = 0.95, .turn = std.math.pi, .start = 0, .stray = 0.35 })) |t|
            try p.wood("dead", try p.grow(.{ .at = t.at, .way = t.lean(0.8), .long = p.between(0.05, 0.3) * @sqrt(long), .thick = .{ 0.45 * t.thick, 0.0007 }, .wander = 0.4, .pull = .{ 0, 0, 0 }, .steps = 3 }));
    }
}
