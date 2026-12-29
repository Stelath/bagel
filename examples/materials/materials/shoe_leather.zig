//! White leather of a sports shoe: a fine even grain, a little grey where it creases and where dust stays.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.16, 0.16 };
pub const finish: material.Finish = .{ .specular = 0.8, .coat = 0.12, .coat_roughness = 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const grain = try m.cells(.{ .size = .{ 0.0008, 0.0008 }, .seed = 1 });
    const crease = try m.noise(.{ .size = .{ 0.012, 0.006 }, .seed = 2, .octaves = 3 });
    const dust = try m.ranked(try m.noise(.{ .size = .{ 0.040, 0.030 }, .seed = 3, .octaves = 5 }));
    const out = try m.surface();
    for (out.height, out.color, out.roughness, grain.inside, crease, dust) |*h, *c, *r, inside, fold, d| {
        const up = smooth(0, 0.5, inside);
        const line = 1 - smooth(0, 0.18, @abs(fold));
        h.* = 0.00004 * up + 0.00010 * fold - 0.00006 * line;
        const dirty = 0.45 * smooth(0.55, 1, d) + 0.25 * line + 0.15 * (1 - up);
        c.* = material.mix(.{ 0.74, 0.73, 0.70 }, .{ 0.30, 0.26, 0.21 }, dirty);
        r.* = 0.48 + 0.25 * dirty;
    }
    return out;
}
