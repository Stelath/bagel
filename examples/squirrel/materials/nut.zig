//! An acorn's shell: fine stripes down it, green gone to brown, paler where the cup sat. Its polish is its coat.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.055, 0.03 };

pub fn make(m: material.Maker) !material.Surface {
    const stripe = try m.noise(.{ .size = .{ 0.0012, 0.03 }, .seed = 1, .octaves = 3 });
    const blush = try m.noise(.{ .size = .{ 0.018, 0.015 }, .seed = 2, .octaves = 3 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (out.height, out.color, out.roughness, stripe, blush, 0..) |*h, *c, *r, s, b, i| {
        const up = 1 - @as(f32, @floatFromInt(i / m.grid.side)) / @as(f32, @floatFromInt(m.grid.side));
        h.* = 0.00003 * s;
        const shell = material.mix(.{ 0.300, 0.130, 0.034 }, .{ 0.200, 0.180, 0.045 }, smooth(-0.2, 1.8, b + 0.5 * (1 - up)));
        c.* = material.shade(material.mix(shell, .{ 0.42, 0.30, 0.16 }, smooth(0.35, 0.2, up)), 1 + 0.13 * s);
        r.* = 0.7;
    }
    return out;
}
