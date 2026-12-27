//! The oak of dry mountain sides, which comes up as a clump of thin, crooked stems from one root: twice a man's height, bare
//! below, with deeply cut leaves in tufts at the top.

const plant = @import("plant");
const oak = @import("oak.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.5, 1 }, .texels = 1024, .ridge = .{ 0.016, 0.09 }, .deep = 0.0025, .plate = .{ 0.018, 0.035 }, .lift = 0.0018, .furrow = .{ 0.055, 0.047, 0.038 }, .side = .{ 0.15, 0.13, 0.105 }, .crest = .{ 0.235, 0.215, 0.18 }, .algae = 0.02, .lichen = 0.3 }),
    .leaf = plant.Leaf(leaf),
};

const leaf: plant.Shape = shape: {
    var l = oak.leaf;
    l.wide = 0.66;
    l.widest = 0.58;
    l.lobes = 3.6;
    l.cut = 0.78;
    l.tones = &.{
        .{ .young = .{ 0.050, 0.108, 0.014 }, .old = .{ 0.080, 0.145, 0.020 }, .vein = .{ 0.17, 0.21, 0.07 } },
        .{ .young = .{ 0.038, 0.088, 0.015 }, .old = .{ 0.062, 0.120, 0.019 } },
        .{ .young = .{ 0.075, 0.125, 0.018 }, .old = .{ 0.120, 0.165, 0.026 }, .vein = .{ 0.20, 0.21, 0.08 }, .dry = 0.02, .spots = 0.25 },
    };
    break :shape l;
};

pub fn make(p: *plant.Plant) !void {
    try oak.grown(p, .{ .high = p.between(3.6, 4.6), .wide = 3.4, .clear = 0.1, .leafy = 1.55, .trunk = 0.08, .limbs = 7, .spread = .{ 0.55, 0.12 }, .leader = 0.02, .mass = 0.42, .gap = 1.75, .apart = 0.28, .branch = 0.36, .gnarl = 0.13, .foot = .{ .reach = 0.5, .high = 0.08 } }, 6);
}
