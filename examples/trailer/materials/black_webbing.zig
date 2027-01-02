const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.1, 0.1 };
pub const finish: material.Finish = .{ .specular = 0.5, .cloth = .{ 0.02, 0.02, 0.022 }, .cloth_roughness = 0.6 };

pub fn make(m: material.Maker) !material.Surface {
    const cloth = try m.weave(.{ .size = .{ 0.0014, 0.0022 }, .over = 2, .under = 2, .step = 1, .seed = 1 });
    const powder = try m.noise(.{ .size = .{ 0.011, 0.011 }, .seed = 2, .octaves = 6, .gain = 0.75 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, cloth.crest, cloth.id, powder) |*h, *c, *r, up, id, p| {
        const snow = smooth(2.2, 2.7, p);
        h.* = 0.00025 * up + 0.0004 * snow;
        c.* = material.mix(material.shade(.{ 0.022, 0.022, 0.025 }, (0.55 + 0.45 * up) * (0.85 + 0.3 * id)), .{ 0.80, 0.83, 0.86 }, snow);
        r.* = 0.72;
    }
    return out;
}
