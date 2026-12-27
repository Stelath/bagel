//! A spruce out of a close wood: a bare pole, for want of light, with whorls of dead twigs, half of them snapped, up to
//! where the green begins. `-Dage` from 0.4, thin, over 1, 19 m high, to 1.6, thick and with moss about its foot.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");
const moss = @import("moss.zig");
const broken = @import("broken.zig");

pub const materials = .{
    .bark = struct {
        const scales = @import("spruce_bark");
        pub const size = scales.size;
        /// Not varied in patches: the picture must lie on the mesh's own scales.
        pub const finish = blk: {
            var f = scales.finish;
            f.vary = 0;
            break :blk f;
        };
        /// Wet, and green with algae in blotches, as in a close wood.
        pub fn make(m: material.Maker) !material.Surface {
            const out = try scales.make(m);
            // A close wood's are the rougher; the outline shows it.
            for (out.height) |*h| h.* *= 1.8;
            for (out.color, try m.noise(.{ .size = .{ 0.3, 0.6 }, .seed = 90, .octaves = 4 })) |*c, n|
                c.* = material.shade(material.mix(c.*, .{ 0.07, 0.085, 0.022 }, 0.1 + 0.45 * material.smooth(-0.4, 1.2, n)), 0.3);
            return out;
        }
        /// The mesh has its scales too.
        pub const cell = 0.005;
    },
    .dead = plant.Bark(.{ .size = .{ 0.1, 0.2 }, .texels = 512, .ridge = .{ 0.006, 0.03 }, .deep = 0.0003, .plate = .{ 0.005, 0.012 }, .lift = 0.0003, .furrow = .{ 0.027, 0.021, 0.015 }, .side = .{ 0.066, 0.053, 0.038 }, .crest = .{ 0.108, 0.096, 0.073 }, .algae = 0.3, .lichen = 0.6 }),
    .heart = broken.Heart,
    .needles = plant.Leaf(.{ .long = 0.45, .texels = 1024, .wide = 0.42, .widest = 0.3, .foot = 0.7, .tip = 0.8, .stalk = 0.06, .needles = 90, .needle = 0.005, .shoots = 8, .slant = 0.85, .curl = 0.45, .roll = 0, .fold = 0, .wave = 0, .rows = 1, .across = 1, .roughness = 0.6, .tones = &.{
        .{ .young = .{ 0.022, 0.056, 0.020 }, .old = .{ 0.040, 0.088, 0.028 }, .vein = .{ 0.07, 0.055, 0.03 } },
        .{ .young = .{ 0.028, 0.066, 0.024 }, .old = .{ 0.050, 0.104, 0.034 }, .vein = .{ 0.08, 0.06, 0.03 } },
    }, .fading = &.{
        .{ .young = .{ 0.10, 0.085, 0.022 }, .old = .{ 0.15, 0.11, 0.03 }, .vein = .{ 0.08, 0.06, 0.03 } },
        .{ .young = .{ 0.11, 0.045, 0.018 }, .old = .{ 0.16, 0.07, 0.025 }, .vein = .{ 0.07, 0.05, 0.03 } },
    } }),
    .cushion = moss.Cushion,
    .shoot = plant.Leaf(moss.shoot),
};

/// The share of its height that is bare.
const bare = 0.42;

pub fn make(p: *plant.Plant) !void {
    const high = 19 * std.math.pow(f32, p.age, 0.6);
    const r = 0.14 * std.math.pow(f32, p.age, 1.5);
    const trunk = try p.grow(.{ .at = .{ 0, -0.3, 0 }, .way = plant.up + p.stray(0.025), .long = high, .thick = .{ r, 0.01 }, .wander = 0.05, .pull = .{ 0, 0.4, 0 }, .steps = 18, .gnarl = 0.05, .foot = .{ .roots = 5, .reach = 1, .high = 2 * r + 0.08 } });
    try p.wood("bark", trunk);
    for (try p.along(trunk, .{ .count = @intFromFloat(bare * high / 0.42), .from = 1 / high, .to = bare, .each = 5, .turn = 0.6 })) |b| {
        if (p.random.float(f32) < 0.35) continue;
        const thick = p.between(0.004, 0.009) * @sqrt(p.age);
        if (p.random.float(f32) < 0.5) {
            var stub = try p.grow(.{ .at = b.at, .way = b.lean(p.between(1.2, 1.6)), .long = b.thick + p.between(0.02, 0.2), .thick = .{ thick, 0.85 * thick }, .steps = 2 });
            stub.open = true;
            try p.wood("dead", stub);
            try broken.end(p, stub, 1, 2 * thick);
            continue;
        }
        const long = p.between(0.4, 1.3);
        const limb = try p.grow(.{ .at = b.at, .way = b.lean(p.between(1.2, 1.7)), .long = b.thick + long, .thick = .{ thick, 0.0012 }, .wander = 0.35, .pull = .{ 0, -0.35, 0 }, .steps = 6 });
        try p.wood("dead", limb);
        for (try p.along(limb, .{ .count = 3 + @as(u32, @intFromFloat(6 * long)), .from = 0.15 + b.thick / long, .to = 0.95, .turn = std.math.pi, .start = 0 })) |t|
            try p.wood("dead", try p.grow(.{ .at = t.at, .way = t.lean(0.9), .long = p.between(0.12, 0.42) * (1.15 - t.t), .thick = .{ 0.0022, 0.0007 }, .wander = 0.4, .pull = .{ 0, -0.3, 0 }, .steps = 3 }));
    }
    for (try p.along(trunk, .{ .count = 34, .from = bare, .to = 0.985, .each = 5, .turn = 0.6 })) |b| {
        const low = (1 - b.t) / (1 - bare);
        const long = 0.3 + 1.7 * @sqrt(low * p.age) * p.between(0.7, 1.1);
        const bough = try p.grow(.{ .at = b.at, .way = b.lean(1.1 + 0.5 * low), .long = long, .thick = .{ 0.006 + 0.007 * long, 0.003 }, .wander = 0.15, .pull = .{ 0, 0.25, 0 }, .steps = 5 });
        try p.wood("dead", bough);
        for (try p.along(bough, .{ .count = @intFromFloat(@max(3, long / 0.27)), .from = 0.12, .each = 2, .turn = 0, .start = 0, .stray = 0.12 })) |s| {
            const size = p.between(0.36, 0.56) * (1.1 - 0.35 * s.t);
            try p.leaf("needles", s.at, s.lean(if (s.t > 0.99) 0.25 else 0.8), plant.up + p.stray(0.25), size);
            // What hangs hides the bough from below.
            if (p.random.float(f32) < 0.2) try p.leaf("needles", s.at, s.way * plant.splat(0.4) - plant.up + p.stray(0.25), b.out + p.stray(0.5), 0.8 * size);
        }
    }
    if (p.age <= 1.2) return;
    const first = p.mesh.positions.items.len;
    try p.wood("cushion", moss.foot(trunk, 2.6));
    try moss.grow(p, first, .{ .apart = 0.007, .wet = 0.12, .top = 2, .under = 0.008, .thick = 0.011 });
}
