//! An acorn's shell: fine stripes down it, chestnut to amber, paler where the cup sat.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.055, 0.03 };
pub const finish: material.Finish = .{ .coat = 0.8, .coat_roughness = 0.16 };

pub fn make(m: material.Maker) !material.Surface {
    const stripe = try m.noise(.{ .size = .{ 0.0012, 0.03 }, .seed = 1, .octaves = 3 });
    const blush = try m.noise(.{ .size = .{ 0.018, 0.015 }, .seed = 2, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, stripe, blush, 0..) |*h, *c, *r, s, b, i| {
        _, const up = m.place(i);
        h.* = 0.00003 * s;
        const shell = material.mix(.{ 0.340, 0.140, 0.036 }, .{ 0.420, 0.250, 0.085 }, smooth(-0.2, 1.8, b + 0.5 * (1 - up)));
        c.* = material.shade(material.mix(shell, .{ 0.42, 0.30, 0.16 }, smooth(0.35, 0.2, up)), 1 + 0.13 * s);
        r.* = 0.7;
    }
    return out;
}
