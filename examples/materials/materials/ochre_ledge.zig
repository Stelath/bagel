//! Soft sandstone of dry country, laid down in beds a hand thick: the hard ones stand out as rounded ledges, the soft ones
//! have crumbled back between them, a few cracks run through it, and its own dust and dark streaks of old rain lie over all.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 3, 3 };
pub const finish: material.Finish = .{ .vary = 1.0, .specular = 0.35 };

pub fn make(m: material.Maker) !material.Surface {
    const wide = try m.noise(.{ .size = .{ 1.0, 0.7 }, .seed = 1, .octaves = 4 });
    const rough = try m.noise(.{ .size = .{ 0.09, 0.05 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    const other = try m.noise(.{ .size = .{ 0.12, 0.09 }, .seed = 3, .octaves = 5, .gain = 0.55 });
    const grain = try m.noise(.{ .size = .{ 0.005, 0.004 }, .seed = 4, .octaves = 4, .gain = 0.8 });
    const by: material.Bend = .{ .x = try m.scale(rough, 0.02), .y = try m.field() };
    for (by.y, wide, rough) |*y, w, r| y.* = 0.035 * w + 0.004 * r;
    const beds = try m.bend(try m.noise(.{ .size = .{ 3.0, 0.15 }, .seed = 5, .octaves = 3, .gain = 0.6 }), by);
    const thin = try m.bend(try m.noise(.{ .size = .{ 1.0, 0.022 }, .seed = 6, .octaves = 4, .gain = 0.65 }), by);
    const blocks = try m.joints(.{ .size = .{ 1.3, 0.75 }, .seed = 7, .breaks = 2, .whole = 0.45, .lean = 0.4, .bend = .{ .x = try m.scale(other, 0.022), .y = try m.scale(other, 0.012) } });

    var out = try m.surface();
    out.shaped = 0.05;
    const hard = try m.field();
    for (out.height, hard, beds, thin, wide, rough, other, grain, blocks.edge, blocks.open, blocks.out) |*h, *k, b, t, w, r, o, g, edge, open, stands| {
        k.* = smooth(-0.35, 0.25, b + 0.12 * w + 0.10 * o);
        const gap = 1 - smooth(0.002, 0.010 + 0.05 * open, edge + 0.006 * r);
        h.* = 0.075 * k.* + 0.018 * w + 0.10 * stands + (0.0022 + 0.0030 * (1 - k.*)) * t + 0.0050 * r + 0.0004 * g - (0.012 + 0.07 * open) * gap;
    }
    const open = try m.openness(out.height, 0.06);
    const deep = try m.openness(out.height, 0.015);
    // Rain ran down it.
    const ran = try m.bend(try m.noise(.{ .size = .{ 0.10, 1.2 }, .seed = 8, .octaves = 5, .gain = 0.6 }), .{ .x = try m.scale(other, 0.03), .y = try m.scale(other, 0) });
    for (out.color, out.roughness, hard, beds, thin, wide, rough, grain, ran, open, deep, blocks.id) |*c, *q, k, b, t, w, r, g, down, o, d, id| {
        const pale = mix(.{ 0.285, 0.163, 0.074 }, .{ 0.345, 0.212, 0.105 }, smooth(-0.8, 1.4, 0.6 * b + 0.5 * t));
        c.* = mix(.{ 0.225, 0.118, 0.050 }, pale, 0.25 + 0.75 * k);
        c.* = shade(c.*, (0.86 + 0.28 * id) * (1 + 0.03 * t + 0.07 * r + 0.08 * g));
        c.* = mix(c.*, .{ 0.120, 0.066, 0.038 }, 0.55 * k * smooth(0.55, 1.9, down + 0.3 * w));
        // Dust stays wherever it does not run off.
        c.* = mix(c.*, .{ 0.300, 0.172, 0.078 }, 0.60 * smooth(0.98, 0.60, o) + 0.30 * smooth(-0.4, 1.2, w));
        c.* = shade(c.*, (0.72 + 0.28 * smooth(0.15, 0.75, o)) * (0.55 + 0.45 * smooth(0.2, 0.85, d)));
        q.* = 0.90;
    }
    return out;
}
