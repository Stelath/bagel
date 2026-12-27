//! Tiles under a dark film, laid in long strips a little off one another in tone, nearly black: the shaded side of a hull.
//! Joints hardly show; every other row of tiles has a line of small pale stitches.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

/// Along the strips and across them.
pub const size = .{ 2.4, 2.4 };
const side = 0.2;

pub fn make(m: material.Maker) !material.Surface {
    return tiled(m, &.{ .{ 0, .{ 0.008, 0.024, 0.032 } }, .{ 0.5, .{ 0.012, 0.054, 0.062 } }, .{ 1, .{ 0.02, 0.1, 0.13 } } }, 0.35);
}

/// `film`: its colour from the darkest strip to the brightest; `stitched`: how clear the stitches are.
pub fn tiled(m: material.Maker, film: []const material.Stop, stitched: f32) !material.Surface {
    const tiles = try m.tiles(.{ .size = .{ side, side }, .seed = 1 });
    const wide = try m.tiles(.{ .size = .{ 2.4, 0.3 }, .seed = 2, .shift = 0.37 });
    const thin = try m.tiles(.{ .size = .{ 1.2, 0.0632 }, .seed = 3, .shift = 0.29 });
    const cloud = try m.noise(.{ .size = .{ 0.9, 0.35 }, .seed = 4, .octaves = 3 });
    const streak = try m.noise(.{ .size = .{ 0.8, 0.012 }, .seed = 5, .octaves = 3, .gain = 0.6 });
    const rub = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 6, .octaves = 5, .gain = 0.65 });
    const wave = try m.noise(.{ .size = .{ 0.06, 0.06 }, .seed = 7, .octaves = 2 });
    var out = try m.surface();
    out.metal = try m.field();
    @memset(out.metal.?, 0.8);
    for (out.height, out.color, out.roughness, tiles.edge, tiles.id, tiles.tilt, 0..) |*h, *c, *r, edge, id, tilt, i| {
        const at = m.place(i);
        const gap = smooth(0.0014, 0.0005, edge);
        const u = @mod(at[0] * size[0], side) - 0.03;
        const v = @mod(at[1] * size[1], 0.08) - 0.04;
        const stitch = stitched * smooth(0.0085, 0.0065, @abs(u)) * smooth(0.019, 0.016, @abs(v)) * (if (id > 0.45) @as(f32, 1) else 0);
        const tone = 0.5 + 0.55 * (wide.id[i] - 0.5) + 0.4 * (thin.id[i] - 0.5) * (thin.id[i] - 0.5) * std.math.sign(thin.id[i] - 0.5) * 2 + 0.1 * cloud[i] + 0.035 * streak[i];
        c.* = material.shade(material.ramp(std.math.clamp(tone, 0, 1), film), (1 - 0.5 * gap) * (1 + 0.04 * rub[i]));
        c.* = material.mix(c.*, .{ 0.3, 0.36, 0.42 }, 0.6 * stitch + 0.02 * smooth(1.6, 2.6, rub[i]));
        h.* = 0.0002 * tilt + 0.00003 * wave[i] - 0.0006 * gap + 0.0003 * stitch;
        r.* = 0.3 + 0.05 * (id - 0.5) + 0.02 * rub[i] + 0.2 * gap + 0.1 * stitch;
    }
    return out;
}
