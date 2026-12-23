//! The brick wall grown over with moss from the joints out: one material laid over another.

const material = @import("material");
const wall = @import("brick_wall.zig");
const smooth = material.smooth;

pub const size = wall.size;

pub fn make(m: material.Maker) !material.Surface {
    const under = try wall.make(m);
    const open = try m.openness(under.height, 0.04);
    const spread = try m.noise(.{ .size = .{ 0.45, 0.6 }, .seed = 51, .octaves = 6, .gain = 0.6 });
    const cushions = try m.cells(.{ .size = .{ 0.012, 0.012 }, .seed = 52 });
    const fuzz = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 53, .octaves = 3, .gain = 0.8 });

    const cover = try m.field();
    const moss: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (cover, moss.height, moss.color, moss.roughness, under.height, open, spread, cushions.edge, cushions.id, fuzz) |*k, *h, *c, *r, base, o, s, edge, id, f| {
        k.* = smooth(0.35, 0.75, 0.62 * s + 2.6 * (0.9 - o) + 0.05 * f);
        const dome = smooth(0, 0.9, edge);
        h.* = base + 0.0035 * k.* * (0.4 + dome) + 0.0005 * f;
        c.* = material.shade(material.mix(.{ 0.022, 0.034, 0.006 }, .{ 0.13, 0.17, 0.03 }, 0.65 * dome + 0.35 * id), 1 + 0.25 * f);
        r.* = 0.95;
    }
    return m.layer(under, moss, cover);
}
