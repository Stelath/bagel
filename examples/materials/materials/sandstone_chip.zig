const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.5, 0.5 };
pub const finish: material.Finish = .{ .specular = 0.35 };

pub fn make(m: material.Maker) !material.Surface {
    const broad = try m.noise(.{ .size = .{ 0.10, 0.08 }, .seed = 1, .octaves = 4 });
    const beds = try m.noise(.{ .size = .{ 0.25, 0.009 }, .seed = 2, .octaves = 4, .gain = 0.6 });
    const rough = try m.noise(.{ .size = .{ 0.018, 0.014 }, .seed = 3, .octaves = 5, .gain = 0.6 });
    const grain = try m.noise(.{ .size = .{ 0.0016, 0.0016 }, .seed = 4, .octaves = 3, .gain = 0.8 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, broad, beds, rough, grain) |*h, *c, *q, w, b, r, g| {
        h.* = 0.0010 * w + 0.0005 * b + 0.0011 * r + 0.00012 * g;
        c.* = mix(.{ 0.255, 0.150, 0.080 }, .{ 0.400, 0.262, 0.158 }, smooth(-1.3, 1.2, 0.7 * w + 0.4 * b + 0.3 * r));
        c.* = shade(mix(c.*, .{ 0.345, 0.195, 0.098 }, 0.6 * smooth(0.1, 1.3, w - 0.4 * r)), 1 + 0.07 * g + 0.05 * r);
        q.* = 0.90;
    }
    return out;
}
