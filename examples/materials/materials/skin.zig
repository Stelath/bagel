//! Skin from close by: furrows between small plates, pores, freckles, blood nearer the surface in places. The light that
//! spreads beneath and the oil on top are its `Finish`.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.25, 0.25 };
pub const finish: material.Finish = .{ .skin = .{ 0.55, 0.2, 0.12 }, .skin_depth = 0.4, .coat = 0.35, .coat_roughness = 0.42, .vary = 0.3 };

pub fn make(m: material.Maker) !material.Surface {
    const plates = try m.cells(.{ .size = .{ 0.0032, 0.0026 }, .seed = 1 });
    const fine = try m.cells(.{ .size = .{ 0.0014, 0.0014 }, .seed = 2 });
    const pores = try m.cells(.{ .size = .{ 0.005, 0.005 }, .seed = 3 });
    const blood = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 4, .octaves = 4 });
    const spots = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 5, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, plates.inside, fine.inside, pores.inside, blood, spots) |*h, *c, *r, plate, f, pore, b, s| {
        const hole = smooth(0.62, 0.85, pore);
        h.* = 0.00010 * smooth(0, 0.35, plate) + 0.00004 * smooth(0, 0.4, f) - 0.00016 * hole;
        var tone = material.mix(.{ 0.47, 0.26, 0.17 }, .{ 0.47, 0.20, 0.13 }, smooth(-1.5, 1.8, b));
        tone = material.mix(tone, .{ 0.33, 0.15, 0.08 }, 0.55 * smooth(1.7, 2.3, s));
        c.* = material.shade(tone, 1 - 0.22 * hole);
        r.* = 0.55;
    }
    return out;
}
