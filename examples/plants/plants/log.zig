//! A trunk that fell and lies half sunk, snapped at both ends and with the stubs of its limbs, under moss: `-Dage` for a thin
//! or a thick one, `-Dwilt` for how far moss has taken it.

const plant = @import("plant");
const moss = @import("moss.zig");
const broken = @import("broken.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .cell = 0.007, .ridge = .{ 0.03, 0.12 }, .deep = 0.006, .lift = 0.005, .furrow = .{ 0.028, 0.019, 0.012 }, .side = .{ 0.085, 0.060, 0.038 }, .crest = .{ 0.14, 0.112, 0.082 }, .algae = 0.8, .lichen = 0.25 }),
    .heart = broken.Heart,
    .cushion = moss.Cushion,
    .shoot = plant.Leaf(moss.shoot),
};

pub fn make(p: *plant.Plant) !void {
    const r = 0.17 * p.age;
    const long = p.between(2.6, 3.8) * @sqrt(p.age);
    var trunk = try p.grow(.{ .at = .{ -0.5 * long, 0.65 * r, 0 }, .way = .{ 1, 0, 0 }, .long = long, .thick = .{ r, 0.8 * r }, .wander = 0.06, .pull = .{ 0, 0, 0 }, .steps = 8, .gnarl = 0.05 });
    trunk.open = true;
    try p.wood("bark", trunk);
    try broken.end(p, trunk, 0, p.between(2, 4) * r);
    try broken.end(p, trunk, 1, p.between(2, 6) * r);
    for (try p.along(trunk, .{ .count = 6, .from = 0.12, .to = 0.92 })) |b| {
        // Those underneath broke as it fell.
        if (b.out[1] < -0.2) continue;
        const thick = r * p.between(0.12, 0.22);
        var stub = try p.grow(.{ .at = b.at, .way = b.lean(p.between(0.9, 1.3)), .long = b.thick + p.between(0.02, 0.16), .thick = .{ thick, 0.8 * thick }, .steps = 3, .on = &trunk });
        stub.open = true;
        try p.wood("bark", stub);
        try broken.end(p, stub, 1, 4 * thick);
    }
    const first = p.mesh.positions.items.len;
    try p.wood("cushion", trunk);
    try moss.grow(p, first, .{ .apart = 0.0075, .wet = 0.7 * p.wilt - 0.2, .under = 0.014 });
}
