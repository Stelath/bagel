//! Banded rock of a mountain's roadside, split along its joints into sharp blocks: old faces purple-brown and ribbed by its
//! layers, fresh ones pale, dark where water runs down and in the gaps.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 4, 4 };
pub const finish: material.Finish = .{ .vary = 0.6, .specular = 0.6 };

/// How much of each it has, 1 for what this rock has.
pub const Weather = struct { wet: f32 = 1, lichen: f32 = 1, moss: f32 = 1, fresh: f32 = 1, layers: f32 = 1 };

pub fn make(m: material.Maker) !material.Surface {
    return weathered(m, .{});
}

pub fn weathered(m: material.Maker, much: Weather) !material.Surface {
    const wide = try m.noise(.{ .size = .{ 0.9, 0.7 }, .seed = 1, .octaves = 4 });
    const rough = try m.noise(.{ .size = .{ 0.07, 0.05 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    const other = try m.noise(.{ .size = .{ 0.11, 0.08 }, .seed = 3, .octaves = 5, .gain = 0.55 });
    const by: material.Bend = .{ .x = try m.field(), .y = try m.field() };
    for (by.x, by.y, wide, rough, other) |*x, *y, w, r, o| {
        x.* = 0.022 * w + 0.004 * r;
        y.* = -0.018 * w + 0.004 * o;
    }
    const blocks = try m.joints(.{ .size = .{ 1.6, 1.1 }, .seed = 4, .breaks = 6, .whole = 0.2, .lean = 0.45, .bend = by });
    // Each block shows the layers at another height, and slants them.
    const bed: material.Bend = .{ .x = try m.scale(rough, 0.004), .y = try m.field() };
    for (bed.y, wide, rough, blocks.id, blocks.out) |*y, w, r, id, out| y.* = 0.05 * w + 0.0022 * r + 0.3 * id + 0.35 * out;
    const bands = try m.bend(try m.noise(.{ .size = .{ 1.6, 0.10 }, .seed = 5, .octaves = 5, .gain = 0.55 }), bed);
    const ribs = try m.bend(try m.noise(.{ .size = .{ 0.22, 0.016 }, .seed = 6, .octaves = 4, .gain = 0.6 }), bed);
    // What broke off left flat facets, and those chips.
    const facets = try m.joints(.{ .size = .{ 0.50, 0.34 }, .seed = 7, .breaks = 5, .whole = 0.3, .lean = 0.9, .bend = by });
    const chips = try m.cells(.{ .size = .{ 0.075, 0.045 }, .seed = 8, .bend = .{ .x = try m.scale(rough, 0.008), .y = try m.scale(other, 0.008) } });
    const grain = try m.noise(.{ .size = .{ 0.006, 0.0045 }, .seed = 9, .octaves = 4, .gain = 0.8 });

    var out = try m.surface();
    out.shaped = 0.035;
    const broken = try m.field();
    const gap = try m.field();
    for (out.height, broken, gap, blocks.edge, blocks.open, blocks.id, blocks.out, wide, rough) |*h, *b, *g, edge, open, id, stands, w, r| {
        // The rims of a block break first.
        b.* = smooth(-0.3, 0.4, 0.45 * w + 1.8 * (id - 0.5) + 0.9 * smooth(0.14, 0.0, edge + 0.02 * r));
        g.* = 1 - smooth(0.001, 0.006 + 0.035 * open, edge + 0.0025 * r);
        h.* = 0.55 * stands - (0.010 + 0.10 * open) * g.* - 0.016 * b.* * smooth(0.09, 0, edge + 0.022 * r);
    }
    for (out.height, broken, facets.out, facets.edge, facets.open, chips.tilt, chips.id, bands, ribs, rough, grain, blocks.id) |*h, b, stands, edge, open, ct, cid, band, rib, r, g, id| {
        h.* += b * (0.34 * stands - 0.004 * open * (1 - smooth(0, 0.004, edge))) + (0.12 + 0.6 * b) * (0.006 * ct + 0.003 * cid);
        // Only some split along their layers.
        h.* += (0.10 + 0.90 * smooth(0.55, 0.85, @mod(id * 13, 1))) * 0.012 * much.layers * sheet(1.1 * band + 0.06 * r) + much.layers * (0.0030 - 0.0020 * b) * rib + 0.0022 * r + 0.0005 * g;
    }

    const open = try m.openness(out.height, 0.07);
    const damp = try m.noise(.{ .size = .{ 0.30, 0.22 }, .seed = 10, .octaves = 4 });
    const seep = try m.field();
    for (seep, damp, gap, other) |*s, d, g, o| s.* = smooth(0.5, 1.7, d + 0.8 * g + 0.25 * o);
    // A stain dries from its edge: a sharp one on a block that lies any way up reads as paint.
    const wet = try m.blur(try m.bend(try m.drip(seep, 0.7), .{ .x = try m.scale(rough, 0.012), .y = try m.scale(rough, 0) }), 0.03);
    for (out.color, out.roughness, broken, facets.id, blocks.id, bands, ribs, chips.id, gap, wet, grain, rough, 0..) |*c, *q, b, fid, id, band, rib, cid, g, w, fine, r, i| {
        // Block by block it is browner or greener.
        const dull = mix(.{ 0.172, 0.153, 0.153 }, .{ 0.283, 0.255, 0.255 }, 0.45 + much.layers * (0.25 * band + 0.10 * rib));
        const green = mix(.{ 0.146, 0.160, 0.150 }, .{ 0.268, 0.284, 0.266 }, 0.45 + much.layers * (0.25 * band + 0.10 * rib));
        c.* = mix(dull, green, smooth(0.45, 0.75, @mod(id * 7, 1)));
        c.* = mix(c.*, .{ 0.320, 0.305, 0.288 }, much.fresh * 0.75 * b * smooth(0.66, 0.80, fid + 0.04 * r));
        // Veins of quartz lie along its layers.
        c.* = mix(c.*, .{ 0.31, 0.29, 0.255 }, 0.65 * smooth(0.10, 0.03, @abs(band - 1.65)));
        c.* = mix(c.*, .{ 0.098, 0.054, 0.028 }, 0.5 * smooth(0.6, 1.8, damp[i] - 0.4 * band + 0.8 * g));
        c.* = shade(c.*, 1 + 0.12 * fine + 0.10 * r + 0.25 * (cid - 0.5));
        const dark = std.math.clamp(much.wet * 0.75 * w, 0, 0.92);
        c.* = mix(c.*, .{ 0.024, 0.022, 0.0205 }, dark);
        q.* = 0.80 + 0.05 * r - 0.10 * (1 - b) - 0.22 * dark;
    }

    const light = try m.noise(.{ .size = .{ 0.5, 0.4 }, .seed = 11, .octaves = 4 });
    const where = try m.field();
    for (where, light, open, broken) |*w, l, o, b| w.* = smooth(-0.2, 1.6, l) * smooth(0.55, 0.95, o) * (1 - 0.7 * b) * @min(1, much.lichen);
    // Worn thin, the stone's own tone comes through them.
    try m.crust(out, .{ .density = 40 * much.lichen, .size = 0.10, .fine = 2.4, .where = where, .colors = .{ .{ 0.140, 0.134, 0.108 }, .{ 0.215, 0.208, 0.172 } }, .rim = .{ 0.23, 0.222, 0.186 }, .rise = 0.0005, .gone = 0.45, .seed = 20 });
    try m.crust(out, .{ .density = 260 * much.lichen, .size = 0.045, .fine = 2.6, .where = where, .colors = .{ .{ 0.090, 0.084, 0.075 }, .{ 0.140, 0.131, 0.115 } }, .rim = .{ 0.150, 0.140, 0.122 }, .rise = 0.0003, .gone = 0.4, .seed = 21 });
    try m.crust(out, .{ .density = 14 * much.lichen, .size = 0.035, .where = where, .colors = .{ .{ 0.12, 0.132, 0.056 }, .{ 0.20, 0.212, 0.106 } }, .rim = .{ 0.07, 0.075, 0.048 }, .rise = 0.0005, .seed = 22 });
    for (where, open, light, gap) |*w, o, l, g| w.* = @min(1, much.moss * 0.30 * smooth(0.62, 0.30, o) * smooth(-0.6, 0.9, -l + 0.5 * g));
    try m.moss(out, .{ .where = where, .size = 0.16, .rise = 0.02, .seed = 30 });

    const deep = try m.openness(out.height, 0.02);
    // Only what a mesh of it does not show: wide hollows shade themselves.
    for (out.color, open, deep) |*c, o, d| c.* = shade(c.*, (0.75 + 0.25 * smooth(0.15, 0.75, o)) * (0.60 + 0.40 * smooth(0.20, 0.80, d)));
    return out;
}

/// The height of a stack of sheets, which ends where `x` passes from one whole number to the next.
fn sheet(x: f32) f32 {
    const f = x - @floor(x);
    return @floor(x) + smooth(0.75, 1, f) + 0.25 * f;
}
