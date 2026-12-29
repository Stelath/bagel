//! Brown earth as it was tipped: clods and crumbs, hardly a stone. `brown_bank.zig` is the same full of stones, `brown_way.zig` ridden smooth.

const material = @import("material");
const trail = @import("stony_trail.zig");

pub const size = .{ 2, 2 };
pub const finish = trail.finish;
pub const soil: trail.Soil = .{ .dust = .{ 0.200, 0.148, 0.100 }, .earth = .{ 0.112, 0.080, 0.053 }, .rust = .{ 1.05, 0.95, 0.85 } };

pub fn make(m: material.Maker) !material.Surface {
    return trail.laid(m, soil, 1, &.{
        .{ .count = 24, .long = .{ 0.02, 0.06 }, .sunk = 1.0, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 420, .long = .{ 0.008, 0.022 }, .sunk = 0.7, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 9000, .long = .{ 0.002, 0.007 }, .sunk = 0.5, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
    });
}
