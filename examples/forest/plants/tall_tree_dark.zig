//! The wood's tree (tall_tree.zig) in a darker, bluer green: no two trees of a wood are of one green.

const tree = @import("tree.zig");

pub const materials = tree.dressed(.{ 0.6, 0.8, 0.85 });
pub const make = @import("tall_tree.zig").make;
