//! A leaflet of wood sorrel: fresh green, folded along a paler rib.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.02, 0.02 };
pub const finish: material.Finish = .{ .through = .{ 1.7, 1.45, 0.6 } };

pub fn make(m: material.Maker) !material.Surface {
    const mottle = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 1, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, mottle, 0..) |*h, *c, *r, k, i| {
        const rib = smooth(0.06, 0.01, @abs(m.place(i)[0] - 0.5));
        h.* = 0.0001 * k;
        c.* = material.shade(material.mix(.{ 0.050, 0.125, 0.016 }, .{ 0.115, 0.225, 0.030 }, 0.7 * rib + 0.15 * k + 0.15), 1);
        r.* = 0.5;
    }
    return out;
}
