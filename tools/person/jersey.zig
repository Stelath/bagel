//! The knit of a plain shirt, for `makePerson`.
const std = @import("std");
const material = @import("material");

pub const size = .{ 0.032, 0.032 };
pub const finish: material.Finish = .{ .cloth = .{ 0.05, 0.05, 0.052 }, .cloth_roughness = 0.6, .specular = 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const uneven = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 1, .octaves = 3 });
    const fuzz = try m.noise(.{ .size = .{ 0.0002, 0.0003 }, .seed = 2, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, uneven, fuzz, 0..) |*h, *c, *r, u, f, i| {
        // Columns of stitches 0.8 mm wide, each a V of two threads.
        const p = m.place(i);
        const x = @mod(p[0] * 40, 1) - 0.5;
        const y = @mod(p[1] * 56 + 1.1 * @abs(x), 1) - 0.5;
        const thread = @sqrt(@max(1 - 4 * y * y, 0)) * (1 - 0.75 * material.smooth(0.36, 0.5, @abs(x))) * (1 - 0.5 * material.smooth(0.10, 0.0, @abs(x)));
        h.* = 0.00016 * thread + 0.00002 * f + 0.00002 * u;
        c.* = material.shade(.{ 0.085, 0.098, 0.118 }, 0.5 + 0.55 * thread + 0.05 * u + 0.04 * f);
        r.* = 0.9;
    }
    return out;
}
