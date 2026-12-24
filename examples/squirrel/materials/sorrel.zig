//! Wood sorrel's three hearts.

const material = @import("material");
const herb = @import("herb.zig");

const it: herb.Herb = .{ .foot = .{ 0.050, 0.125, 0.016 }, .tip = .{ 0.115, 0.225, 0.030 }, .lets = 0.46, .warm = 1.55, .rough = 0.42 };
pub const size = herb.size;
pub const finish = herb.finish(it);

pub fn make(m: material.Maker) !material.Surface {
    return herb.make(m, it);
}
