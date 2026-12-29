//! Low heath of the mountains in early autumn: crowberry and dwarf birch turned rust, dry grass through it, moss in its hollows.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 2.4, 2.4 };
pub const finish: material.Finish = .{ .vary = 0.9, .specular = 0.35 };

/// What grows where, in linear colour, dark and light of each.
pub const Growth = struct {
    leaf: [2]material.Color = .{ .{ 0.068, 0.036, 0.011 }, .{ 0.260, 0.128, 0.032 } },
    other: [2]material.Color = .{ .{ 0.052, 0.046, 0.011 }, .{ 0.200, 0.150, 0.034 } },
    grass: [2]material.Color = .{ .{ 0.160, 0.110, 0.032 }, .{ 0.420, 0.310, 0.120 } },
    moss: material.Color = .{ 0.036, 0.036, 0.009 },
    /// Blades to a square metre, and metres that they are long.
    blades: f32 = 2200,
    long: f32 = 0.09,
};

pub fn make(m: material.Maker) !material.Surface {
    return grown(m, .{});
}

pub fn grown(m: material.Maker, g: Growth) !material.Surface {
    const hump = try m.noise(.{ .size = .{ 0.5, 0.42 }, .seed = 1, .octaves = 4, .gain = 0.55 });
    const patch = try m.noise(.{ .size = .{ 0.34, 0.30 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    const grain = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 3, .octaves = 4, .gain = 0.8 });
    const bend: material.Bend = .{ .x = try m.scale(patch, 0.03), .y = try m.scale(hump, 0.03) };
    // Cushions, each a plant.
    const plants = try m.cells(.{ .size = .{ 0.13, 0.12 }, .seed = 4, .bend = bend });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, hump, plants.inside, plants.id, grain) |*h, *c, *r, u, in, id, n| {
        const dome = smooth(0, 0.9, in);
        h.* = 0.022 * u + 0.030 * dome * (0.4 + 0.6 * id) + 0.0025 * n;
        c.* = shade(g.moss, (0.35 + 0.65 * dome) * (1 + 0.25 * n));
        r.* = 0.95;
    }
    for (0..3) |i| {
        const bed = try m.blur(out.height, 0.010);
        m.scatter(.{ .density = 5200, .size = .{ 0.017, 0.009 }, .smallest = 0.45, .seed = @intCast(10 + i) }, Leaf{ .s = out, .bed = bed, .patch = patch, .kinds = .{ g.leaf, g.other }, .lift = 0.004 + 0.003 * @as(f32, @floatFromInt(i)) });
    }
    m.scatter(.{ .density = g.blades, .size = .{ g.long, 0.0045 }, .smallest = 0.35, .fine = 1.6, .seed = 20 }, Blade{ .s = out, .patch = patch, .colors = g.grass });
    const near = try m.openness(out.height, 0.012);
    const wide = try m.openness(out.height, 0.05);
    for (out.color, near, wide) |*c, a, b| c.* = shade(c.*, (0.45 + 0.55 * smooth(0.30, 0.85, a)) * (0.60 + 0.40 * smooth(0.30, 0.90, b)));
    return out;
}

const Leaf = struct {
    s: material.Surface,
    bed: material.Field,
    patch: material.Field,
    kinds: [2][2]material.Color,
    lift: f32,

    pub fn draw(l: Leaf, at: material.Spot) void {
        const side = at.y * at.y + at.x * at.x;
        if (side >= 1) return;
        const h = l.bed[at.texel] + l.lift * (0.4 + at.random[0]) + 0.004 * (at.random[1] - 0.5) * at.x;
        if (h < l.s.height[at.texel]) return;
        l.s.height[at.texel] = h;
        const kind = l.kinds[if (l.patch[at.middle] + 1.2 * (at.random[3] - 0.5) > 0.1) 1 else 0];
        l.s.color[at.texel] = shade(mix(kind[0], kind[1], at.random[2]), 1 - 0.35 * side);
        l.s.roughness[at.texel] = 0.75;
    }
};

const Blade = struct {
    s: material.Surface,
    patch: material.Field,
    colors: [2]material.Color,

    pub fn draw(b: Blade, at: material.Spot) void {
        if (b.patch[at.middle] < 1.6 * at.random[3] - 1.0) return;
        const y = at.y + (at.random[0] - 0.5) * 6 * at.x * at.x;
        const round = 1 - y * y;
        if (round <= 0) return;
        const h = b.s.height[at.middle] + 0.004 + 0.012 * (0.5 + 0.5 * at.x) * at.random[1];
        if (h < b.s.height[at.texel] - 0.004) return;
        b.s.height[at.texel] = @max(b.s.height[at.texel], h);
        b.s.color[at.texel] = shade(mix(b.colors[0], b.colors[1], at.random[2]), 0.7 + 0.3 * round);
        b.s.roughness[at.texel] = 0.7;
    }
};
