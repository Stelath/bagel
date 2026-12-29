//! Pale ski trousers, of the same shell as the jacket (shell_cloth.zig), with a breath of powder on them.

const material = @import("material");
const shell = @import("shell_cloth.zig");

pub const size = shell.size;
pub const finish: material.Finish = .{ .specular = 0.5, .cloth = .{ 0.05, 0.05, 0.045 }, .cloth_roughness = 0.6 };

pub fn make(m: material.Maker) !material.Surface {
    const out = try shell.make(m);
    const where = try m.noise(.{ .size = .{ 0.11, 0.09 }, .seed = 61, .octaves = 2 });
    const powder = try m.noise(.{ .size = .{ 0.012, 0.010 }, .seed = 62, .octaves = 4, .gain = 0.7 });
    for (out.color, where, powder) |*c, w, p| {
        c.* = material.mix(material.shade(.{ 0.40, 0.35, 0.295 }, c.*[1] / 0.125), .{ 0.80, 0.82, 0.84 }, 0.12 * material.smooth(0.8, 2.6, p + 0.8 * w));
    }
    return out;
}
