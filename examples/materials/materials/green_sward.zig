//! A hill's short grass in spring, seen from a few metres.

const material = @import("material");
const rust = @import("heath_rust.zig");

pub const size = rust.size;
pub const finish = rust.finish;

pub fn make(m: material.Maker) !material.Surface {
    return rust.grown(m, .{
        .leaf = .{ .{ 0.034, 0.040, 0.010 }, .{ 0.110, 0.122, 0.030 } },
        .other = .{ .{ 0.045, 0.042, 0.012 }, .{ 0.130, 0.115, 0.034 } },
        .grass = .{ .{ 0.075, 0.084, 0.020 }, .{ 0.215, 0.220, 0.066 } },
        .moss = .{ 0.036, 0.040, 0.010 },
        .blades = 14000,
        .long = 0.10,
    });
}
