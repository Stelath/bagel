//! The wood's tree (tall_tree.zig) in a lighter, yellower green: no two trees of a wood are of one green.

const tree = @import("tree.zig");

pub const materials = tree.dressed(.{ 1.5, 1.25, 1.0 });
pub const make = @import("tall_tree.zig").make;
