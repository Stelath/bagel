//! A mushroom's stem or a fern's stalk: pale fibres, darker below.

const material = @import("material");

pub const size = .{ 0.03, 0.05 };

pub fn make(m: material.Maker) !material.Surface {
    const fibre = try m.noise(.{ .size = .{ 0.0008, 0.02 }, .seed = 1, .octaves = 3 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (out.height, out.color, out.roughness, fibre) |*h, *c, *r, f| {
        h.* = 0.00005 * f;
        c.* = material.shade(.{ 0.52, 0.42, 0.28 }, 1 + 0.1 * f);
        r.* = 0.7;
    }
    return out;
}
