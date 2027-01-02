const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.6, 0.6 };
pub const finish: material.Finish = .{ .specular = 0.9 };

pub fn make(m: material.Maker) !material.Surface {
    return lay(m, 1.5);
}

pub fn lay(m: material.Maker, bare: f32) !material.Surface {
    const cloth = try m.weave(.{ .size = .{ 0.0012, 0.0012 }, .over = 1, .under = 1, .seed = 1 });
    const crease = try m.noise(.{ .size = .{ 0.022, 0.085 }, .seed = 2, .octaves = 4 });
    const worn = try m.noise(.{ .size = .{ 0.15, 0.15 }, .seed = 3, .octaves = 6, .gain = 0.65 });
    const where = try m.noise(.{ .size = .{ 0.10, 0.075 }, .seed = 4, .octaves = 7, .gain = 0.72 });
    const crumbs = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 5, .octaves = 4, .gain = 0.75 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, cloth.crest, crease, worn, where, crumbs) |*h, *c, *r, up, fold, w, at, grain| {
        const snow = smooth(0, 0.28, at + 0.22 * grain - bare);
        const dust = 0.16 * smooth(-0.9, 0.3, at + 0.5 * grain - bare);
        h.* = 0.00005 * up + 0.0011 * fold + snow * (0.0022 + 0.0007 * grain);
        const dyed = material.shade(.{ 0.33, 0.007, 0.014 }, (0.82 + 0.18 * up) * (1 + 0.10 * w));
        c.* = material.mix(material.mix(dyed, .{ 0.62, 0.60, 0.62 }, dust), .{ 0.84, 0.87, 0.90 }, snow);
        r.* = material.lerp(0.40 + 0.05 * w + 0.5 * dust, 0.66, snow);
    }
    return out;
}
