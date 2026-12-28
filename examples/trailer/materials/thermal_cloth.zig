//! Woven glass cloth, coated and matt, as thermal blankets are covered with; its folds are the mesh's.

const material = @import("material");

pub const size = .{ 0.4, 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    return woven(m, .{ 0.62, 0.605, 0.6 });
}

pub fn woven(m: material.Maker, colour: material.Color) !material.Surface {
    const threads = try m.weave(.{ .size = .{ 0.0025, 0.0025 }, .seed = 1 });
    const creases = try m.cells(.{ .size = .{ 0.045, 0.03 }, .seed = 2, .bend = .{ .x = try m.noise(.{ .size = .{ 0.03, 0.03 }, .seed = 3, .octaves = 3 }), .y = try m.noise(.{ .size = .{ 0.03, 0.03 }, .seed = 4, .octaves = 3 }) } });
    const dirt = try m.noise(.{ .size = .{ 0.13, 0.1 }, .seed = 5, .octaves = 5, .gain = 0.6 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, threads.crest, creases.inside, creases.tilt, dirt) |*h, *c, *r, t, inside, tilt, d| {
        h.* = 0.00002 * t + 0.00015 * material.smooth(0, 0.35, inside) + 0.0004 * tilt;
        c.* = material.mix(colour, material.shade(colour, 0.68), 0.35 * material.smooth(0.2, 2.2, d));
        r.* = 0.82;
    }
    return out;
}
