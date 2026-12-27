//! The same tree in a closed wood: straight, its crown high up and only as wide as its neighbours leave room for, so that some of
//! the sky's light reaches the floor (docs/plants.md), and a few dead twigs where the lower boughs
//! were.

const plant = @import("plant");
const tree = @import("tree.zig");

pub const materials = tree.materials;

pub fn make(p: *plant.Plant) !void {
    // With branches this far apart it has 200 square metres of leaves: at one tree on 25 of ground a wood has eight layers, a real one four to seven.
    // Crowns that all began at one height would be a ceiling.
    const high = p.between(12.5, 16);
    const clear = p.between(0.3, 0.48) * high;
    const grown = try tree.grown(p, .{ .high = high, .wide = 5.2, .clear = clear, .leafy = clear - 0.6, .trunk = p.between(0.0075, 0.012) * high, .wander = 0.035, .leader = 0.4, .limbs = 6, .mass = 1.1, .gap = 1.15, .apart = 1.0, .branch = 1.0, .foot = .{ .reach = 1.1 }, .form = .{ .wide = 0.12, .peak = 0.12, .side = 0.5, .reach = 0.2, .under = 0.35, .narrow = 0.4 } });
    for (try p.along(grown.wood[0], .{ .count = 9, .from = 0.25, .to = 0.65, .stray = 0.6 })) |t|
        try p.wood("bark", try p.grow(.{ .at = t.at, .way = t.lean(1.3), .long = p.between(0.3, 1.1), .thick = .{ 0.012, 0.004 }, .wander = 0.5, .pull = .{ 0, -0.2, 0 }, .steps = 4 }));
}
