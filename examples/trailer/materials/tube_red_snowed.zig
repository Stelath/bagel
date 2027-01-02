const material = @import("material");
const bare = @import("tube_red.zig");

pub const size = bare.size;
pub const finish = bare.finish;

pub fn make(m: material.Maker) !material.Surface {
    return bare.lay(m, 0.55);
}
