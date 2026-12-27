//! A dead tree with ivy up its trunk: the crown's limbs left bare, and stems that cling to its side.

const plant = @import("plant");
const V = plant.V;

pub const materials = .{
    .bark = plant.Bark(.{ .furrow = .{ 0.045, 0.036, 0.028 }, .side = .{ 0.125, 0.105, 0.082 }, .crest = .{ 0.20, 0.18, 0.15 }, .deep = 0.007, .algae = 0.7, .lichen = 0.6 }),
    .vine = plant.Bark(.{ .size = .{ 0.2, 0.4 }, .texels = 512, .ridge = .{ 0.008, 0.06 }, .deep = 0.0008, .plate = .{ 0.007, 0.02 }, .lift = 0.0005, .furrow = .{ 0.055, 0.04, 0.026 }, .side = .{ 0.12, 0.088, 0.055 }, .crest = .{ 0.17, 0.135, 0.09 }, .algae = 0.1, .lichen = 0.1 }),
    .ivy = plant.Leaf(.{
        .long = 0.1,
        .texels = 1024,
        .wide = 0.72,
        .widest = 0.22,
        .foot = 0.45,
        .tip = 0.95,
        .stalk = 0.3,
        .lobes = 2,
        .cut = 0.42,
        .slant = 0.9,
        .curl = 0.35,
        .roll = -0.15,
        .fold = 0.1,
        .roughness = 0.35,
        // Pale veins on dark green, and a few that yellow.
        .tones = &.{
            .{ .young = .{ 0.016, 0.042, 0.013 }, .old = .{ 0.030, 0.064, 0.018 }, .vein = .{ 0.17, 0.21, 0.12 } },
            .{ .young = .{ 0.022, 0.056, 0.014 }, .old = .{ 0.042, 0.086, 0.020 }, .vein = .{ 0.19, 0.23, 0.12 } },
            .{ .young = .{ 0.055, 0.095, 0.016 }, .old = .{ 0.095, 0.135, 0.024 }, .vein = .{ 0.22, 0.24, 0.11 }, .spots = 0.3 },
        },
    }),
};

pub fn make(p: *plant.Plant) !void {
    const tree = try p.crown(.{ .high = 9, .wide = 7, .clear = 2.6, .leafy = 3, .trunk = 0.33, .limbs = 4, .mass = 1.3, .gap = 1.2, .apart = 0.55 });
    for (tree.wood) |limb| try p.wood("bark", limb);
    // What the wind has not broken off.
    for (tree.branches) |branch| if (p.random.float(f32) < 0.7) try p.wood("bark", branch);
    try climb(p, tree.wood[0], 18, 0.35, 4.5);
    for (tree.wood[1..]) |limb| if (limb.radii[0] > 0.07) try climb(p, limb, 7, 0.1, 2);
}

/// `count` stems along the side of `on`, from `low` metres along it to somewhere short of `high`.
fn climb(p: *plant.Plant, on: plant.Axis, count: u32, low: f32, high: f32) !void {
    const long = on.long();
    for (0..count) |k| {
        const top = @min(high, 0.8 * long) * p.between(0.5, 1);
        const places = try p.along(on, .{ .count = 8 + @as(u32, @intFromFloat(5 * top)), .from = low / long, .to = top / long, .turn = 0, .stray = 0.09, .start = plant.golden * @as(f32, @floatFromInt(k)) });
        const vine: plant.Axis = .{ .points = try p.gpa.alloc(V, places.len), .radii = try p.gpa.alloc(f32, places.len) };
        for (places, vine.points, vine.radii, 0..) |q, *x, *r, i| {
            x.* = q.at + q.out * plant.splat(on.reach(q.t, q.out));
            r.* = 0.009 - 0.007 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(places.len));
        }
        try p.wood("vine", vine);
        for (try p.along(vine, .{ .count = @intFromFloat(50 * top) })) |l| {
            const out = plant.unit(l.at - on.at((low + l.t * (top - low)) / long));
            // Out from the bark on its stalk and then down, one over the other like tiles.
            const way = out * plant.splat(p.between(0.25, 0.8)) + plant.cross(l.way, out) * plant.splat(p.random.floatNorm(f32)) - V{ 0, p.between(-0.2, 0.9), 0 };
            try p.leaf("ivy", l.at, way, out + V{ 0, 0.6, 0 } + p.stray(0.2), p.between(0.05, 0.13));
        }
    }
}
