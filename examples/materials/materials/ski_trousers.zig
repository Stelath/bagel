//! Pale ski trousers, of the same shell as the jacket (shell_cloth.zig).

const material = @import("material");
const shell = @import("shell_cloth.zig");

pub const size = shell.size;
pub const finish: material.Finish = .{ .specular = 0.5, .cloth = .{ 0.05, 0.05, 0.045 }, .cloth_roughness = 0.6 };

pub fn make(m: material.Maker) !material.Surface {
    const out = try shell.make(m);
    for (out.color) |*c| c.* = material.shade(.{ 0.36, 0.34, 0.30 }, c.*[1] / 0.085);
    return out;
}
