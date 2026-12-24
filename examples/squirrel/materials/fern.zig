//! A fern's leaflets.

const material = @import("material");
const herb = @import("herb.zig");

const it: herb.Herb = .{ .foot = .{ 0.110, 0.175, 0.012 }, .tip = .{ 0.165, 0.245, 0.016 }, .lets = 0.50, .warm = 1.6 };
pub const size = herb.size;
pub const finish = herb.finish(it);

pub fn make(m: material.Maker) !material.Surface {
    return herb.make(m, it);
}
