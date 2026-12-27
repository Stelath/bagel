//! What lies about under old conifers: dead boughs, grey with lichen, fallen over each other so that their bare twigs stand up in
//! a tangle. Two metres of it.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .dead = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 512, .ridge = .{ 0.006, 0.03 }, .deep = 0.0003, .plate = .{ 0.005, 0.012 }, .lift = 0.0003, .furrow = .{ 0.040, 0.032, 0.025 }, .side = .{ 0.105, 0.088, 0.069 }, .crest = .{ 0.185, 0.165, 0.138 }, .algae = 0.25, .lichen = 0.7 }),
};

pub fn make(p: *plant.Plant) !void {
    for (0..5) |i| {
        const turn = plant.golden * @as(f32, @floatFromInt(i)) + p.between(0, 0.8);
        const long = p.between(1.1, 2.4) * p.age;
        // Lying on those before it, one end in the air, and sagging back to the ground.
        const way: plant.V = .{ @cos(turn), p.between(0.15, 0.75), @sin(turn) };
        const limb = try p.grow(.{ .at = p.stray(0.35) * plant.V{ 1, 0, 1 } - way * plant.V{ 0.3, 0, 0.3 }, .way = way, .long = long, .thick = .{ 0.006 + 0.004 * long, 0.0016 }, .wander = 0.4, .pull = .{ 0, -0.55, 0 }, .steps = 8 });
        for (limb.points) |*q| q.*[1] = @max(q.*[1], 0.006);
        try p.wood("dead", limb);
        // As a bough bears them: to either side, and small ones to either side of those.
        for (try p.along(limb, .{ .count = @intFromFloat(13 * long), .from = 0.12, .turn = std.math.pi, .start = 0, .stray = 0.35 })) |t| {
            const twig = try p.grow(.{ .at = t.at, .way = t.lean(0.85), .long = p.between(0.2, 0.62) * (1.2 - t.t), .thick = .{ @min(0.0032, 0.8 * t.thick), 0.0008 }, .wander = 0.45, .pull = .{ 0, 0.1, 0 }, .steps = 4 });
            try p.wood("dead", twig);
            for (try p.along(twig, .{ .count = 5, .from = 0.2, .to = 0.95, .turn = std.math.pi, .start = 0, .stray = 0.4 })) |s|
                try p.wood("dead", try p.grow(.{ .at = s.at, .way = s.lean(0.8), .long = p.between(0.05, 0.18), .thick = .{ 0.0011, 0.0006 }, .wander = 0.4, .pull = .{ 0, 0, 0 }, .steps = 2 }));
        }
    }
}
