//! A leaf ready to fall (oak_leaves.zig).

const material = @import("material");
const leaves = @import("oak_leaves.zig");

pub const size = leaves.size;
pub const finish = leaves.live;

pub fn make(m: material.Maker) !material.Surface {
    return leaves.paint(m, 3);
}
