//! Matt black: the inside of holes, hoses and wires.

const material = @import("material");

pub const size = .{ 0.2, 0.2 };

pub fn make(m: material.Maker) !material.Surface {
    const grain = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 1, .octaves = 3 });
    // As metal, for it to send back nothing but that: these are holes more often than surfaces.
    var out = try m.surface();
    out.metal = try m.field();
    @memset(out.metal.?, 1);
    for (out.height, out.color, out.roughness, grain) |*h, *c, *r, g| {
        h.* = 0.00004 * g;
        c.* = material.shade(.{ 0.008, 0.009, 0.009 }, 1 + 0.15 * g);
        r.* = 0.9;
    }
    return out;
}
