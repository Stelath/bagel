//! Low heath of the mountains where it is wetter: moss and bilberry still green, more grass, a little rust.

const material = @import("material");
const rust = @import("heath_rust.zig");

pub const size = rust.size;
pub const finish = rust.finish;

pub fn make(m: material.Maker) !material.Surface {
    return rust.grown(m, .{
        .leaf = .{ .{ 0.040, 0.048, 0.010 }, .{ 0.150, 0.175, 0.030 } },
        .other = .{ .{ 0.055, 0.047, 0.012 }, .{ 0.220, 0.165, 0.036 } },
        .grass = .{ .{ 0.110, 0.112, 0.024 }, .{ 0.340, 0.310, 0.090 } },
        .moss = .{ 0.032, 0.040, 0.008 },
        .blades = 3000,
    });
}
