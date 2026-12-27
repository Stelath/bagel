//! Surf wax rubbed on thinly and trodden flat: beads a few millimetres wide and tenths of one high, hardly another white than the varnish, and matt.
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.4, 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const beads = try m.noise(.{ .size = .{ 0.0045, 0.0045 }, .seed = 1, .octaves = 2 });
    const small = try m.noise(.{ .size = .{ 0.0016, 0.0016 }, .seed = 2, .octaves = 2 });
    const worn = try m.noise(.{ .size = .{ 0.06, 0.09 }, .seed = 3, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, beads, small, worn) |*h, *c, *r, b, s, w| {
        const thick = 1 - 0.7 * smooth(0.2, 1.2, w);
        const bead = smooth(-0.3, 0.9, b);
        h.* = thick * (0.0004 * bead + 0.0001 * s * bead);
        c.* = material.shade(material.mix(.{ 0.75, 0.76, 0.74 }, .{ 0.8, 0.81, 0.78 }, bead), 1 - 0.12 * (1 - thick));
        r.* = 0.55 + 0.2 * bead;
    }
    return out;
}
