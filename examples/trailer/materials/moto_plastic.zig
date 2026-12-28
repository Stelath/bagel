//! Black plastic of a dirt bike: moulded with a fine grain, scuffed by boots and stones, and a day's dust on it.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.4, 0.4 };
pub const finish: material.Finish = .{ .vary = 0.5, .specular = 0.9 };

pub fn make(m: material.Maker) !material.Surface {
    return lay(m, .{ 0.012, 0.012, 0.0125 }, 0.34, 0.045);
}

/// `dust` is the share of it that lies under dust.
pub fn lay(m: material.Maker, color: material.Color, rough: f32, dust: f32) !material.Surface {
    const slow = try m.noise(.{ .size = .{ 0.10, 0.10 }, .seed = 1, .octaves = 6, .gain = 0.65 });
    const grain = try m.noise(.{ .size = .{ 0.0011, 0.0011 }, .seed = 2, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, slow, grain) |*h, *c, *r, s, g| {
        const lies = dust * smooth(-1.4, 2.4, s + 0.25 * g);
        h.* = 0.000012 * g;
        c.* = material.mix(color, .{ 0.24, 0.15, 0.11 }, lies);
        r.* = material.lerp(rough + 0.03 * g, 0.9, smooth(0, 0.3, lies));
    }
    m.scatter(.{ .density = 900, .size = .{ 0.0007, 0.045 }, .smallest = 0.15, .fine = 2, .seed = 3 }, Scuff{ .s = out });
    return out;
}

const Scuff = struct {
    s: material.Surface,
    pub fn draw(c: Scuff, spot: material.Spot) void {
        const deep = (1 - @abs(spot.x)) * smooth(1, 0.6, @abs(spot.y)) * (0.3 + 0.7 * spot.random[0]);
        c.s.height[spot.texel] -= 0.00004 * deep;
        c.s.color[spot.texel] = material.mix(c.s.color[spot.texel], @splat(0.10), 0.35 * deep);
        c.s.roughness[spot.texel] = material.lerp(c.s.roughness[spot.texel], 0.6, deep);
    }
};
