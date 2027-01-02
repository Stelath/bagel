const material = @import("material");
const trail = @import("stony_trail.zig");

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 1.3, .specular = 0.3 };

pub fn make(m: material.Maker) !material.Surface {
    return trail.laid(m, .{ .dust = .{ 0.250, 0.142, 0.072 }, .earth = .{ 0.155, 0.083, 0.040 }, .rust = .{ 1.15, 0.86, 0.60 }, .coat = -0.15 }, 1, &.{
        .{ .count = 26, .long = .{ 0.09, 0.20 }, .sunk = 1.0, .worn = .{ 0.05, 0.35 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 260, .long = .{ 0.035, 0.09 }, .sunk = 0.7, .worn = .{ 0.05, 0.35 }, .perch = 0.3, .rocks = &.{.sandstone} },
        .{ .count = 2200, .long = .{ 0.012, 0.035 }, .sunk = 0.5, .worn = .{ 0.05, 0.4 }, .perch = 0.3, .rocks = &.{.sandstone} },
        .{ .count = 14000, .long = .{ 0.004, 0.012 }, .sunk = 0.4, .worn = .{ 0.05, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
    });
}
