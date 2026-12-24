//! A moss shoot or a blade of grass, paler to its tip. Its mesh has its shape.

const material = @import("material");

pub const size = .{ 0.01, 0.01 };
/// Yellower than it bounces off them.
pub const finish: material.Finish = .{ .through = .{ 0.75, 0.65, 0.3 } };

pub fn make(m: material.Maker) !material.Surface {
    const fibre = try m.noise(.{ .size = .{ 0.0006, 0.005 }, .seed = 1, .octaves = 3 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, fibre, 0..) |*h, *c, *r, f, i| {
        const right, const up = m.place(i);
        const x = @abs(2 * right - 1);
        h.* = 0.0003 * (1 - x) + 0.00004 * f;
        c.* = material.shade(material.mix(.{ 0.014, 0.020, 0.004 }, .{ 0.118, 0.138, 0.024 }, up * (0.4 + 0.6 * up)), 1 + 0.1 * f);
        r.* = 0.95;
    }
    return out;
}
