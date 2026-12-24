//! Old heartwood inside a hollow: soft brown fibres, worn smooth where a squirrel goes in and out.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;

pub const size = .{ 0.4, 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const fibre = try m.noise(.{ .size = .{ 0.0025, 0.07 }, .seed = 1, .octaves = 4, .gain = 0.7 });
    const wander = try m.scale(try m.noise(.{ .size = .{ 0.06, 0.1 }, .seed = 5, .octaves = 2 }), 0.006);
    const flow = try m.bend(try m.noise(.{ .size = .{ 0.017, 0.2 }, .seed = 2, .octaves = 3 }), .{ .x = wander, .y = wander });
    const rot = try m.noise(.{ .size = .{ 0.012, 0.03 }, .seed = 3, .octaves = 6, .gain = 0.7 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, fibre, flow, rot) |*h, *c, *r, f, w, k| {
        h.* = 0.0005 * f + 0.0042 * w + 0.0018 * k;
        // Pale on its ridges, dark where it has rotted away.
        const wood = mix(.{ 0.052, 0.030, 0.021 }, .{ 0.300, 0.196, 0.140 }, smooth(-2, 2, w + 0.2 * f + 0.55 * k));
        c.* = material.shade(wood, 1 + 0.12 * f);
        r.* = 0.9;
    }
    return out;
}
