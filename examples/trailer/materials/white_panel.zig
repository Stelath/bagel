//! White paint on large metal panels, hardly uneven: smudges, faint runs, hairline scratches.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 2, 2 };

pub fn make(m: material.Maker) !material.Surface {
    return painted(m, .{ 0.5, 0.53, 0.55 });
}

pub fn painted(m: material.Maker, colour: material.Color) !material.Surface {
    const dents = try m.noise(.{ .size = .{ 0.35, 0.35 }, .seed = 1, .octaves = 2 });
    const skin = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 2, .octaves = 2 });
    const smudge = try m.noise(.{ .size = .{ 0.3, 0.45 }, .seed = 3, .octaves = 6, .gain = 0.62 });
    const runs = try m.noise(.{ .size = .{ 0.5, 0.02 }, .seed = 4, .octaves = 4, .gain = 0.6 });
    const scratch = try m.field();
    @memset(scratch, 0);
    m.scatter(.{ .density = 14, .size = .{ 0.12, 0.0022 }, .smallest = 0.2, .seed = 5 }, Hair{ .on = scratch });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, dents, skin, smudge, runs, scratch) |*h, *c, *r, d, s, g, w, x| {
        h.* = 0.0002 * d + 0.000006 * s - 0.00002 * x;
        const dirt = 0.12 * smooth(0.2, 2.4, g) + 0.09 * smooth(0.6, 2.6, w) + 0.1 * x;
        c.* = material.mix(material.shade(colour, 1 + 0.02 * g + 0.012 * d), .{ 0.36, 0.33, 0.29 }, dirt);
        r.* = 0.5 + 0.05 * g + 0.02 * s;
    }
    return out;
}

const Hair = struct {
    on: material.Field,

    pub fn draw(s: Hair, at: material.Spot) void {
        if (@abs(at.y) < 1 - at.x * at.x) s.on[at.texel] = @max(s.on[at.texel], at.random[0]);
    }
};
