//! A claw, dark at its root and clear as horn at its tip.

const material = @import("material");

pub const size = .{ 0.004, 0.006 };

pub fn make(m: material.Maker) !material.Surface {
    const streak = try m.noise(.{ .size = .{ 0.0004, 0.006 }, .seed = 1, .octaves = 2 });
    const out = try m.surface();
    @memset(out.height, 0);
    @memset(out.roughness, 0.35);
    for (out.color, streak, 0..) |*c, s, i| {
        _, const up = m.place(i);
        c.* = material.shade(material.mix(.{ 0.030, 0.022, 0.018 }, .{ 0.300, 0.240, 0.180 }, up * up), 1 + 0.15 * s);
    }
    return out;
}
