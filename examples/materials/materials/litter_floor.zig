//! The floor of a mixed wood: soil, several autumns of leaves from rotten to new with needles sifted between them, fallen
//! twigs, and moss creeping over it all.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 1.2, .specular = 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.6, 0.5 }, .seed = 1, .octaves = 3 });
    const lumps = try m.noise(.{ .size = .{ 0.10, 0.10 }, .seed = 2, .octaves = 4, .gain = 0.55 });
    const grain = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 3, .octaves = 4, .gain = 0.8 });
    const crumbs = try m.cells(.{ .size = .{ 0.008, 0.008 }, .seed = 4, .bend = .{ .x = try m.scale(lumps, 0.002), .y = try m.scale(swell, 0.002) } });
    const wear = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 6, .octaves = 3, .gain = 0.6 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, swell, lumps, grain, crumbs.inside, crumbs.id) |*h, *c, *r, s, l, g, in, id| {
        h.* = 0.012 * s + 0.005 * l + 0.0025 * smooth(0, 0.8, in) * id + 0.0004 * g;
        c.* = shade(mix(.{ 0.030, 0.019, 0.012 }, .{ 0.105, 0.070, 0.045 }, id * smooth(0, 0.5, in)), 1 + 0.2 * g);
        r.* = 0.93;
    }
    // Each lies on what is under it, smoothed: a stiff one bridges more.
    m.scatter(.{ .density = 120, .size = .{ 0.10, 0.0085 }, .smallest = 0.25, .fine = 1.5, .seed = 10 }, Stick{ .s = out, .bed = try m.blur(out.height, 0.006), .grain = grain });
    for ([_]f32{ 1, 0.5, 0 }, [_]f32{ 420, 290, 160 }, 0..) |age, density, i| {
        const seed: u32 = @intCast(i);
        m.scatter(.{ .density = density, .size = .{ 0.075, 0.046 }, .smallest = 0.45, .seed = 20 + seed }, Leaf{ .s = out, .bed = try m.blur(out.height, 0.008), .grain = grain, .wear = wear, .age = age });
        m.scatter(.{ .density = 1500, .size = .{ 0.052, 0.0026 }, .smallest = 0.5, .seed = 30 + seed }, Needle{ .s = out, .bed = try m.blur(out.height, 0.004) });
    }
    m.scatter(.{ .density = 9, .size = .{ 0.32, 0.034 }, .smallest = 0.35, .fine = 1.6, .seed = 40 }, Stick{ .s = out, .bed = try m.blur(out.height, 0.010), .grain = grain });

    // Moss takes the rises, which leaves slide off.
    const where = try m.noise(.{ .size = .{ 0.5, 0.45 }, .seed = 60, .octaves = 3 });
    for (where, swell) |*w, s| w.* = smooth(-0.4, 1.2, w.* + 0.5 * s);
    try m.moss(out, .{ .where = where, .seed = 100 });

    const open = try m.openness(out.height, 0.018);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.35 + 0.65 * smooth(0.35, 0.92, o));
    return out;
}

pub const Stick = struct {
    s: material.Surface,
    bed: material.Field,
    grain: material.Field,

    pub fn draw(t: Stick, at: material.Spot) void {
        const q = at.random;
        const bow = 0.5 * @sin((2 + 3 * q[2]) * at.x + std.math.tau * q[0]) + 0.10 * @sin(23 * at.x + 6 * q[3]);
        const off = (at.y + bow) / (0.40 * (1 - 0.3 * at.x * (q[1] - 0.2)));
        if (@abs(off) >= 1) return;
        const h = t.bed[at.texel] + 0.4 * at.half[1] * @sqrt(1 - off * off);
        if (h <= t.s.height[at.texel]) return;
        t.s.height[at.texel] = h;
        t.s.color[at.texel] = shade(mix(.{ 0.050, 0.034, 0.022 }, .{ 0.190, 0.150, 0.108 }, q[1]), 1 + 0.25 * t.grain[at.texel] + 0.15 * @sin(18 * off + 5 * at.x));
        t.s.roughness[at.texel] = 0.85;
    }
};

pub const Needle = struct {
    s: material.Surface,
    bed: material.Field,
    bright: f32 = 1,
    /// From the oldest to this year's: dry ones.
    tones: [4]material.Color = .{ .{ 0.060, 0.032, 0.017 }, .{ 0.150, 0.080, 0.038 }, .{ 0.260, 0.150, 0.070 }, .{ 0.34, 0.23, 0.12 } },

    pub fn draw(n: Needle, at: material.Spot) void {
        const q = at.random;
        const off = (at.y + 0.55 * (at.x * at.x - 0.4) * (2 * q[0] - 1)) / 0.4;
        if (@abs(off) >= 1) return;
        const h = n.bed[at.texel] + at.half[1] * (0.5 + 1.6 * q[3] + 0.4 * @sqrt(1 - off * off)) + 0.002 * (q[2] - 0.3) * at.x;
        if (h <= n.s.height[at.texel]) return;
        n.s.height[at.texel] = h;
        const color = material.ramp(q[1], &.{ .{ 0, n.tones[0] }, .{ 0.5, n.tones[1] }, .{ 0.85, n.tones[2] }, .{ 1, n.tones[3] } });
        n.s.color[at.texel] = shade(color, n.bright * (1 - 0.3 * @abs(off)));
        n.s.roughness[at.texel] = 0.7;
    }
};

/// Those of several trees: long or broad, widest near the stalk or the tip, with straight ribs, one in three lobed, and bowed
/// along the middle one.
pub const Leaf = struct {
    s: material.Surface,
    bed: material.Field,
    grain: material.Field,
    wear: material.Field,
    /// 1 for the oldest, 0 for this year's.
    age: f32,

    pub fn draw(l: Leaf, at: material.Spot) void {
        const q = at.random;
        const slim = @mod(q[3] * 13, 1);
        const across = at.y * (1.1 + 0.9 * slim) - 0.7 * (@mod(q[0] * 7, 1) - 0.5) * (at.x * at.x - 0.35);
        const side = @abs(across);
        const wear = l.wear[at.texel];
        const lobes = 0.55 * smooth(0.66, 0.68, @mod(q[1] * 5, 1)) * @abs(@sin(6.5 * at.x - 1.6 * side));
        const width = 0.92 * std.math.pow(f32, 1 - at.x * at.x, 0.45 + 0.5 * @mod(q[0] * 5, 1)) * (1 - (0.8 * @mod(q[2] * 3, 1) - 0.3) * at.x) * (1 - 0.05 * @abs(@sin(26 * at.x))) * (1 - lobes);
        // One in four is a torn piece.
        if (@mod(q[2] * 11, 1) < 0.25 and at.x + 0.12 * wear > 0.1) return;
        // Eaten through in places, the old ones more.
        if (side >= width or wear + 2.2 * q[3] > 3.5 - 1.1 * l.age) return;
        const ribs = smooth(0.07, 0, side) + 0.55 * smooth(0.10, 0.02, @abs(@mod((at.x - 0.45 * side) * 5.5, 1) - 0.5));
        const curl = (0.3 + 1.6 * q[0] * q[0]) * (1 - 0.8 * l.age);
        const h = l.bed[at.texel] + 0.0012 + curl * at.half[1] * (0.42 * across * across + (0.7 * q[3] - 0.15) * at.x * at.x) + 0.0006 * ribs + 0.0010 * wear * (1 - l.age);
        // One lying well above keeps its place.
        if (h <= l.s.height[at.texel] - 0.002) return;
        l.s.height[at.texel] = h;
        const new = material.ramp(q[1], &.{ .{ 0, .{ 0.110, 0.055, 0.027 } }, .{ 0.4, .{ 0.205, 0.110, 0.050 } }, .{ 0.75, .{ 0.265, 0.155, 0.072 } }, .{ 1, .{ 0.31, 0.22, 0.12 } } });
        const old = mix(.{ 0.060, 0.042, 0.031 }, .{ 0.125, 0.105, 0.085 }, q[2]);
        const spots = smooth(0.8, 1.6, wear + q[2] - 0.5);
        const color = shade(mix(new, old, 0.85 * l.age), (0.8 + 0.4 * q[2]) * (1 + 0.10 * l.grain[at.texel]) * (1 - 0.35 * spots));
        l.s.color[at.texel] = mix(color, shade(color, 1.45), 0.6 * ribs);
        l.s.roughness[at.texel] = 0.62 + 0.25 * l.age;
    }
};
