//! The wood's tree (tall_tree.zig) held back by its neighbours: slim, its small crown up where some light is left, and of the lighter,
//! yellower green of a young one.

const plant = @import("plant");
const tree = @import("tree.zig");

pub const materials = tree.dressed(.{ 1.5, 1.25, 1.0 });

pub fn make(p: *plant.Plant) !void {
    try @import("tall_tree.zig").among(p, 4.4, .{ 0.52, 0.62 });
}
