//! An acorn's cup: dark between its scales, at the bottom of the image, and pale on their crests, at the top.

const material = @import("material");

pub const size = .{ 0.02, 0.02 };
pub const finish: material.Finish = .{ .cloth = .{ 0.05, 0.04, 0.03 }, .cloth_roughness = 0.6, .specular = 0.5 };

pub fn make(m: material.Maker) !material.Surface {
    const grain = try m.noise(.{ .size = .{ 0.0008, 0.0008 }, .seed = 2, .octaves = 3, .gain = 0.7 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, grain, 0..) |*h, *c, *r, g, i| {
        h.* = 0.00003 * g;
        c.* = material.shade(material.mix(.{ 0.120, 0.082, 0.050 }, .{ 0.700, 0.590, 0.430 }, material.smooth(0.1, 0.95, m.place(i)[1])), 1 + 0.18 * g);
        r.* = 0.85;
    }
    return out;
}
