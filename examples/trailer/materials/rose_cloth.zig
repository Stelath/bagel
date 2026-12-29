//! The same cloth as `thermal_cloth`, uncoated: a dull rose.

const material = @import("material");
const cloth = @import("thermal_cloth.zig");

pub const size = cloth.size;

pub fn make(m: material.Maker) !material.Surface {
    return cloth.woven(m, .{ 0.36, 0.285, 0.29 });
}
