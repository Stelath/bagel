//! Yellow-brown earth that a digger has heaped into a jump, and wheels have half trodden smooth.

const material = @import("material");
const trail = @import("stony_trail.zig");

pub const size = .{ 2, 2 };
pub const finish = trail.finish;

pub fn make(m: material.Maker) !material.Surface {
    return trail.laid(m, .{ .dust = .{ 0.262, 0.150, 0.068 }, .earth = .{ 0.180, 0.100, 0.044 }, .rust = .{ 1.15, 0.92, 0.70 } }, 0.6, &.{
        .{ .count = 24, .long = .{ 0.02, 0.06 }, .sunk = 1.0, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 420, .long = .{ 0.008, 0.022 }, .sunk = 0.7, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 9000, .long = .{ 0.002, 0.007 }, .sunk = 0.5, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
    });
}
