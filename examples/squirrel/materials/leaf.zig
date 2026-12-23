//! The shape of an oak leaf, for the recipes here.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

pub const Spot = struct {
    /// Above 0 on the leaf, a share of its half width.
    edge: f32,
    rib: f32,
    veins: f32,
};

/// At `along` 0 to 1 from its stalk to its tip and `side` -1 to 1 across.
pub fn at(along0: f32, side0: f32) Spot {
    const side = @abs(side0 + 0.03 * @sin(9 * along0));
    const along = (along0 - 0.12) / 0.86;
    const stalk = 0.022 - side;
    const rib = smooth(0.03, 0.008, side);
    if (along <= 0 or along >= 1) return .{ .edge = if (along0 > 0.01 and along <= 0) stalk else -1, .rib = rib, .veins = 0 };
    // Widest past the middle; round lobes that lean to the tip.
    const width = 0.62 * std.math.pow(f32, @sin(std.math.pi * std.math.pow(f32, along, 1.35)), 0.7);
    const phase = 4.4 * along - 1.3 * side + 0.15 + @as(f32, if (side0 < 0) -0.12 else 0.12);
    const lobe = std.math.pow(f32, @abs(@sin(std.math.pi * phase)), 0.6);
    const edge = width * (0.52 + 0.48 * lobe) - side;
    return .{ .edge = @max(edge, stalk), .rib = rib, .veins = smooth(0.16, 0.03, @abs(@sin(std.math.pi * (phase + 0.5)))) * smooth(0, 0.08, edge) };
}
