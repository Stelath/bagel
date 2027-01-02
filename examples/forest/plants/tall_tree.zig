const plant = @import("plant");
const tree = @import("tree.zig");

pub const materials = tree.materials;

pub fn make(p: *plant.Plant) !void {
    try among(p, .{});
}

pub const Among = struct {
    wide: f32 = 5.4,
    bare: [2]f32 = .{ 0.4, 0.5 },
    gap: f32 = 1.15,
    flat: f32 = 0.6,
    apart: f32 = 1.2,
};

pub fn among(p: *plant.Plant, a: Among) !void {
    const high = p.between(12.5, 16);
    const share = p.between(a.bare[0], a.bare[1]);
    const clear = share * high;
    // The stem that bears such a crown on an American basswood in a stand: Bechtold 2003, "Crown-Diameter Prediction Models for 87
    // Species of Stand-Grown Trees in the Eastern United States", https://research.fs.usda.gov/treesearch/6206
    const thick = @max((a.wide - 0.45 - 3.75 * (1 - share)) / 14.5, high / 110) * p.between(0.92, 1.08);
    const grown = try tree.grown(p, .{ .high = high, .wide = a.wide, .clear = clear, .leafy = clear - 0.6, .trunk = thick / 2, .wander = 0.035, .leader = 0.8, .limbs = 6, .mass = 1.1, .flat = a.flat, .gap = a.gap, .apart = a.apart, .branch = 1.0, .foot = .{ .reach = 1.1 }, .form = .{ .wide = 0.12, .peak = 0.12, .side = 0.5, .reach = 0.2, .under = 0.35, .narrow = 0.4 } });
    for (try p.along(grown.wood[0], .{ .count = 9, .from = 0.25, .to = 0.65, .stray = 0.6 })) |t|
        try p.wood("bark", try p.grow(.{ .at = t.at, .way = t.lean(1.3), .long = p.between(0.3, 1.1), .thick = .{ 0.012, 0.004 }, .wander = 0.5, .pull = .{ 0, -0.2, 0 }, .steps = 4 }));
}
