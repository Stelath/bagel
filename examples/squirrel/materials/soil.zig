//! Crumbs of the wood's soil: each column is another crumb, from the damp dark ones to the few that are pale and dry.

const material = @import("material");

pub const size = .{ 0.05, 0.05 };
pub const finish: material.Finish = .{ .specular = 0.45 };

pub fn make(m: material.Maker) !material.Surface {
    const grain = try m.noise(.{ .size = .{ 0.003, 0.003 }, .seed = 1, .octaves = 5, .gain = 0.7 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, grain, 0..) |*h, *c, *r, g, i| {
        h.* = 0.0002 * g;
        c.* = material.shade(material.ramp(m.place(i)[0], &.{
            .{ 0, .{ 0.020, 0.0125, 0.0076 } },  .{ 0.50, .{ 0.040, 0.0255, 0.0155 } }, .{ 0.84, .{ 0.070, 0.0455, 0.0285 } },
            .{ 0.95, .{ 0.118, 0.076, 0.045 } }, .{ 1, .{ 0.165, 0.112, 0.068 } },
        }), 1 + 0.32 * g);
        r.* = 0.92;
    }
    return out;
}
