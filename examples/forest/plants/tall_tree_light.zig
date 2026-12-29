//! The wood's tree (tall_tree.zig) held back by its neighbours: slim, with thin, flat layers of leaves from low down up to where
//! some light is left, as kinds that bear shade have them, and of the lighter, yellower green of a young one.

const plant = @import("plant");
const tree = @import("tree.zig");

pub const materials = tree.dressed(.{ 1.5, 1.25, 1.0 });

pub fn make(p: *plant.Plant) !void {
    try @import("tall_tree.zig").among(p, .{ .wide = 4.4, .bare = .{ 0.2, 0.3 }, .gap = 1.4, .flat = 0.45, .apart = 1 });
}
