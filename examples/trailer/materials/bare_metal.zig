//! Bare aluminium, brushed one way and handled.

const material = @import("material");

pub const size = .{ 0.4, 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    return brushed(m, .{ 0.62, 0.615, 0.6 }, 1);
}

pub fn brushed(m: material.Maker, colour: material.Color, metal: f32) !material.Surface {
    const hair = try m.noise(.{ .size = .{ 0.08, 0.0012 }, .seed = 1, .octaves = 3, .gain = 0.7 });
    const stain = try m.noise(.{ .size = .{ 0.07, 0.07 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    var out = try m.surface();
    out.metal = try m.field();
    @memset(out.metal.?, metal);
    for (out.height, out.color, out.roughness, hair, stain) |*h, *c, *r, x, s| {
        h.* = 0.000004 * x;
        c.* = material.shade(colour, 1 - 0.12 * material.smooth(-0.5, 2, s) + 0.02 * x);
        r.* = 0.36 + 0.015 * s + 0.01 * x;
    }
    return out;
}
