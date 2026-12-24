//! A leaf that dried in the sun (oak_leaves.zig).

const material = @import("material");
const leaves = @import("oak_leaves.zig");

pub const size = leaves.size;
pub const finish = leaves.dead;

pub fn make(m: material.Maker) !material.Surface {
    return leaves.paint(m, 7);
}
