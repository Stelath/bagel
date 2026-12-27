//! Resin over white foam, sanded and varnished: hardly any relief but the dents of heels and knees, and fine scratches.
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.4, 0.4 };
pub const finish: material.Finish = .{ .coat = 1, .coat_roughness = 0.08 };

pub fn make(m: material.Maker) !material.Surface {
    const dents = try m.noise(.{ .size = .{ 0.11, 0.14 }, .seed = 1, .octaves = 1 });
    const stain = try m.noise(.{ .size = .{ 0.13, 0.2 }, .seed = 2, .octaves = 5 });
    const scratches = try m.ranked(try m.noise(.{ .size = .{ 0.0012, 0.12 }, .seed = 3, .octaves = 2 }));
    const out = try m.surface();
    for (out.height, out.color, out.roughness, dents, stain, scratches) |*h, *c, *r, d, s, x| {
        const scratch = smooth(0.985, 1, x);
        h.* = -0.0011 * smooth(0.5, 1.4, d) - 0.00002 * scratch;
        c.* = material.shade(material.mix(.{ 0.8, 0.81, 0.79 }, .{ 0.7, 0.68, 0.6 }, smooth(0.6, 1.8, s)), 1 - 0.1 * scratch);
        r.* = 0.5;
    }
    return out;
}
