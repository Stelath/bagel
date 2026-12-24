//! Hair from its root, below, to its tip, side by side: a red squirrel's back, the long dark hairs among it, its hands'
//! and its cream belly's. A hair is one thin column of it. Colours after the film's (README.md).

const material = @import("material");
const mix = material.mix;
const smooth = material.smooth;

pub const size = .{ 0.02, 0.01 };
/// A hair is clear enough to light up with the sun behind it.
pub const finish: material.Finish = .{ .through = .{ 1.1, 0.75, 0.30 }, .specular = 0.3 };

pub fn make(m: material.Maker) !material.Surface {
    const strand = try m.noise(.{ .size = .{ 0.0004, 0.01 }, .seed = 1, .octaves = 2 });
    const out = try m.surface();
    @memset(out.height, 0);
    @memset(out.roughness, 0.5);
    for (out.color, strand, 0..) |*c, s, i| {
        const x, const up = m.place(i);
        const hair = if (x < 0.4)
            material.ramp(x / 0.4, &.{ .{ 0, .{ 0.040, 0.0165, 0.0030 } }, .{ 0.5, .{ 0.100, 0.0460, 0.0080 } }, .{ 1, .{ 0.200, 0.1050, 0.0220 } } })
        else if (x < 0.5)
            material.Color{ 0.014, 0.0070, 0.0040 }
        else if (x < 0.75)
            material.ramp((x - 0.5) / 0.25, &.{ .{ 0, .{ 0.200, 0.110, 0.050 } }, .{ 0.5, .{ 0.380, 0.245, 0.135 } }, .{ 1, .{ 0.560, 0.410, 0.260 } } })
        else
            mix(.{ 0.200, 0.130, 0.060 }, .{ 0.420, 0.310, 0.175 }, (x - 0.75) / 0.25);
        // Dark at its root, bleached at its tip.
        c.* = material.shade(mix(material.shade(hair, 0.42), material.shade(hair, 1.15), smooth(0.05, 0.85, up)), 1 + 0.16 * s);
    }
    return out;
}
