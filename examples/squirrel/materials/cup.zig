//! An acorn's cup: rows of small scales.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.03, 0.02 };

pub fn make(m: material.Maker) !material.Surface {
    const scales = try m.tiles(.{ .size = .{ 0.0022, 0.0013 }, .lay = .hexagons, .seed = 1 });
    const grain = try m.noise(.{ .size = .{ 0.0006, 0.0006 }, .seed = 2, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, scales.edge, scales.id, grain) |*h, *c, *r, edge, id, g| {
        const scale = smooth(-0.0001, 0.0003, edge);
        h.* = 0.0004 * scale + 0.00002 * g;
        c.* = material.shade(material.mix(.{ 0.250, 0.190, 0.125 }, .{ 0.660, 0.560, 0.420 }, scale * (0.7 + 0.3 * id)), 1 + 0.1 * g);
        r.* = 0.85;
    }
    return out;
}
