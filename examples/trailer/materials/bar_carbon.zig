const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.4, 0.4 };
pub const finish: material.Finish = .{ .specular = 1 };

pub fn make(m: material.Maker) !material.Surface {
    const wrap = try m.weave(.{ .size = .{ 0.02, 0.0025 }, .over = 2, .under = 2, .step = 1, .seed = 1 });
    const scuff = try m.noise(.{ .size = .{ 0.10, 0.004 }, .seed = 2, .octaves = 5, .gain = 0.7 });
    const frost = try m.noise(.{ .size = .{ 0.05, 0.012 }, .seed = 3, .octaves = 6, .gain = 0.75 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, wrap.crest, scuff, frost) |*h, *c, *r, up, s, f| {
        const bare = smooth(0.7, 1.9, s);
        const snow = smooth(1.8, 2.2, f);
        h.* = 0.00003 * up - 0.00005 * bare + 0.0005 * snow;
        c.* = material.mix(material.mix(material.shade(.{ 0.022, 0.020, 0.022 }, 0.7 + 0.5 * up), .{ 0.16, 0.12, 0.13 }, 0.6 * bare), .{ 0.80, 0.83, 0.87 }, snow);
        r.* = material.lerp(material.lerp(0.34, 0.55, bare), 0.66, snow);
    }
    return out;
}
