//! The wood's tree (tall_tree.zig) that outgrew its neighbours: a thick trunk, a wide deep crown, and a darker, bluer green.

const plant = @import("plant");
const tree = @import("tree.zig");

pub const materials = tree.dressed(.{ 0.6, 0.8, 0.85 });

pub fn make(p: *plant.Plant) !void {
    try @import("tall_tree.zig").among(p, 6.8, .{ 0.28, 0.38 });
}
