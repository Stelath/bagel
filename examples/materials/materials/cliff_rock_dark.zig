//! `cliff_rock` where water runs down it most of the year.

const material = @import("material");
const rock = @import("cliff_rock.zig");

pub const size = rock.size;
pub const finish = rock.finish;

pub fn make(m: material.Maker) !material.Surface {
    return rock.weathered(m, .{ .wet = 0.95, .lichen = 0.4, .fresh = 0.6 });
}
