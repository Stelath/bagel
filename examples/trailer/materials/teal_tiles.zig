//! The same in navy with one broad band of teal, sharp at one side and fading at the other.

const material = @import("material");
const dark = @import("dark_tiles.zig");
const smooth = material.smooth;

pub const size = dark.size;

pub fn make(m: material.Maker) !material.Surface {
    const out = try dark.tiled(m, &.{ .{ 0, .{ 0.012, 0.028, 0.055 } }, .{ 0.5, .{ 0.018, 0.05, 0.085 } }, .{ 1, .{ 0.022, 0.08, 0.12 } } }, 0);
    for (out.color, 0..) |*c, i| {
        const at = 1 - m.place(i)[1]; // the image's rows count downwards
        const across = size[1] * (if (at > 0.5) at - 1 else at);
        const band = smooth(-0.42, -0.2, across) * smooth(0.12, 0.08, across);
        c.* = material.mix(c.*, material.shade(.{ 0.004, 0.2, 0.31 }, 0.7 + 6 * c[1]), band);
    }
    return out;
}
