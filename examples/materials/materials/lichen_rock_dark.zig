//! `lichen_rock` where no sun comes: more of the black crust, and only scraps of the pale ones.

const material = @import("material");
const rock = @import("lichen_rock.zig");

pub const size = rock.size;
pub const finish = rock.finish;

pub fn make(m: material.Maker) !material.Surface {
    const out = try rock.grown(m, .{ .black = 4, .brown = 0.35, .ash = 0.22, .green = 0.6, .rings = 0.35, .gold = 0.3 });
    for (out.color) |*c| c.* = material.shade(c.*, 0.65);
    return out;
}
