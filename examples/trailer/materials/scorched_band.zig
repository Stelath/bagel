//! A metal flange whose coat has been heated through: rust brown, orange and slate in patches, rubbed bright on its edges.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 1, 0.25 };

pub fn make(m: material.Maker) !material.Surface {
    const wide = try m.noise(.{ .size = .{ 0.125, 0.0625 }, .seed = 1, .octaves = 5, .gain = 0.5 });
    const other = try m.noise(.{ .size = .{ 0.1, 0.05 }, .seed = 2, .octaves = 4, .gain = 0.55 });
    const fine = try m.noise(.{ .size = .{ 0.006, 0.004 }, .seed = 3, .octaves = 3, .gain = 0.7 });
    const pieces = try m.patches(.{ .density = 250, .size = .{ 0.016, 0.06 }, .corners = 0.8, .turn = 0.15, .seed = 4 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, wide, other, fine, pieces.inside, pieces.id) |*h, *c, *r, w, o, f, inside, id| {
        const base = material.ramp(@max(0, 0.5 + 0.2 * w + 0.07 * f), &.{ .{ 0, .{ 0.05, 0.03, 0.022 } }, .{ 0.35, .{ 0.16, 0.075, 0.035 } }, .{ 0.6, .{ 0.3, 0.13, 0.045 } }, .{ 0.85, .{ 0.42, 0.2, 0.06 } }, .{ 1, .{ 0.4, 0.33, 0.27 } } });
        const slate = smooth(0, 1.2, o);
        const flake = smooth(0, 0.002, inside) * smooth(0.45, 0.5, id);
        c.* = material.shade(material.mix(material.mix(base, .{ 0.13, 0.12, 0.115 }, 0.75 * slate), .{ 0.34, 0.31, 0.28 }, 0.4 * flake), 0.38);
        h.* = 0.00025 * w + 0.00007 * f + 0.0004 * flake;
        r.* = 0.68 + 0.06 * f - 0.12 * flake;
    }
    return out;
}
