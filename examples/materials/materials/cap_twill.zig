//! Black cotton twill of a cap, its ribs steep, bleached by the sun where they stand up.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.086, 0.086 };
pub const finish: material.Finish = .{ .specular = 0.3, .cloth = .{ 0.03, 0.03, 0.03 }, .cloth_roughness = 0.7 };

pub fn make(m: material.Maker) !material.Surface {
    // Threads down twice as close as those across, over three and under one: ribs 0.6 mm apart, 63 degrees up.
    const threads = try m.weave(.{ .size = .{ size[0] / 512.0, size[1] / 256.0 }, .over = 3, .under = 1, .seed = 1 });
    const slub = try m.noise(.{ .size = .{ 0.0004, 0.012 }, .seed = 2, .octaves = 3 });
    const faded = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 3, .octaves = 4 });
    const lint = try m.noise(.{ .size = .{ 0.0012, 0.0012 }, .seed = 4, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, threads.crest, threads.id, threads.down, slub, faded, lint) |*h, *c, *r, up, id, down, s, f, l| {
        const rib = up * down;
        h.* = 0.00012 * up * (0.4 + 0.6 * down) + 0.00001 * s;
        const sun = smooth(0.45, 1, rib) * (0.85 + 0.15 * smooth(-1, 1, f));
        c.* = material.mix(.{ 0.009, 0.009, 0.010 }, .{ 0.048, 0.046, 0.045 }, sun);
        c.* = material.shade(c.*, (0.95 + 0.10 * id) * (1 + 0.05 * s + 0.12 * smooth(1.6, 2.6, l)));
        r.* = 0.9;
    }
    return out;
}
