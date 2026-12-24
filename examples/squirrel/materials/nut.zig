//! An acorn's shell: fine stripes down it, chestnut to amber, pale where the cup sat and at its tip.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;

pub const size = .{ 0.053, 0.030 };
pub const finish: material.Finish = .{ .coat = 0.6, .coat_roughness = 0.14 };

pub fn make(m: material.Maker) !material.Surface {
    const stripe = try m.noise(.{ .size = .{ 0.0012, 0.017 }, .seed = 1, .octaves = 4, .gain = 0.6 });
    const blush = try m.noise(.{ .size = .{ 0.0077, 0.0077 }, .seed = 2, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, stripe, blush, 0..) |*h, *c, *r, s, b, i| {
        // 0 at its tip, below.
        _, const up = m.place(i);
        h.* = 0.00002 * s;
        const shell = material.ramp(0.52 + 0.055 * s + 0.05 * b, &.{ .{ 0.30, .{ 0.260, 0.100, 0.022 } }, .{ 0.50, .{ 0.620, 0.300, 0.075 } }, .{ 0.70, .{ 0.760, 0.440, 0.150 } } });
        c.* = mix(mix(shell, .{ 0.68, 0.46, 0.21 }, 0.55 * smooth(0.22, 0.06, up)), .{ 0.62, 0.46, 0.26 }, smooth(0.90, 0.98, up));
        r.* = 0.30 + 0.06 * b;
    }
    return out;
}
