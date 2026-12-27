//! Woven glass cloth, coated and matt, as thermal blankets are covered with; its folds are the mesh's.

const material = @import("material");

pub const size = .{ 0.4, 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const threads = try m.weave(.{ .size = .{ 0.0025, 0.0025 }, .seed = 1 });
    const creases = try m.cells(.{ .size = .{ 0.045, 0.03 }, .seed = 2, .bend = .{ .x = try m.noise(.{ .size = .{ 0.03, 0.03 }, .seed = 3, .octaves = 3 }), .y = try m.noise(.{ .size = .{ 0.03, 0.03 }, .seed = 4, .octaves = 3 }) } });
    const dirt = try m.noise(.{ .size = .{ 0.13, 0.1 }, .seed = 5, .octaves = 5, .gain = 0.6 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, threads.crest, creases.inside, creases.tilt, dirt) |*h, *c, *r, t, inside, tilt, d| {
        h.* = 0.00008 * t + 0.0005 * material.smooth(0, 0.35, inside) + 0.0012 * tilt;
        c.* = material.mix(.{ 0.56, 0.545, 0.515 }, .{ 0.36, 0.34, 0.31 }, 0.35 * material.smooth(0.2, 2.2, d));
        r.* = 0.82;
    }
    return out;
}
