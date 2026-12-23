//! A mushroom's cap: russet and a little sticky, paler to its rim. Light goes into it (`Finish.skin`).

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.08, 0.05 };

pub fn make(m: material.Maker) !material.Surface {
    const streak = try m.noise(.{ .size = .{ 0.0014, 0.02 }, .seed = 1, .octaves = 3 });
    const patch = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 2, .octaves = 4 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (out.height, out.color, out.roughness, streak, patch, 0..) |*h, *c, *r, s, p, i| {
        const up = 1 - @as(f32, @floatFromInt(i / m.grid.side)) / @as(f32, @floatFromInt(m.grid.side));
        h.* = 0.00004 * s + 0.0001 * p;
        // Below a third is its pale underside.
        const top = material.mix(.{ 0.560, 0.330, 0.140 }, .{ 0.330, 0.110, 0.030 }, smooth(0.4, 0.95, up + 0.06 * p));
        c.* = material.shade(material.mix(.{ 0.62, 0.52, 0.38 }, top, smooth(0.30, 0.36, up)), 1 + 0.07 * s);
        r.* = 0.55;
    }
    return out;
}
