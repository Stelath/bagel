const material = @import("material");
const flat = @import("ramp_mat.zig");
pub const size = flat.size;
pub fn make(m: material.Maker) !material.Surface {
    return flat.lay(m, false);
}
