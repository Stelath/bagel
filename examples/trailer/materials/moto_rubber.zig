//! Rubber of grips and hoses and the vinyl of a bar's pad: black, dull and dusty.

const material = @import("material");
const plastic = @import("moto_plastic.zig");

pub const size = plastic.size;
pub const finish: material.Finish = .{ .vary = 0.5, .specular = 0.5 };

pub fn make(m: material.Maker) !material.Surface {
    return plastic.lay(m, .{ 0.012, 0.0115, 0.011 }, 0.55, 0.025);
}
