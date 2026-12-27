//! A spruce with room about it: whorls of boughs that dip and rise again, down to the ground, hung with needled shoots, the lower
//! ones bare near the trunk.

const std = @import("std");
const plant = @import("plant");

pub const materials = .{
    .bark = plant.Bark(.{
        .size = .{ 0.8, 1.6 },
        .ridge = .{ 0.05, 0.09 },
        .deep = 0.003,
        .plate = .{ 0.022, 0.028 },
        .furrow = .{ 0.035, 0.022, 0.015 },
        .side = .{ 0.095, 0.062, 0.043 },
        .crest = .{ 0.145, 0.112, 0.088 },
        .algae = 0.2,
        .lichen = 0.45,
    }),
    .shoot = Shoot(40),
};

/// A shoot of so many needles, 18 mm long: of 120 or more each is as wide as a real one, of fewer wider.
pub fn Shoot(comptime needles: u32) type {
    return plant.Leaf(.{
        .long = 0.16,
        .texels = 1024,
        .wide = 0.19,
        .foot = 0.3,
        .tip = 0.35,
        .stalk = 0.03,
        .needles = 58,
        .needle = 0.009 * @max(1.0, 120.0 / @as(comptime_float, needles)),
        .round = needles,
        .slant = 0.9,
        .curl = 0.25,
        .roll = 0,
        .fold = 0,
        .wave = 0,
        .tones = &.{
            .{ .young = .{ 0.018, 0.045, 0.014 }, .old = .{ 0.032, 0.066, 0.018 }, .vein = .{ 0.12, 0.07, 0.035 } },
            .{ .young = .{ 0.024, 0.056, 0.018 }, .old = .{ 0.045, 0.085, 0.022 }, .vein = .{ 0.13, 0.08, 0.04 } },
        },
    });
}

/// Metres; `load` is how far snow bends the boughs, 1 to the ground.
const Shape = struct {
    high: f32 = 15,
    /// The lowest boughs' length.
    wide: f32 = 3.1,
    whorls: u32 = 38,
    load: f32 = 0,
    /// The share of the lowest boughs that no light reaches: bare from the trunk outwards. Those above are less so, and some of
    /// the lower ones are dead.
    bare: f32 = 0.45,
    /// Small boughs between two whorls, as long as this share of theirs.
    between: f32 = 0,
    /// Metres from one twig on a bough to the next, and how long they are against an old tree's.
    twigs: f32 = 0.078,
    full: f32 = 1,
};

pub fn make(p: *plant.Plant) !void {
    try grown(p, .{});
}

pub fn grown(p: *plant.Plant, shape: Shape) !void {
    const small = shape.high / 15;
    const trunk = try p.grow(.{ .at = .{ 0, -0.3, 0 }, .long = shape.high, .thick = .{ 0.19 * small, 0.012 * @sqrt(small) }, .wander = 0.05, .pull = .{ 0, 0.5, 0 }, .steps = 24, .gnarl = 0.04, .foot = .{ .reach = 0.8, .high = 0.35 } });
    try p.wood("bark", trunk);
    try needled(p, trunk, 0.94);
    const each = 5;
    const small_too = shape.between > 0;
    for (try p.along(trunk, .{ .count = if (small_too) 2 * shape.whorls - 1 else shape.whorls, .from = 0.03, .to = 0.95, .each = each, .turn = 0.6 }), 0..) |b, i| {
        const low = 1 - b.t;
        const share = if (small_too and i / each % 2 == 1) shape.between else 1;
        const long = share * (shape.wide * std.math.pow(f32, low, 0.75) * (1.15 - 0.5 * b.t) * p.between(0.7, 1.1) + 0.06);
        if (p.random.float(f32) < 1.3 * shape.bare * @max(0, low - 0.4)) {
            try dead(p, "bark", b, 0.7 * long, 0.004 + 0.004 * long);
            continue;
        }
        const bough = try p.grow(.{ .at = b.at, .way = b.lean(1.05 + 0.75 * low), .long = long, .thick = .{ 0.006 + 0.0075 * long, 0.003 }, .wander = 0.18, .pull = .{ 0, (0.25 + 0.55 * low) * (1 - shape.load) - 1.1 * shape.load, 0 }, .steps = 8, .on = &trunk });
        try p.wood("bark", bough);
        const from = 0.04 + shape.bare * low;
        const pairs: u32 = @intFromFloat(@max(3, long * (1 - from) / shape.twigs));
        try needled(p, bough, from + 0.1);
        for (try p.along(bough, .{ .count = pairs, .from = from, .each = 2, .turn = 0, .start = 0 })) |t| {
            // They hang, the more the longer they are.
            const reach = @min(0.16 + 0.25 * shape.full * long * (1 - t.t), 0.75) * p.between(0.75, 1.15);
            const twig = try p.grow(.{ .at = t.at, .way = t.lean(0.95), .long = reach, .thick = .{ 0.0032, 0.0014 }, .pull = .{ 0, -0.7 * low, 0 }, .steps = 3 });
            try p.wood("bark", twig);
            try needled(p, twig, 0.1);
            const shoots: u32 = @intFromFloat(@max(2, reach / 0.043));
            for (try p.along(twig, .{ .count = shoots, .from = 0.12, .turn = 3.14, .start = 0, .stray = 0.5 })) |s| {
                const way = s.lean(if (s.t == 1) 0 else 0.75);
                try p.leaf("shoot", s.at, way, plant.up + p.stray(0.3), p.between(0.13, 0.19));
            }
        }
    }
}

/// A bough that got too little light: no needles left, a few twigs.
pub fn dead(p: *plant.Plant, bark: []const u8, b: plant.Place, long: f32, thick: f32) !void {
    const limb = try p.grow(.{ .at = b.at, .way = b.lean(p.between(1.2, 1.7)), .long = b.thick + long, .thick = .{ thick, 0.0012 }, .wander = 0.35, .pull = .{ 0, -0.35, 0 }, .steps = 6 });
    try p.wood(bark, limb);
    for (try p.along(limb, .{ .count = 3 + @as(u32, @intFromFloat(6 * long)), .from = 0.15 + b.thick / long, .to = 0.95, .turn = std.math.pi, .start = 0 })) |t|
        try p.wood(bark, try p.grow(.{ .at = t.at, .way = t.lean(0.9), .long = p.between(0.12, 0.42) * (1.15 - t.t), .thick = .{ 0.0022, 0.0007 }, .wander = 0.4, .pull = .{ 0, -0.3, 0 }, .steps = 3 }));
}

/// Needles on the wood itself, which keeps them for some years: shoots one behind the other from `from` on.
fn needled(p: *plant.Plant, a: plant.Axis, from: f32) !void {
    const count: u32 = @intFromFloat(@max(1, a.long() * (1 - from) / 0.14));
    for (0..count) |i| {
        const t = from + (1 - from) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(count));
        try p.leaf("shoot", a.at(t), a.way(t), plant.up + p.stray(0.3), 0.16);
    }
}
