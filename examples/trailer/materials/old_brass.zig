//! The same in brass gone dark.

const material = @import("material");
const bare = @import("bare_metal.zig");

pub const size = bare.size;

pub fn make(m: material.Maker) !material.Surface {
    return bare.brushed(m, .{ 0.07, 0.055, 0.025 }, 0.85);
}
