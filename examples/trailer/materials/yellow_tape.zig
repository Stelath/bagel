//! Yellow polyimide tape and marks.

const material = @import("material");

pub const size = .{ 0.2, 0.2 };

pub fn make(m: material.Maker) !material.Surface {
    const wrinkle = try m.noise(.{ .size = .{ 0.02, 0.006 }, .seed = 1, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, wrinkle) |*h, *c, *r, w| {
        h.* = 0.00012 * w;
        c.* = material.shade(.{ 0.4, 0.33, 0.014 }, 1 + 0.06 * w);
        r.* = 0.4;
    }
    return out;
}
