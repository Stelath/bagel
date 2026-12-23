//! Old heartwood inside a hollow: soft brown fibres, worn smooth where a squirrel goes in and out.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;

pub const size = .{ 0.4, 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const fibre = try m.noise(.{ .size = .{ 0.0025, 0.07 }, .seed = 1, .octaves = 4, .gain = 0.7 });
    const flow = try m.noise(.{ .size = .{ 0.03, 0.2 }, .seed = 2, .octaves = 3 });
    const rot = try m.noise(.{ .size = .{ 0.03, 0.05 }, .seed = 3, .octaves = 5, .gain = 0.6 });
    const pits = try m.cells(.{ .size = .{ 0.012, 0.03 }, .seed = 4 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (out.height, out.color, out.roughness, fibre, flow, rot, pits.edge, pits.id) |*h, *c, *r, f, w, k, edge, id| {
        const pit = smooth(0.75, 0.95, id) * smooth(0.1, 0.4, edge);
        h.* = 0.0006 * f + 0.002 * w + 0.0012 * k - 0.002 * pit;
        var wood = mix(.{ 0.115, 0.060, 0.028 }, .{ 0.300, 0.185, 0.095 }, smooth(-1.6, 1.8, w + 0.5 * f));
        wood = mix(wood, .{ 0.045, 0.026, 0.015 }, 0.7 * smooth(0.4, 1.8, k));
        c.* = material.shade(wood, (1 + 0.14 * f) * (1 - 0.5 * pit));
        r.* = 0.88;
    }
    return out;
}
