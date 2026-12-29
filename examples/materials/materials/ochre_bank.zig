//! The slopes about `ochre_way.zig`, where rain and falling clods are all that moves the earth.

const material = @import("material");
const trail = @import("stony_trail.zig");

pub const size = .{ 2, 2 };
pub const finish = trail.finish;

pub fn make(m: material.Maker) !material.Surface {
    return trail.laid(m, @import("ochre_way.zig").soil, 0.7, &.{
        .{ .count = 9, .long = .{ 0.08, 0.17 }, .sunk = 1.1, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 130, .long = .{ 0.030, 0.08 }, .sunk = 0.8, .worn = .{ 0.1, 0.5 }, .perch = 0.3, .rocks = &.{.sandstone} },
        .{ .count = 1500, .long = .{ 0.010, 0.030 }, .sunk = 0.6, .worn = .{ 0.1, 0.5 }, .perch = 0.3, .rocks = &.{.sandstone} },
        .{ .count = 12000, .long = .{ 0.004, 0.010 }, .sunk = 0.4, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
    });
}
