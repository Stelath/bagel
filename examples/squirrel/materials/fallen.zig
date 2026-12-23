//! The oak leaves for meshes that have a leaf's own outline.

const material = @import("material");
const oak_leaves = @import("oak_leaves.zig");

pub const size = oak_leaves.size;

pub fn make(m: material.Maker) !material.Surface {
    var leaves = try oak_leaves.make(m);
    leaves.opacity = null;
    // Lying flat, they would mirror the sky.
    for (leaves.roughness) |*r| r.* = @max(r.*, 0.8);
    return leaves;
}
