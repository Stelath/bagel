//! Aluminised film, crumpled and pulled flat again: facets of a few centimetres that each mirror another way, sharp creases between.

const material = @import("material");

pub const size = .{ 0.6, 0.6 };

pub fn make(m: material.Maker) !material.Surface {
    return crumpled(m, .{ 0.86, 0.865, 0.87 }, 0.17);
}

pub fn crumpled(m: material.Maker, colour: material.Color, rough: f32) !material.Surface {
    const bend: material.Bend = .{ .x = try m.noise(.{ .size = .{ 0.06, 0.06 }, .seed = 1, .octaves = 3 }), .y = try m.noise(.{ .size = .{ 0.06, 0.06 }, .seed = 2, .octaves = 3 }) };
    for (bend.x, bend.y) |*x, *y| {
        x.* *= 0.004;
        y.* *= 0.004;
    }
    const large = try m.cells(.{ .size = .{ 0.075, 0.06 }, .seed = 3, .bend = bend });
    const small = try m.cells(.{ .size = .{ 0.022, 0.018 }, .seed = 4, .bend = bend });
    const swell = try m.noise(.{ .size = .{ 0.12, 0.12 }, .seed = 5, .octaves = 2 });
    var out = try m.surface();
    out.metal = try m.field();
    for (out.height, out.color, out.roughness, out.metal.?, large.tilt, large.inside, small.tilt, swell) |*h, *c, *r, *metal, a, inside, b, s| {
        h.* = 0.0035 * a + 0.0007 * b + 0.002 * s + 0.0006 * material.smooth(0, 0.2, inside);
        c.* = colour;
        r.* = rough;
        metal.* = 1;
    }
    return out;
}
