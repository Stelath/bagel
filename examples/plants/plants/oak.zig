//! An oak that grew in the open: a short trunk, a few heavy limbs, a crown as wide as it is high. The young one and the one in
//! autumn beside this are the same tree with other numbers.

const plant = @import("plant");

/// Grey, hardly any red over green: read beside something white in the same light.
pub const bark = plant.Bark(.{ .furrow = .{ 0.026, 0.020, 0.014 }, .side = .{ 0.088, 0.072, 0.050 }, .crest = .{ 0.142, 0.129, 0.104 } });
pub const leaf: plant.Shape = .{
    .long = 0.12,
    .roughness = 0.75,
    .wide = 0.62,
    .widest = 0.62,
    .foot = 0.95,
    .tip = 0.5,
    .stalk = 0.07,
    .lobes = 4.6,
    .cut = 0.55,
    .slant = 0.75,
    .tones = &.{
        .{},
        .{ .young = .{ 0.032, 0.078, 0.015 }, .old = .{ 0.055, 0.110, 0.018 } },
        .{ .young = .{ 0.058, 0.110, 0.016 }, .old = .{ 0.100, 0.150, 0.022 }, .spots = 0.2 },
    },
};
pub const materials = .{ .bark = bark, .leaf = plant.Leaf(leaf) };

pub fn make(p: *plant.Plant) !void {
    try grown(p, .{ .high = 12, .wide = 12, .clear = 2, .leafy = 1.8, .trunk = 0.42, .mass = 1.35, .gap = 1.3, .apart = 0.5, .form = .open }, 9);
}

/// One with this crown and so many leaves to a twig.
pub fn grown(p: *plant.Plant, crown: plant.Crown, leaves: u32) !void {
    const tree = try p.crown(crown);
    for (tree.wood) |limb| try p.wood("bark", limb);
    for (tree.branches) |branch| {
        try p.wood("bark", branch);
        for (try p.along(branch, .{ .count = 9, .from = 0.25 })) |b| {
            const twig = try p.grow(.{ .at = b.at, .way = b.lean(if (b.t == 1) 0.1 else 0.9), .long = p.between(0.2, 0.36), .thick = .{ 0.0026, 0.0014 }, .steps = 2 });
            try p.wood("bark", twig);
            // An oak's leaves crowd at the ends of its twigs.
            for (try p.along(twig, .{ .count = leaves, .from = 0.3 })) |l|
                try p.leaf("leaf", l.at, l.lean(1.25 - 0.5 * l.t), plant.up + p.stray(0.4), p.between(0.09, 0.14));
        }
    }
}
