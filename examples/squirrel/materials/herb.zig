//! The green of a small plant, from its foot at the bottom of the image to its tips at the top. Each column is another
//! plant's: some darker, some yellower.

const material = @import("material");

/// Its colours, and the share of light that goes through it (after the film's `mats.green`, README.md).
pub const Herb = struct { foot: material.Color, tip: material.Color, lets: f32, warm: f32 = 1.4, rough: f32 = 0.5 };

pub const size = .{ 0.01, 0.01 };

/// What comes through is warmer than what bounces off, and that is only what does not go through.
pub fn finish(comptime h: Herb) material.Finish {
    const by = h.lets * h.warm / (1 - h.lets);
    return .{ .through = .{ 1.06 * by, by, 0.8 * by }, .specular = 0.4 };
}

pub fn make(m: material.Maker, h: Herb) !material.Surface {
    const out = try m.surface();
    @memset(out.height, 0);
    @memset(out.roughness, h.rough);
    for (out.color, 0..) |*c, i| {
        const x, const up = m.place(i);
        const plant = @mod(7.31 * x, 1);
        const yellow: material.Color = .{ 1 + 0.10 * (plant - 0.5), 1, 1 - 0.2 * (plant - 0.5) };
        c.* = material.shade(material.mix(h.foot, h.tip, up) * yellow, (0.70 + 0.58 * x) * (1 - h.lets));
    }
    return out;
}
