//! Metal faced on a lathe: fine rings about the image's corners, which stretch the light into wedges.

const std = @import("std");
const material = @import("material");

pub const size = .{ 0.7, 0.7 };

pub fn make(m: material.Maker) !material.Surface {
    const groove = try m.noise(.{ .size = .{ 0.0014, 0.7 }, .seed = 1, .octaves = 2 });
    const stain = try m.noise(.{ .size = .{ 0.1, 0.1 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    var out = try m.surface();
    out.metal = try m.field();
    @memset(out.metal.?, 1);
    for (out.height, out.color, out.roughness, stain, 0..) |*h, *c, *r, s, i| {
        const at = m.place(i);
        const x = @min(at[0], 1 - at[0]) * size[0];
        const y = @min(at[1], 1 - at[1]) * size[1];
        const ring: usize = @intFromFloat(std.math.hypot(x, y) / m.texel()[0]);
        h.* = 0;
        c.* = material.shade(.{ 0.5, 0.5, 0.505 }, 1 - 0.04 * material.smooth(-0.5, 2, s) + 0.03 * groove[ring % m.side]);
        r.* = 0.17;
    }
    return out;
}
