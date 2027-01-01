const tree = @import("tree.zig");

pub const materials = tree.dressed(.{ 1.5, 1.25, 1.0 });
pub const make = @import("tall_tree.zig").make;
