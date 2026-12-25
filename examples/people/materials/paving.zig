//! Concrete slabs, a little worn.
const material = @import("material");

pub const size = .{ 2, 2 };

pub fn make(m: material.Maker) !material.Surface {
    const slabs = try m.tiles(.{ .size = .{ 0.5, 0.5 }, .shift = 0.5, .seed = 1 });
    const wide = try m.noise(.{ .size = .{ 0.4, 0.4 }, .seed = 2, .octaves = 4 });
    const grit = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 3, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, slabs.edge, slabs.id, wide, grit) |*h, *c, *r, edge, id, w, g| {
        const slab = material.smooth(0.002, 0.007, edge);
        h.* = 0.005 * slab + 0.0005 * g + 0.0006 * w;
        c.* = material.shade(material.mix(.{ 0.05, 0.047, 0.042 }, .{ 0.20, 0.19, 0.175 }, slab), 0.85 + 0.2 * id + 0.09 * w + 0.07 * g);
        r.* = 0.88;
    }
    return out;
}
