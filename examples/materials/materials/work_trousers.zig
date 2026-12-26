//! Dark canvas of work trousers: a heavy twill whose threads have faded where they stand up, with dry dust lying between them.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.30, 0.30 };
pub const finish: material.Finish = .{ .specular = 0.3, .cloth = .{ 0.05, 0.047, 0.042 }, .cloth_roughness = 0.75, .vary = 0.3 };

pub fn make(m: material.Maker) !material.Surface {
    const threads = try m.weave(.{ .size = .{ size[0] / 512.0, size[1] / 448.0 }, .over = 2, .under = 1, .seed = 1 });
    const slub = try m.noise(.{ .size = .{ 0.0007, 0.016 }, .seed = 2, .octaves = 3 });
    const rub = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 3, .octaves = 4 });
    const lies = try m.noise(.{ .size = .{ 0.13, 0.15 }, .seed = 4, .octaves = 7, .gain = 0.75 });
    const grit = try m.noise(.{ .size = .{ 0.0011, 0.0011 }, .seed = 6, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, threads.crest, threads.id, threads.down, slub, rub, lies, grit) |*h, *c, *r, up, id, down, s, b, d, g| {
        h.* = 0.00022 * up + 0.00003 * s;
        const bleached = 0.16 * id + 0.24 * smooth(0.55, 1, up) * smooth(-2, 2, b);
        c.* = shade(mix(mix(.{ 0.015, 0.015, 0.016 }, .{ 0.020, 0.019, 0.018 }, down), .{ 0.100, 0.096, 0.090 }, bleached), (0.45 + 0.55 * up) * (1 + 0.10 * s));
        // From a fifth of it to half, first in the hollows of the weave.
        const dust = (0.14 + 0.30 * smooth(-2.2, 2.6, d)) * (1.3 - 0.9 * smooth(0.3, 1, up)) + 0.2 * smooth(1.8, 2.6, g);
        c.* = mix(c.*, .{ 0.215, 0.170, 0.120 }, @min(dust, 0.8));
        r.* = 0.9 + 0.06 * dust;
    }
    return out;
}
