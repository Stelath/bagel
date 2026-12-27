//! A length sawn from a trunk, for a pile beside a path: `-Dage` for a thin or a thick one.

const plant = @import("plant");
const broken = @import("broken.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .cell = 0.007, .ridge = .{ 0.02, 0.09 }, .deep = 0.003, .plate = .{ 0.02, 0.03 }, .lift = 0.003, .furrow = .{ 0.07, 0.06, 0.05 }, .side = .{ 0.33, 0.31, 0.28 }, .crest = .{ 0.48, 0.46, 0.43 }, .algae = 0.1, .lichen = 0.5 }),
    .heart = broken.Heart,
};

pub fn make(p: *plant.Plant) !void {
    const r = 0.15 * p.age;
    const long = p.between(1.1, 1.4);
    var trunk = try p.grow(.{ .at = .{ -0.5 * long, 0.8 * r, 0 }, .way = .{ 1, 0, 0 }, .long = long, .thick = .{ r, 0.93 * r }, .wander = 0.02, .pull = .{ 0, 0, 0 }, .steps = 6, .gnarl = 0.04 });
    trunk.open = true;
    try p.wood("bark", trunk);
    try broken.end(p, trunk, 0, 0.004);
    try broken.end(p, trunk, 1, 0.004);
}
