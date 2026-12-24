//! Bare forest soil: dark lumps of rotted leaves with torn scraps of last year's among them.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;

pub const size = .{ 1, 1 };
pub const finish: material.Finish = .{ .vary = 1.7, .specular = 0.25 };

pub fn make(m: material.Maker) !material.Surface {
    const slow = try m.noise(.{ .size = .{ 0.20, 0.20 }, .seed = 1, .octaves = 6, .gain = 0.45 });
    const uneven = try m.noise(.{ .size = .{ 0.03, 0.03 }, .seed = 2, .octaves = 5, .gain = 0.55 });
    const grain = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 3, .octaves = 4, .gain = 0.7 });
    const lumps = try m.cells(.{ .size = .{ 0.014, 0.014 }, .seed = 4, .bend = .{ .x = try m.scale(uneven, 0.004), .y = try m.scale(grain, 0.004) } });
    const torn = try m.noise(.{ .size = .{ 0.016, 0.027 }, .seed = 6, .octaves = 4, .gain = 0.5 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, slow, uneven, grain, lumps.inside, lumps.id, torn) |*h, *c, *r, s, u, g, inside, id, t| {
        h.* = 0.0040 * u + 0.0014 * g + 0.0045 * @sqrt(@min(1.4 * inside, 1)) * id + 0.004 * s;
        const scrap = 0.8 * smooth(1.5, 1.7, t + 0.2 * g);
        const soil = mix(.{ 0.020, 0.0125, 0.0075 }, .{ 0.062, 0.039, 0.023 }, 0.45 + 0.25 * s + 0.22 * u + 0.3 * (id - 0.5));
        c.* = material.shade(mix(soil, mix(.{ 0.14, 0.075, 0.035 }, .{ 0.22, 0.15, 0.08 }, id), scrap), (0.85 + 0.12 * s) * (1 + 0.14 * g));
        r.* = 0.88;
    }
    return out;
}
