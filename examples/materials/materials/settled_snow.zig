//! Snow that fell without wind and has settled: soft and even, with shallow dents where crumbs sank into it, and a fine grain.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.8, 0.8 };
pub const finish: material.Finish = .{ .vary = 0.8, .specular = 0.5, .skin = .{ 0.10, 0.11, 0.12 }, .skin_depth = 0.03 };

pub fn make(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.20, 0.16 }, .seed = 1, .octaves = 2 });
    const dents = try m.noise(.{ .size = .{ 0.046, 0.040 }, .seed = 2, .octaves = 2, .gain = 0.4 });
    const where = try m.noise(.{ .size = .{ 0.12, 0.10 }, .seed = 3, .octaves = 3, .gain = 0.6 });
    const crust = try m.noise(.{ .size = .{ 0.0065, 0.0055 }, .seed = 4, .octaves = 3, .gain = 0.7 });
    const grain = try m.noise(.{ .size = .{ 0.0018, 0.0018 }, .seed = 5, .octaves = 3, .gain = 0.9 });
    const out = try m.surface();
    for (out.height, swell, dents, where, crust, grain) |*h, s, d, w, c, g| {
        h.* = 0.0045 * s - 0.0028 * smooth(0.1, 1.8, d) * smooth(-0.6, 0.9, w) + 0.0012 * d + 0.00010 * c * smooth(0.8, -0.9, w) + 0.00004 * g;
    }
    const near = try m.openness(out.height, 0.006);
    const far = try m.openness(out.height, 0.04);
    for (out.color, out.roughness, near, far, grain) |*c, *r, n, f, g| {
        // Light goes on through it, so a hollow is hardly darker, and bluer; its shade is the light's to draw.
        const dark = 0.05 * (1 - smooth(0.2, 0.9, n)) + 0.12 * (1 - smooth(0.4, 1, f));
        c.* = shade(mix(.{ 0.87, 0.89, 0.91 }, .{ 0.64, 0.70, 0.76 }, dark), 1 + 0.012 * g);
        r.* = 0.64;
    }
    return out;
}
