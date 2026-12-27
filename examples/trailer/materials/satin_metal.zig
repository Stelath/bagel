//! The same, bead-blasted: a soft pale sheen from all sides.

const material = @import("material");
const bare = @import("bare_metal.zig");

pub const size = bare.size;

pub fn make(m: material.Maker) !material.Surface {
    return bare.brushed(m, .{ 0.38, 0.38, 0.39 }, 0.35);
}
