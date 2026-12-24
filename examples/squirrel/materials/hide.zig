//! A squirrel's skin under its fur and on its pads: creased and a little damp.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.02, 0.02 };
pub const finish: material.Finish = .{ .specular = 0.7 };

pub fn make(m: material.Maker) !material.Surface {
    const pores = try m.cells(.{ .size = .{ 0.0006, 0.0006 }, .seed = 1 });
    const blotch = try m.noise(.{ .size = .{ 0.005, 0.005 }, .seed = 2, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, pores.inside, blotch) |*h, *c, *r, edge, b| {
        const bump = smooth(0, 0.5, edge);
        h.* = 0.00005 * bump;
        c.* = material.shade(material.mix(.{ 0.240, 0.150, 0.112 }, .{ 0.430, 0.300, 0.230 }, smooth(-1.5, 1.5, b)), 0.75 + 0.25 * bump);
        r.* = 0.6;
    }
    return out;
}
