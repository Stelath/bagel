//! A pane with nothing lit behind it.

const material = @import("material");

pub const size = .{ 0.2, 0.2 };

pub fn make(m: material.Maker) !material.Surface {
    const out = try m.surface();
    @memset(out.height, 0);
    @memset(out.color, .{ 0.006, 0.007, 0.008 });
    @memset(out.roughness, 0.07);
    return out;
}
