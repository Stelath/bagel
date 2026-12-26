//! A wall painted grey for portraits: the roller's grain over a hand's unevenness.
const material = @import("material");

pub const size = .{ 1, 1 };

pub fn make(m: material.Maker) !material.Surface {
    const wide = try m.noise(.{ .size = .{ 0.33, 0.25 }, .seed = 1, .octaves = 3 });
    const grain = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 2, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, wide, grain) |*h, *c, *r, w, g| {
        h.* = 0.0006 * w + 0.00007 * g;
        c.* = material.shade(.{ 0.105, 0.108, 0.112 }, 1 + 0.10 * w + 0.03 * g);
        r.* = 0.85;
    }
    return out;
}
