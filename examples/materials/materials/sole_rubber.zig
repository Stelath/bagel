//! Rubber of a shoe's sole: off-white, fine grained, scuffed grey.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.16, 0.16 };

pub fn make(m: material.Maker) !material.Surface {
    const grain = try m.noise(.{ .size = .{ 0.0006, 0.0006 }, .seed = 1, .octaves = 2 });
    const scuffs = try m.ranked(try m.noise(.{ .size = .{ 0.016, 0.005 }, .seed = 2, .octaves = 5 }));
    const dust = try m.noise(.{ .size = .{ 0.045, 0.045 }, .seed = 3, .octaves = 4 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, grain, scuffs, dust) |*h, *c, *r, g, s, d| {
        const worn = smooth(0.70, 0.95, s);
        h.* = 0.00003 * g - 0.00005 * worn;
        c.* = material.shade(material.mix(.{ 0.62, 0.59, 0.53 }, .{ 0.26, 0.23, 0.20 }, 0.7 * worn), 1 + 0.12 * d);
        r.* = 0.72 + 0.12 * worn;
    }
    return out;
}
