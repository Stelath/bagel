//! The leaflets of a moss's shoots.

const material = @import("material");
const herb = @import("herb.zig");

const it: herb.Herb = .{ .foot = .{ 0.034, 0.052, 0.006 }, .tip = .{ 0.270, 0.310, 0.045 }, .lets = 0.34, .rough = 0.8 };
pub const size = herb.size;
pub const finish = herb.finish(it);

pub fn make(m: material.Maker) !material.Surface {
    return herb.make(m, it);
}
