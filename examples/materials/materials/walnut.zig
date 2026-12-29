//! One leaf of dark walnut, its grain down the tile, under a clear lacquer: a ski's top, a table, a stock.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.5, 0.5 };
pub const finish: material.Finish = .{ .coat = 0.7, .coat_roughness = 0.2 };

pub fn make(m: material.Maker) !material.Surface {
    // The rings a saw cuts at a slant: long tongues that lie into one another.
    const flow = try m.noise(.{ .size = .{ 0.10, 0.5 }, .seed = 1, .octaves = 2 });
    const cloud = try m.noise(.{ .size = .{ 0.05, 0.25 }, .seed = 2, .octaves = 3 });
    const fibre = try m.noise(.{ .size = .{ 0.0012, 0.08 }, .seed = 3, .octaves = 3 });
    const pores = try m.noise(.{ .size = .{ 0.0012, 0.018 }, .seed = 4, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, flow, cloud, fibre, pores) |*h, *c, *r, f, l, b, p| {
        const at = 5 * f + 0.25 * l;
        const ring = at - @floor(at);
        const late = smooth(0.3, 0.95, ring) * smooth(1, 0.96, ring);
        const pore = smooth(0.9, 1.5, p) * (1 - 0.5 * late);
        h.* = 0.00004 * b - 0.00012 * pore;
        c.* = material.shade(material.mix(.{ 0.150, 0.074, 0.034 }, .{ 0.056, 0.026, 0.013 }, 0.85 * late), (1 + 0.16 * l) * (1 + 0.08 * b) * (1 - 0.55 * pore));
        r.* = 0.55;
    }
    return out;
}
