//! Matt black: the inside of holes, hoses and wires.

const material = @import("material");

pub const size = .{ 0.2, 0.2 };

pub fn make(m: material.Maker) !material.Surface {
    const grain = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 1, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, grain) |*h, *c, *r, g| {
        h.* = 0.00004 * g;
        c.* = material.shade(.{ 0.005, 0.005, 0.0055 }, 1 + 0.15 * g);
        r.* = 0.75;
    }
    return out;
}
