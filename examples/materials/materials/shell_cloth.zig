//! Shell cloth of a winter jacket: a close weave with a thicker thread every few millimetres that stops tears, softly crumpled.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.24, 0.24 };
/// Dull: a matt nylon mirrors little of what is before it, and its fibres catch light from the side.
pub const finish: material.Finish = .{ .specular = 0.5, .cloth = .{ 0.026, 0.05, 0.022 }, .cloth_roughness = 0.6 };

/// Metres between the thicker threads; a whole number of them to the tile.
const between = 0.006;

pub fn make(m: material.Maker) !material.Surface {
    const cloth = try m.weave(.{ .size = .{ 0.0006, 0.0006 }, .over = 1, .under = 1, .seed = 1 });
    const crumple = try m.noise(.{ .size = .{ 0.050, 0.035 }, .seed = 2, .octaves = 2 });
    const dirt = try m.noise(.{ .size = .{ 0.080, 0.080 }, .seed = 3, .octaves = 4 });
    const out = try m.surface();
    const texel = size[0] / @as(f32, @floatFromInt(m.side));
    for (out.height, out.color, out.roughness, cloth.crest, cloth.id, crumple, dirt, 0..) |*h, *c, *r, up, id, fold, d, i| {
        const x = @as(f32, @floatFromInt(i % m.side)) * texel;
        const y = @as(f32, @floatFromInt(i / m.side)) * texel;
        const off = @min(@abs(@mod(x, between) - between / 2.0), @abs(@mod(y, between) - between / 2.0));
        const rib = 1 - smooth(0.00025, 0.0005, off);
        h.* = 0.00005 * up + 0.00008 * rib + 0.0004 * fold;
        c.* = material.shade(.{ 0.050, 0.125, 0.036 }, (0.7 + 0.3 * up) * (0.97 + 0.06 * id) * (1 + 0.10 * rib) * (1 + 0.02 * d));
        r.* = 0.84 - 0.06 * up;
    }
    return out;
}
