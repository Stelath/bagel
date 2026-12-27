//! The same tree in a closed wood: straight, its crown high up and only as wide as its neighbours leave room for, so that some of
//! the sky's light reaches the floor (docs/plants.md), and a few dead twigs where the lower boughs were.

const plant = @import("plant");
const tree = @import("tree.zig");

pub const materials = tree.materials;

pub fn make(p: *plant.Plant) !void {
    const grown = try tree.grown(p, .{ .high = 14, .wide = 6, .clear = 5.8, .leafy = 5.2, .trunk = 0.22, .wander = 0.03, .leader = 0.4, .limbs = 6, .mass = 1.3, .apart = 0.36, .branch = 0.7 });
    for (try p.along(grown.wood[0], .{ .count = 9, .from = 0.25, .to = 0.65, .stray = 0.6 })) |t|
        try p.wood("bark", try p.grow(.{ .at = t.at, .way = t.lean(1.3), .long = p.between(0.3, 1.1), .thick = .{ 0.012, 0.004 }, .wander = 0.5, .pull = .{ 0, -0.2, 0 }, .steps = 4 }));
}
