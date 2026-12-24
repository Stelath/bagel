//! Crushed velvet: a nearly black red whose pile lies this way and that; the light at its edges is its `Finish`.

const material = @import("material");

pub const size = .{ 0.6, 0.6 };
pub const finish: material.Finish = .{ .cloth = .{ 0.55, 0.12, 0.16 }, .cloth_roughness = 0.45 };

pub fn make(m: material.Maker) !material.Surface {
    const crush = try m.noise(.{ .size = .{ 0.12, 0.07 }, .seed = 1, .octaves = 3, .gain = 0.4 });
    const pile = try m.noise(.{ .size = .{ 0.0015, 0.002 }, .seed = 2, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, crush, pile) |*h, *c, *r, k, p| {
        h.* = 0.0012 * k + 0.0001 * p;
        c.* = material.shade(.{ 0.085, 0.006, 0.012 }, 1 + 0.18 * p + 0.12 * k);
        r.* = 0.95;
    }
    return out;
}
