//! Pale granite as a mason split it for a kerb: grains of feldspar, quartz and mica, flat scars, and a century's grime.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 1.7, 1.7 };
pub const finish: material.Finish = .{ .vary = 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const rough = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 1, .octaves = 5, .gain = 0.6 });
    const other = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    const scars = try m.joints(.{ .size = .{ 0.30, 0.22 }, .seed = 3, .breaks = 4, .lean = 0.8, .bend = .{ .x = try m.scale(rough, 0.006), .y = try m.scale(other, 0.006) } });
    const grains = try m.cells(.{ .size = .{ 0.0060, 0.0052 }, .seed = 4, .bend = .{ .x = try m.scale(rough, 0.001), .y = try m.scale(other, 0.001) } });
    const mica = try m.cells(.{ .size = .{ 0.0042, 0.0034 }, .seed = 5 });
    const grime = try m.noise(.{ .size = .{ 0.28, 0.20 }, .seed = 6, .octaves = 6, .gain = 0.65 });
    const out = try m.surface();
    for (out.height, scars.out, rough, grains.id, grains.tilt) |*h, s, r, id, tilt| h.* = 0.10 * s + 0.0016 * r + 0.0005 * id + 0.0004 * tilt;
    const open = try m.openness(out.height, 0.02);
    for (out.color, out.roughness, grains.id, mica.id, mica.inside, grime, open) |*c, *q, id, mid, in, g, o| {
        c.* = material.ramp(id, &.{ .{ 0, .{ 0.18, 0.175, 0.164 } }, .{ 0.4, .{ 0.25, 0.240, 0.222 } }, .{ 0.75, .{ 0.33, 0.312, 0.283 } }, .{ 1, .{ 0.38, 0.362, 0.332 } } });
        c.* = mix(c.*, .{ 0.045, 0.043, 0.04 }, 0.85 * smooth(0.90, 0.93, mid) * smooth(0, 0.2, in));
        c.* = mix(c.*, .{ 0.11, 0.105, 0.085 }, 0.55 * smooth(0.2, 1.9, g + 2.5 * (0.8 - o)));
        q.* = 0.84 + 0.03 * g;
    }
    const where = try m.field();
    for (where, grime) |*w, g| w.* = smooth(0, 1.5, g);
    try m.crust(out, .{ .density = 160, .size = 0.03, .where = where, .colors = .{ .{ 0.03, 0.028, 0.024 }, .{ 0.06, 0.057, 0.047 } }, .rim = .{ 0.07, 0.066, 0.055 }, .rise = 0.0003, .seed = 20 });
    return out;
}
