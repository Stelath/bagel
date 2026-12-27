//! Tiles under a dark metal film that shimmers blue, teal and violet: each a little off its neighbours in tilt, tone and
//! gloss, thin gaps between, and rows of pin holes.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 1.2, 1.2 };
const side = 0.15;

pub fn make(m: material.Maker) !material.Surface {
    const tiles = try m.tiles(.{ .size = .{ side, side }, .seed = 1 });
    const film = try m.noise(.{ .size = .{ 0.24, 1.2 }, .seed = 2, .octaves = 4, .gain = 0.6 });
    const rub = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 3, .octaves = 5, .gain = 0.65 });
    const wave = try m.noise(.{ .size = .{ 0.06, 0.06 }, .seed = 4, .octaves = 2 });
    var out = try m.surface();
    out.metal = try m.field();
    for (out.height, out.color, out.roughness, out.metal.?, tiles.edge, tiles.id, tiles.tilt, film, rub, wave, 0..) |*h, *c, *r, *metal, edge, id, tilt, f, x, w, i| {
        const at = m.place(i);
        const gap = smooth(0.0016, 0.0006, edge);
        const u = @mod(at[0] * size[0], 0.03) - 0.015;
        const v = @mod(at[1] * size[1], side) - 0.022;
        const pin = smooth(0.0056, 0.0044, @max(@abs(u), @abs(v)));
        h.* = 0.0003 * tilt + 0.00003 * w - 0.0014 * gap - 0.0005 * pin;
        const tone = std.math.clamp(0.42 + 0.16 * (id - 0.5) + 0.2 * f, 0, 1);
        const blue = material.ramp(tone, &.{ .{ 0, .{ 0.035, 0.028, 0.1 } }, .{ 0.4, .{ 0.02, 0.05, 0.125 } }, .{ 0.75, .{ 0.012, 0.085, 0.15 } }, .{ 1, .{ 0.01, 0.26, 0.3 } } });
        c.* = material.shade(blue, (1 - 0.9 * gap) * (1 + 0.05 * x));
        c.* = material.mix(c.*, .{ 0.3, 0.32, 0.34 }, (if (id > 0.4) @as(f32, 0.7) else -0.5) * pin + 0.1 * smooth(1.4, 2.4, x));
        r.* = 0.27 + 0.08 * (id - 0.5) + 0.03 * x + 0.3 * gap;
        metal.* = 0.4;
    }
    return out;
}
