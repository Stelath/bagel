//! Gneiss of a high wall that frost has peeled in sheets: broad smooth faces, grey, their fine layers drawn along the tile,
//! thin steps where a sheet ended, a hair crack here and there, specks of lichen. No blocks: `cliff_rock.zig` has those.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 4, 4 };
pub const finish: material.Finish = .{ .vary = 0.8, .specular = 0.55 };

pub fn make(m: material.Maker) !material.Surface {
    const wide = try m.noise(.{ .size = .{ 1.3, 0.8 }, .seed = 1, .octaves = 4 });
    const rough = try m.noise(.{ .size = .{ 0.10, 0.06 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    const other = try m.noise(.{ .size = .{ 0.5, 0.16 }, .seed = 3, .octaves = 5, .gain = 0.6 });
    // The layers wander, and thin out and swell.
    const bed: material.Bend = .{ .x = try m.scale(rough, 0.01), .y = try m.field() };
    for (bed.y, wide, other, rough) |*y, w, o, r| y.* = 0.09 * w + 0.018 * o + 0.002 * r;
    const bands = try m.bend(try m.noise(.{ .size = .{ 2.0, 0.09 }, .seed = 4, .octaves = 5, .gain = 0.65 }), bed);
    const ribs = try m.bend(try m.noise(.{ .size = .{ 0.4, 0.010 }, .seed = 5, .octaves = 3, .gain = 0.7 }), bed);
    const grain = try m.noise(.{ .size = .{ 0.008, 0.004 }, .seed = 6, .octaves = 3, .gain = 0.8 });
    // Sheets: large pieces, each a few millimetres higher or lower, most of whose borders have worn away.
    const sheets = try m.cells(.{ .size = .{ 1.6, 0.7 }, .seed = 7, .bend = .{ .x = try m.scale(wide, 0.16), .y = try m.scale(other, 0.05) } });
    const cracks = try m.cells(.{ .size = .{ 2.0, 1.0 }, .seed = 8, .bend = .{ .x = try m.scale(other, 0.05), .y = try m.scale(wide, 0.10) } });
    var out = try m.surface();
    out.shaped = 0.03;
    const gap = try m.field();
    for (out.height, gap, sheets.id, sheets.inside, cracks.inside, wide, other, bands, ribs, rough, grain) |*h, *g, id, edge, inside, w, o, band, rib, r, fine| {
        g.* = (1 - smooth(0.002, 0.010 + 0.008 * @max(0, r), inside)) * smooth(0.3, 1.1, o + 0.5 * w);
        const fresh = smooth(-0.2, 0.7, w + 0.4 * o);
        h.* = 0.020 * (id - 0.5) * fresh * smooth(0, 0.02, edge) + 0.012 * w + 0.006 * o + 0.0026 * band + 0.0010 * rib + 0.0020 * r * (0.3 + fresh) + 0.0004 * fine - 0.014 * g.*;
    }
    const open = try m.openness(out.height, 0.05);
    const stain = try m.noise(.{ .size = .{ 0.22, 1.6 }, .seed = 9, .octaves = 4, .gain = 0.6 });
    for (out.color, out.roughness, bands, ribs, wide, other, stain, grain, rough, gap, open, sheets.id) |*c, *q, band, rib, w, o, s, fine, r, g, op, id| {
        c.* = mix(.{ 0.105, 0.100, 0.102 }, .{ 0.250, 0.238, 0.236 }, smooth(-2.2, 2.2, 0.9 * band + 0.7 * rib + 0.5 * o + 0.8 * (id - 0.5)));
        // Rust where iron weeps out of a layer, a pale vein along another.
        c.* = mix(c.*, .{ 0.150, 0.096, 0.062 }, 0.45 * smooth(0.8, 2.0, w - 0.6 * band + 0.3 * r));
        c.* = mix(c.*, .{ 0.36, 0.34, 0.32 }, 0.6 * smooth(0.06, 0.02, @abs(band - 1.9)));
        c.* = shade(c.*, (1 + 0.13 * fine + 0.10 * r) * (1 - 0.25 * smooth(0.4, 1.8, s)) * (1 - 0.8 * g));
        c.* = shade(c.*, 0.70 + 0.30 * smooth(0.15, 0.6, op));
        q.* = 0.82 + 0.05 * r - 0.05 * smooth(0.4, 1.8, s);
    }
    const where = try m.field();
    for (where, wide, other, stain) |*x, w, o, s| x.* = smooth(-0.5, 1.4, o - 0.5 * w - 0.4 * s);
    try m.crust(out, .{ .density = 90, .size = 0.035, .fine = 2.4, .where = where, .colors = .{ .{ 0.20, 0.20, 0.175 }, .{ 0.33, 0.33, 0.295 } }, .rim = .{ 0.30, 0.30, 0.265 }, .rise = 0.0004, .gone = 0.4, .seed = 20 });
    try m.crust(out, .{ .density = 220, .size = 0.05, .fine = 2.6, .where = where, .colors = .{ .{ 0.045, 0.044, 0.042 }, .{ 0.075, 0.073, 0.068 } }, .rim = .{ 0.08, 0.078, 0.072 }, .rise = 0.0003, .gone = 0.5, .seed = 21 });
    return out;
}
