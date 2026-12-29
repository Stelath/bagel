//! `ochre_way.zig` where a digger has just turned it over and packed it: darker and redder, for no sun has bleached it and no dust lies on it yet.

const material = @import("material");
const trail = @import("stony_trail.zig");

pub const size = .{ 2, 2 };
pub const finish = trail.finish;

pub fn make(m: material.Maker) !material.Surface {
    return trail.laid(m, .{ .dust = .{ 0.292, 0.150, 0.062 }, .earth = .{ 0.195, 0.095, 0.038 }, .rust = .{ 1.05, 0.70, 0.42 } }, 0.25, &.{
        .{ .count = 14, .long = .{ 0.03, 0.08 }, .sunk = 1.1, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 500, .long = .{ 0.006, 0.026 }, .sunk = 0.7, .worn = .{ 0.1, 0.5 }, .perch = 0.2, .rocks = &.{.sandstone} },
        .{ .count = 9000, .long = .{ 0.002, 0.006 }, .sunk = 0.5, .rocks = &.{.sandstone} },
    });
}
