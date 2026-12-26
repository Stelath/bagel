//! Mud at the edge of a creek: silt over sunken pebbles, twigs and rotten leaves, dry and cracked on its swells, dark and
//! shining below them, with water standing in the lowest of it.

const std = @import("std");
const material = @import("material");
const gravel = @import("river_gravel.zig");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const lerp = material.lerp;

pub const size = .{ 2, 2 };

pub fn make(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.5, 0.36 }, .seed = 1, .octaves = 3, .gain = 0.45 });
    const roll = try m.noise(.{ .size = .{ 0.16, 0.10 }, .seed = 2, .octaves = 3 });
    const lump = try m.noise(.{ .size = .{ 0.035, 0.03 }, .seed = 3, .octaves = 4, .gain = 0.55 });
    const other = try m.noise(.{ .size = .{ 0.035, 0.03 }, .seed = 4, .octaves = 4, .gain = 0.55 });
    const grain = try m.noise(.{ .size = .{ 0.005, 0.005 }, .seed = 5, .octaves = 5, .gain = 0.75 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, swell, roll, lump, grain) |*h, *c, *r, s, o, l, g| {
        h.* = 0.012 * s + 0.0045 * o + 0.0011 * l + 0.00018 * g;
        c.* = mix(.{ 0.095, 0.070, 0.046 }, .{ 0.150, 0.114, 0.078 }, 0.5 + 0.16 * o + 0.12 * l);
        r.* = 0.78;
    }
    // What sank in it.
    try gravel.stones(m, out, &.{
        .{ .density = 260, .size = .{ 0.022, 0.016 }, .smallest = 0.35, .fine = 1.6, .room = 0.3, .sunk = 0.30, .seed = 10 },
        .{ .density = 26, .size = .{ 0.060, 0.044 }, .smallest = 0.4, .fine = 1.4, .room = 0.7, .sunk = 0.42, .seed = 20 },
    });
    const rot = try m.noise(.{ .size = .{ 0.02, 0.02 }, .seed = 6, .octaves = 3 });
    const bed = try m.blur(out.height, 0.02);
    m.scatter(.{ .density = 34, .size = .{ 0.15, 0.010 }, .smallest = 0.25, .fine = 1.6, .seed = 40 }, Twig{ .s = out, .bed = bed });
    m.scatter(.{ .density = 46, .size = .{ 0.085, 0.060 }, .smallest = 0.45, .seed = 50 }, Leaf{ .s = out, .bed = bed, .rot = rot });

    // Silt has settled over it again: level in the low places, thin on the rest.
    const level = try m.blur(out.height, 0.05);
    const shift = try m.field();
    for (shift, lump, roll) |*v, l, o| v.* = 0.0016 * l + 0.006 * o;
    const cracks = try m.cells(.{ .size = .{ 0.085, 0.075 }, .seed = 7, .bend = .{ .x = shift, .y = try m.scale(other, 0.0016) } });
    for (out.height, out.color, out.roughness, level, swell, roll, lump, other, grain, cracks.inside) |*h, *c, *r, flat, s, o, l, l2, g, in| {
        const fill = flat - 0.0020 + 0.0012 * l;
        const over = smooth(-0.0010, 0.0014, fill - h.*);
        h.* = lerp(h.*, @max(h.*, fill), over);
        const silt = shade(mix(.{ 0.078, 0.057, 0.038 }, .{ 0.150, 0.115, 0.080 }, 0.45 + 0.2 * o + 0.12 * l), 1 + 0.05 * g);
        const film = std.math.clamp(@max(over, 0.40 + 0.25 * l2), 0, 1);
        c.* = mix(c.*, silt, 0.9 * film);
        r.* = lerp(r.*, 0.74, film);
        // The swells dry first, shrink and crack.
        const dry = smooth(0.5, 1.5, s + 0.35 * o);
        const crack = (1 - smooth(0.012, 0.055, in)) * smooth(0.3, 0.8, dry);
        h.* += 0.0012 * smooth(0, 0.35, in) * dry - 0.0045 * crack;
        c.* = shade(mix(c.*, .{ 0.225, 0.180, 0.130 }, 0.6 * dry * (1 - crack)), 1 - 0.7 * crack);
        r.* = lerp(r.*, 0.90, dry);
    }

    // Water stands to one level, and soaks up from it.
    const base = try m.blur(out.height, 0.12);
    const rise = try m.field();
    for (rise, base, out.height) |*v, b, h| v.* = 0.75 * b + 0.25 * h;
    const above = try m.ranked(rise);
    const smoothed = try m.blur(out.height, 0.004);
    const water = lowest(out.height, try m.ranked(out.height), 0.11);
    for (out.height, out.color, out.roughness, above, lump, smoothed) |*h, *c, *r, a, l, film| {
        const wet = smooth(0.80, 0.35, a + 0.05 * l);
        // A film of water fills its grain.
        h.* = lerp(h.*, film, 0.85 * wet);
        const pool = smooth(-0.0003, 0.0006, water - h.*);
        c.* = shade(c.*, (1 - 0.52 * wet) * (1 - 0.30 * smooth(0, 0.012, water - h.*)));
        r.* = lerp(lerp(r.*, 0.30 + 0.04 * l, 0.9 * wet), 0.06, pool);
        h.* = @max(h.*, lerp(h.*, water, pool));
    }
    const open = try m.openness(out.height, 0.012);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.4 + 0.6 * smooth(0.35, 0.95, o));
    return out;
}

/// The height that a share of the tile lies below.
fn lowest(height: material.Field, rank: material.Field, share: f32) f32 {
    var out = -std.math.inf(f32);
    for (height, rank) |h, r| {
        if (r <= share) out = @max(out, h);
    }
    return out;
}

const Twig = struct {
    s: material.Surface,
    bed: material.Field,

    pub fn draw(t: Twig, at: material.Spot) void {
        const q = at.random;
        const off = (at.y - 0.27 * @sin(2.2 * at.x + std.math.tau * q[2])) / (0.4 * (0.55 + 0.35 * @sin(1.7 * at.x + 6 * q[1])));
        if (@abs(off) >= 1) return;
        const h = t.bed[at.middle] + 0.5 * at.half[1] * @sqrt(1 - off * off) * (1.2 - 0.8 * q[0]) - 0.0012 * q[3];
        if (h <= t.s.height[at.texel]) return;
        t.s.height[at.texel] = h;
        t.s.color[at.texel] = shade(mix(.{ 0.030, 0.021, 0.014 }, .{ 0.085, 0.060, 0.040 }, q[0]), 1 - 0.35 * @abs(off) + 0.2 * @sin(40 * off + 9 * at.x));
        t.s.roughness[at.texel] = 0.7;
    }
};

const Leaf = struct {
    s: material.Surface,
    bed: material.Field,
    rot: material.Field,

    pub fn draw(l: Leaf, at: material.Spot) void {
        const q = at.random;
        const side = @abs(at.y);
        const width = 0.62 * std.math.pow(f32, 1 - at.x * at.x, 0.7) * (1 + 0.25 * at.x) * (1 - 0.10 * @abs(@sin(16 * at.x + 3 * side)));
        const rot = l.rot[at.texel];
        if (side >= width or 0.6 * rot + 1.2 * q[3] > 1.55) return;
        const vein = @mod((at.x - 0.6 * side) * 5, 1) - 0.5;
        const ribs = smooth(0.06, 0, side) + 0.5 * smooth(0.15, 0, @abs(vein)) * smooth(0.02, 0.05, side);
        // It lies half on what is under it and half in it.
        const h = lerp(l.s.height[at.texel], l.bed[at.middle], 0.25) + 0.0010 + 0.004 * (q[1] - 0.35) * (at.x * at.x + at.y * at.y) + 0.0005 * ribs;
        if (h <= l.s.height[at.texel]) return;
        l.s.height[at.texel] = h;
        l.s.color[at.texel] = shade(mix(.{ 0.040, 0.026, 0.016 }, .{ 0.145, 0.088, 0.046 }, std.math.pow(f32, q[0], 1.4)), (1 - 0.25 * ribs) * (1 + 0.12 * rot));
        l.s.roughness[at.texel] = 0.62;
    }
};
