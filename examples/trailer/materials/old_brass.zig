//! The same in brass gone dark.

const material = @import("material");
const bare = @import("bare_metal.zig");

pub const size = bare.size;

pub fn make(m: material.Maker) !material.Surface {
    return bare.brushed(m, .{ 0.15, 0.115, 0.05 }, 0.85);
}
