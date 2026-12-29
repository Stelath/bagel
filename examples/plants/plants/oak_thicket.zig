//! The oak of dry mountain sides, which comes up as a clump of thin, crooked stems from one root: twice a man's height, bare
//! and full of dead twigs inside, with deeply cut leaves in tufts at its branches' ends and sky between those.

const std = @import("std");
const plant = @import("plant");
const oak = @import("oak.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .texels = 1024, .ridge = .{ 0.016, 0.09 }, .deep = 0.0025, .plate = .{ 0.018, 0.035 }, .lift = 0.0018, .furrow = .{ 0.055, 0.047, 0.038 }, .side = .{ 0.15, 0.13, 0.105 }, .crest = .{ 0.235, 0.215, 0.18 }, .algae = 0.02, .lichen = 0.3 }),
    .leaf = plant.Leaf(leaf),
};

const leaf: plant.Shape = shape: {
    var l = oak.leaf;
    l.wide = 0.66;
    l.widest = 0.58;
    l.lobes = 3.6;
    l.roughness = 0.55;
    l.cut = 0.78;
    l.tones = &.{
        .{ .young = .{ 0.044, 0.088, 0.016 }, .old = .{ 0.064, 0.112, 0.021 }, .vein = .{ 0.17, 0.21, 0.07 } },
        .{ .young = .{ 0.034, 0.072, 0.016 }, .old = .{ 0.050, 0.092, 0.020 } },
        .{ .young = .{ 0.060, 0.098, 0.018 }, .old = .{ 0.088, 0.124, 0.025 }, .vein = .{ 0.20, 0.21, 0.08 }, .dry = 0.02, .spots = 0.25 },
    };
    // Leathery: less comes through than is sent back.
    l.through = .{ 0.8, 0.85, 0.05 };
    break :shape l;
};

/// Metres a bough is long as drawn, and how many are drawn for all of a clump's.
const long = 0.5;
const kinds = 8;

pub fn make(p: *plant.Plant) !void {
    var drawn: [kinds]u32 = undefined;
    for (&drawn) |*d| d.* = try p.once(0, {}, bough);
    const stems = 7 + p.random.uintLessThan(u32, 4);
    for (0..stems) |i| {
        // Round the root, each away from the others and then up to the light.
        const turn = (@as(f32, @floatFromInt(i)) + p.between(-0.3, 0.3)) / @as(f32, @floatFromInt(stems)) * std.math.tau;
        const out: plant.V = .{ @cos(turn), 0, @sin(turn) };
        const high = p.between(2.6, 4.3);
        const stem = try p.grow(.{ .at = out * plant.splat(p.between(0.08, 0.45)), .way = plant.up + out * plant.splat(p.between(0.15, 0.6)), .long = high, .thick = .{ 0.0105 * high, 0.007 }, .wander = 0.9, .pull = .{ 0, 1, 0 }, .steps = 14 });
        try p.wood("bark", stem);
        for (try p.along(stem, .{ .count = 13, .from = 0.24, .stray = 0.6 })) |b| {
            const limb = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else p.between(0.6, 1.1)), .long = p.between(0.6, 1.25) * (1.25 - 0.6 * b.t), .thick = .{ @min(0.014, 0.6 * b.thick), 0.0035 }, .wander = 1, .pull = .{ 0, 0.35, 0 }, .steps = 7 });
            try p.wood("bark", limb);
            for (try p.along(limb, .{ .count = 8, .from = 0.25, .stray = 0.5 })) |s|
                try p.put(drawn[p.random.uintLessThan(u32, kinds)], s.at, s.lean(if (s.t == 1) 0.1 else p.between(0.5, 1)), plant.up + p.stray(0.5), p.between(0.75, 1.15));
        }
        // What the shade killed stays on: forked, grey and bare.
        for (try p.along(stem, .{ .count = 12, .from = 0.06, .to = 0.6, .stray = 0.8 })) |b| {
            const dead = try p.grow(.{ .at = b.at, .way = b.lean(p.between(0.9, 1.5)), .long = p.between(0.3, 0.9), .thick = .{ @min(0.007, 0.5 * b.thick), 0.0015 }, .wander = 1.3, .steps = 6 });
            try p.wood("bark", dead);
            for (try p.along(dead, .{ .count = 4, .from = 0.3, .stray = 0.6 })) |s|
                try p.wood("bark", try p.grow(.{ .at = s.at, .way = s.lean(0.8), .long = p.between(0.1, 0.3), .thick = .{ @min(0.003, 0.7 * s.thick), 0.0008 }, .wander = 1.2, .steps = 3 }));
        }
    }
}

/// Along x: crooked twigs, and at the end of each a tuft of leaves.
fn bough(p: *plant.Plant, _: void) anyerror!void {
    const limb = try p.grow(.{ .way = .{ 1, 0.1, 0 }, .long = long, .thick = .{ 0.0045, 0.0018 }, .wander = 1, .pull = .{ 0, 0.3, 0 }, .steps = 6 });
    try p.wood("bark", limb);
    for (try p.along(limb, .{ .count = 8, .from = 0.2, .stray = 0.5 })) |b| {
        const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else p.between(0.6, 1)), .long = p.between(0.08, 0.22), .thick = .{ 0.0022, 0.0014 }, .wander = 0.8, .steps = 3 });
        try p.wood("bark", twig);
        for (try p.along(twig, .{ .count = 8 + p.random.uintLessThan(u32, 5), .from = 0.45, .stray = 0.4 })) |l|
            try p.leaf("leaf", l.at, l.lean(1.3 - 0.8 * l.t) + p.stray(0.2), plant.up + p.stray(0.5), p.between(0.05, 0.09));
    }
}
