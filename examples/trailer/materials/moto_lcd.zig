//! The pane of a small gauge, unlit: grey green liquid crystal behind clear plastic.

const material = @import("material");

pub const size = .{ 0.1, 0.1 };
pub const finish: material.Finish = .{ .coat = 1, .coat_roughness = 0.08 };

pub fn make(m: material.Maker) !material.Surface {
    const dust = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 1, .octaves = 4, .gain = 0.7 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, dust) |*h, *c, *r, d| {
        h.* = 0;
        c.* = material.shade(.{ 0.060, 0.072, 0.064 }, 1 + 0.06 * d);
        r.* = 0.5;
    }
    return out;
}
