//! Hair from its root, below, to its tip: a red squirrel's back, the dark hairs among it, and its cream belly, side by
//! side. A hair is one thin column of it.

const std = @import("std");
const material = @import("material");
const mix = material.mix;
const smooth = material.smooth;

pub const size = .{ 0.02, 0.01 };
/// A hair is clear enough to light up with the sun behind it.
pub const finish: material.Finish = .{ .through = .{ 0.9, 0.6, 0.4 } };

pub fn make(m: material.Maker) !material.Surface {
    const strand = try m.noise(.{ .size = .{ 0.0004, 0.01 }, .seed = 1, .octaves = 2 });
    const out = try m.surface();
    @memset(out.height, 0);
    @memset(out.roughness, 0.6);
    for (out.color, strand, 0..) |*c, s, i| {
        const x, const up = m.place(i);
        const tip = smooth(0.05, 0.8, up);
        const hair = if (x < 0.5)
            mix(.{ 0.045, 0.016, 0.005 }, .{ 0.340, 0.145, 0.030 }, tip)
        else if (x < 0.62)
            mix(.{ 0.030, 0.012, 0.006 }, .{ 0.090, 0.032, 0.012 }, tip)
        else
            mix(.{ 0.200, 0.145, 0.092 }, .{ 0.560, 0.460, 0.340 }, tip);
        c.* = material.shade(hair, 1 + 0.22 * s);
    }
    return out;
}
