//! The same, anodised nearly black.

const material = @import("material");
const bare = @import("bare_metal.zig");

pub const size = bare.size;

pub fn make(m: material.Maker) !material.Surface {
    return bare.brushed(m, .{ 0.085, 0.087, 0.092 }, 0.6);
}
