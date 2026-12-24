//! A leaf of last year, wet through (oak_leaves.zig).

const material = @import("material");
const leaves = @import("oak_leaves.zig");

pub const size = leaves.size;
pub const finish = leaves.dead;

pub fn make(m: material.Maker) !material.Surface {
    return leaves.paint(m, 6);
}
