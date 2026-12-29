//! The same tree in a closed wood: straight, its crown high up and only as wide as its neighbours leave room for, so that some of
//! the sky's light reaches the floor (docs/plants.md), and a few dead twigs where the lower boughs
//! were.

const plant = @import("plant");
const tree = @import("tree.zig");

pub const materials = tree.materials;

/// One of the middle of the wood, as high as most.
pub fn make(p: *plant.Plant) !void {
    try among(p, .{});
}

/// A tree with neighbours all round.
pub const Among = struct {
    /// Metres across its crown, and the share of its height that has no leaves.
    wide: f32 = 5.4,
    bare: [2]f32 = .{ 0.4, 0.5 },
    /// `plant.Crown`'s: how far apart the masses of its leaves stand, and how flat they are.
    gap: f32 = 1.15,
    flat: f32 = 0.6,
    /// Metres between two branches. At 1 a middling one had 200 square metres of leaves: at one tree on 25 of ground a wood had
    /// eight layers of them, a real one has four to seven.
    apart: f32 = 1.2,
};

pub fn among(p: *plant.Plant, a: Among) !void {
    const high = p.between(12.5, 16);
    // Crowns that all began at one height would be a ceiling.
    const share = p.between(a.bare[0], a.bare[1]);
    const clear = share * high;
    // How thick a trunk goes with such a crown: limes measured in stands, the more of the tree is crown the thinner (Bechtold 2003).
    // None is thinner than a hundred and tenth of its height: it would not stand.
    const thick = @max((a.wide - 0.45 - 3.75 * (1 - share)) / 14.5, high / 110) * p.between(0.92, 1.08);
    // In a stand the stem runs on through the crown almost to its top; ended lower, where many limbs part at once, it looks sawn off.
    const grown = try tree.grown(p, .{ .high = high, .wide = a.wide, .clear = clear, .leafy = clear - 0.6, .trunk = thick / 2, .wander = 0.035, .leader = 0.8, .limbs = 6, .mass = 1.1, .flat = a.flat, .gap = a.gap, .apart = a.apart, .branch = 1.0, .foot = .{ .reach = 1.1 }, .form = .{ .wide = 0.12, .peak = 0.12, .side = 0.5, .reach = 0.2, .under = 0.35, .narrow = 0.4 } });
    for (try p.along(grown.wood[0], .{ .count = 9, .from = 0.25, .to = 0.65, .stray = 0.6 })) |t|
        try p.wood("bark", try p.grow(.{ .at = t.at, .way = t.lean(1.3), .long = p.between(0.3, 1.1), .thick = .{ 0.012, 0.004 }, .wander = 0.5, .pull = .{ 0, -0.2, 0 }, .steps = 4 }));
}
