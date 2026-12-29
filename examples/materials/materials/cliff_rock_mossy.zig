//! `cliff_rock` under lichen and moss, as on a slope that keeps damp.

const material = @import("material");
const rock = @import("cliff_rock.zig");

pub const size = rock.size;
pub const finish = rock.finish;

pub fn make(m: material.Maker) !material.Surface {
    return rock.weathered(m, .{ .wet = 0.7, .lichen = 1.7, .moss = 1.2, .fresh = 0.7 });
}
