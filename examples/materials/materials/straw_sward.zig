//! Grass that a dry summer has bleached to straw, matted down, little else in it.

const material = @import("material");
const rust = @import("heath_rust.zig");

pub const size = rust.size;
pub const finish = rust.finish;

pub fn make(m: material.Maker) !material.Surface {
    return rust.grown(m, .{
        .leaf = .{ .{ 0.090, 0.066, 0.026 }, .{ 0.260, 0.190, 0.082 } },
        .other = .{ .{ 0.075, 0.060, 0.022 }, .{ 0.210, 0.165, 0.066 } },
        .grass = .{ .{ 0.200, 0.150, 0.062 }, .{ 0.460, 0.365, 0.175 } },
        .moss = .{ 0.085, 0.062, 0.028 },
        .blades = 14000,
        .long = 0.13,
    });
}
