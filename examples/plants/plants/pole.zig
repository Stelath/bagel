//! A spruce out of a close wood: a bare pole, for want of light, with whorls of dead twigs, half of them snapped, up to
//! where the green begins, and a crown that the sky is seen through. `-Dage` from 0.4, thin, over 1, 19 m high, to 1.6,
//! thick and with moss about its foot.

const std = @import("std");
const plant = @import("plant");
const material = @import("material");
const moss = @import("moss.zig");
const broken = @import("broken.zig");
const spruce = @import("spruce.zig");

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
    .needles = spruce.Shoot(40),
    .cushion = moss.Cushion,
    .shoot = plant.Leaf(moss.shoot),
};

/// The share of its height that is bare.
const bare = 0.44;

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
            stub.collar = 1.7;
            try p.wood("dead", stub);
            try broken.end(p, stub, 1, 2 * thick);
            continue;
        }
        try spruce.dead(p, "dead", b, p.between(0.4, 1.3), thick);
    }
    // The neighbours take the light: only the ends of its boughs are green, and the lower ones hang.
    try spruce.crown(p, trunk, .{ .bark = "dead", .shoot = "needles", .high = high, .wide = 1.8 * @sqrt(p.age), .whorls = @intFromFloat((1 - bare) * high / 0.5), .bare = 0.6, .twigs = 0.11, .kinds = 10 }, bare);
    if (p.age <= 1.2) return;
    const first = p.mesh.positions.items.len;
    try p.wood("cushion", moss.foot(trunk, 2.6));
    try moss.grow(p, first, .{ .apart = 0.007, .wet = 0.12, .top = 2, .under = 0.008, .thick = 0.011 });
}
