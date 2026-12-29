//! `stony_trail.zig` in a country of ochre sandstone: hardly a stone in it, for that rock falls to dust.

const material = @import("material");
const trail = @import("stony_trail.zig");

pub const size = .{ 2, 2 };
pub const finish = trail.finish;
pub const soil: trail.Soil = .{ .dust = .{ 0.385, 0.215, 0.092 }, .earth = .{ 0.262, 0.126, 0.047 }, .rust = .{ 1.35, 0.82, 0.42 } };

pub fn make(m: material.Maker) !material.Surface {
    return trail.laid(m, soil, 0.15, &.{
        .{ .count = 30, .long = .{ 0.018, 0.05 }, .sunk = 1.2, .worn = .{ 0.2, 0.6 }, .rocks = &.{.sandstone} },
        .{ .count = 700, .long = .{ 0.005, 0.018 }, .sunk = 0.8, .worn = .{ 0.2, 0.6 }, .rocks = &.{.sandstone} },
        .{ .count = 9000, .long = .{ 0.002, 0.005 }, .sunk = 0.5, .rocks = &.{.sandstone} },
    });
}
