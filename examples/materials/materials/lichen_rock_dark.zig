//! `lichen_rock` where no sun comes: more of the black crust, and only scraps of the pale ones.

const material = @import("material");
const rock = @import("lichen_rock.zig");

pub const size = rock.size;
pub const finish = rock.finish;

pub fn make(m: material.Maker) !material.Surface {
    return rock.grown(m, .{ .black = 3, .brown = 0.35, .ash = 0.45, .green = 0.6, .rings = 0.5, .gold = 0.3 });
}
