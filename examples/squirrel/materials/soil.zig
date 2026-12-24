//! Crumbs of dark, damp soil.

const material = @import("material");

pub const size = .{ 0.05, 0.05 };

pub fn make(m: material.Maker) !material.Surface {
    const grain = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 1, .octaves = 5, .gain = 0.7 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, grain) |*h, *c, *r, g| {
        h.* = 0.0003 * g;
        c.* = material.shade(.{ 0.045, 0.031, 0.021 }, 1 + 0.35 * g);
        r.* = 0.95;
    }
    return out;
}
