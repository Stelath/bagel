//! A moss shoot or a blade of grass, paler to its tip. Its mesh has its shape.

const material = @import("material");

pub const size = .{ 0.01, 0.01 };

pub fn make(m: material.Maker) !material.Surface {
    const fibre = try m.noise(.{ .size = .{ 0.0006, 0.005 }, .seed = 1, .octaves = 3 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    const side: f32 = @floatFromInt(m.grid.side);
    for (out.height, out.color, out.roughness, fibre, 0..) |*h, *c, *r, f, i| {
        const x = @abs(2 * (@as(f32, @floatFromInt(i % m.grid.side)) + 0.5) / side - 1);
        const up = 1 - (@as(f32, @floatFromInt(i / m.grid.side)) + 0.5) / side;
        h.* = 0.0003 * (1 - x) + 0.00004 * f;
        c.* = material.shade(material.mix(.{ 0.030, 0.050, 0.008 }, .{ 0.150, 0.190, 0.032 }, up), 1 + 0.1 * f);
        r.* = 0.95;
    }
    return out;
}
