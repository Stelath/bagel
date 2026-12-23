//! Moss from close by: soft cushions of tiny stars, yellow at their tips and dark between.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;

pub const size = .{ 0.4, 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const cushions = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 1, .octaves = 3 });
    const stars = try m.cells(.{ .size = .{ 0.0024, 0.0024 }, .seed = 2 });
    const fine = try m.noise(.{ .size = .{ 0.0016, 0.0016 }, .seed = 3, .octaves = 3, .gain = 0.7 });
    const dry = try m.noise(.{ .size = .{ 0.12, 0.12 }, .seed = 4, .octaves = 4 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (out.height, out.color, out.roughness, cushions, stars.edge, stars.id, fine, dry) |*h, *c, *r, k, edge, id, f, d| {
        const star = smooth(0, 0.8, edge + 0.12 * f);
        h.* = 0.005 * k + 0.0022 * star * (0.5 + id) + 0.0005 * f;
        var green = mix(.{ 0.045, 0.068, 0.011 }, .{ 0.085, 0.125, 0.018 }, star * (0.55 + 0.45 * id) + 0.12 * f);
        green = mix(green, .{ 0.17, 0.155, 0.035 }, 0.55 * star * smooth(0.6, 2, d + 0.4 * f));
        c.* = material.shade(green, 0.85 + 0.2 * smooth(-1.5, 1.5, k));
        r.* = 0.95;
    }
    return out;
}
