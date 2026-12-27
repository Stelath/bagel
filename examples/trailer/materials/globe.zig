//! shortcut: sea and cloud painted on the small globe that stands in for the planet; goes when the sky draws one.

const material = @import("material");
const smooth = material.smooth;

/// A metre is 45 km.
pub const size = .{ 242.5, 242.5 };

pub fn make(m: material.Maker) !material.Surface {
    const bend: material.Bend = .{ .x = try m.noise(.{ .size = .{ 26, 26 }, .seed = 1, .octaves = 4 }), .y = try m.noise(.{ .size = .{ 26, 26 }, .seed = 2, .octaves = 4 }) };
    for (bend.x, bend.y) |*x, *y| {
        x.* *= 5;
        y.* *= 5;
    }
    const fronts = try m.bend(try m.noise(.{ .size = .{ 30, 14 }, .seed = 3, .octaves = 3, .gain = 0.55 }), bend);
    const wisps = try m.bend(try m.noise(.{ .size = .{ 5, 2 }, .seed = 4, .octaves = 7, .gain = 0.68 }), bend);
    const out = try m.surface();
    for (out.height, out.color, out.roughness, fronts, wisps) |*h, *c, *r, f, w| {
        const cloud = smooth(-0.1, 1.7, 0.75 * f + 0.6 * w);
        h.* = 0.02 * cloud;
        c.* = material.mix(.{ 0.0093, 0.0285, 0.085 }, .{ 0.236, 0.242, 0.254 }, cloud);
        r.* = 0.9;
    }
    return out;
}
