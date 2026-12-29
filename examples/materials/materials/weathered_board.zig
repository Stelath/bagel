//! Sawn boards that have stood outside for years: grey, the soft wood between the rings washed out, short cracks along the
//! grain, stained darker where water runs down. The grain goes down the tile.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;

pub const size = .{ 0.6, 0.6 };
pub const finish: material.Finish = .{ .vary = 0.5, .specular = 0.35 };

pub fn make(m: material.Maker) !material.Surface {
    const sway = try m.noise(.{ .size = .{ 0.12, 0.30 }, .seed = 1, .octaves = 2 });
    const by: material.Bend = .{ .x = try m.scale(sway, 0.007), .y = try m.field() };
    @memset(by.y, 0);
    const years = try m.bend(try m.noise(.{ .size = .{ 0.008, 0.40 }, .seed = 2, .octaves = 2 }), by);
    const fibre = try m.bend(try m.noise(.{ .size = .{ 0.0014, 0.05 }, .seed = 3, .octaves = 3, .gain = 0.7 }), by);
    const stain = try m.noise(.{ .size = .{ 0.05, 0.30 }, .seed = 4, .octaves = 4 });
    const cracks = try m.patches(.{ .density = 90, .size = .{ 0.003, 0.16 }, .smallest = 0.2, .fine = 1.5, .turn = 0.04, .bend = by, .seed = 5 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, years, fibre, stain, cracks.inside) |*h, *c, *r, year, f, s, in| {
        const crack = smooth(0, 0.0010, in);
        const wet = smooth(0.2, 1.8, s);
        h.* = 0.0005 * year + 0.0003 * f - 0.004 * crack;
        c.* = material.shade(mix(mix(.{ 0.120, 0.106, 0.092 }, .{ 0.235, 0.216, 0.192 }, 0.5 + 0.18 * year + 0.20 * f), .{ 0.075, 0.062, 0.050 }, 0.7 * wet), 1 - 0.7 * crack);
        r.* = 0.86;
    }
    return out;
}
