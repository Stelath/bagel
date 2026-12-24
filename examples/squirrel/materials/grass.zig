//! Blades of grass.

const material = @import("material");
const herb = @import("herb.zig");

const it: herb.Herb = .{ .foot = .{ 0.045, 0.085, 0.014 }, .tip = .{ 0.150, 0.185, 0.040 }, .lets = 0.36, .warm = 1.5 };
pub const size = herb.size;
pub const finish = herb.finish(it);

pub fn make(m: material.Maker) !material.Surface {
    return herb.make(m, it);
}
