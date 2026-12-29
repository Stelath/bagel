//! The earth of `brown_heap.zig` where it is full of broken stone.

const material = @import("material");
const trail = @import("stony_trail.zig");

pub const size = .{ 2, 2 };
pub const finish = trail.finish;

pub fn make(m: material.Maker) !material.Surface {
    return trail.laid(m, @import("brown_heap.zig").soil, 1, &.{
        .{ .count = 60, .long = .{ 0.06, 0.15 }, .sunk = 1.0, .worn = .{ 0.05, 0.4 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 420, .long = .{ 0.025, 0.06 }, .sunk = 0.8, .worn = .{ 0.05, 0.4 }, .perch = 0.3, .rocks = &.{.sandstone} },
        .{ .count = 2600, .long = .{ 0.010, 0.026 }, .sunk = 0.6, .worn = .{ 0.05, 0.4 }, .perch = 0.3, .rocks = &.{.sandstone} },
        .{ .count = 12000, .long = .{ 0.004, 0.010 }, .sunk = 0.4, .worn = .{ 0.05, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
    });
}
