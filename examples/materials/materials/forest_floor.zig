//! The floor of an oak wood in autumn: crumbly soil and twigs under several layers of fallen leaves, the oldest rotted
//! dark, the newest curled and orange.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 1.2, 1.2 };

pub fn make(m: material.Maker) !material.Surface {
    const lumps = try m.noise(.{ .size = .{ 0.12, 0.12 }, .seed = 1, .octaves = 5, .gain = 0.6 });
    const crumbs = try m.cells(.{ .size = .{ 0.008, 0.008 }, .seed = 2 });
    const grain = try m.noise(.{ .size = .{ 0.008, 0.008 }, .seed = 3, .octaves = 4, .gain = 0.8 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (out.height, out.color, out.roughness, lumps, crumbs.edge, crumbs.id, grain) |*h, *c, *r, l, edge, id, g| {
        h.* = 0.006 * l + 0.0025 * smooth(0, 0.8, edge) * id + 0.0004 * g;
        c.* = shade(mix(.{ 0.018, 0.011, 0.007 }, .{ 0.07, 0.045, 0.028 }, id * smooth(0, 0.5, edge)), 1 + 0.2 * g);
        r.* = 0.95;
    }
    m.scatter(.{ .density = 160, .size = .{ 0.14, 0.006 }, .smallest = 0.2, .seed = 4 }, Twig{ .s = out, .grain = grain });
    for (0..3) |i| {
        const age = 1 - @as(f32, @floatFromInt(i)) / 2;
        // A leaf lies on what is under it, smoothed: it bridges the gaps.
        const bed = try m.blur(out.height, 0.012);
        m.scatter(.{ .density = 260 - 60 * @as(f32, @floatFromInt(i)), .size = .{ 0.115, 0.07 }, .smallest = 0.55, .seed = @intCast(5 + i) }, Leaf{ .s = out, .bed = bed, .grain = grain, .age = age });
    }
    const open = try m.openness(out.height, 0.02);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.35 + 0.65 * smooth(0.45, 0.95, o));
    return out;
}

const Twig = struct {
    s: material.Surface,
    grain: material.Field,

    pub fn draw(t: Twig, at: material.Spot) void {
        const y = at.y + 0.5 * @sin(3 * at.x + 6 * at.random[0]) - 0.2;
        const round = 1 - 4 * y * y;
        if (round <= 0) return;
        t.s.height[at.texel] = @max(t.s.height[at.texel], t.s.height[at.middle] + 0.004 * @sqrt(round));
        t.s.color[at.texel] = shade(mix(.{ 0.05, 0.032, 0.02 }, .{ 0.15, 0.115, 0.08 }, at.random[1]), 1 + 0.2 * t.grain[at.texel]);
    }
};

const Leaf = struct {
    s: material.Surface,
    bed: material.Field,
    grain: material.Field,
    /// 1 for last year's, 0 for today's.
    age: f32,

    pub fn draw(l: Leaf, at: material.Spot) void {
        // An oak leaf: widest past the middle, four round lobes a side, a stalk.
        const along = (at.x + 0.9) / 1.75;
        const side = @abs(at.y);
        const stalk = at.x < -0.6 and side < 0.03;
        const width = if (along <= 0 or along >= 1) 0 else 0.95 * std.math.pow(f32, @sin(std.math.pi * std.math.pow(f32, along, 1.35)), 0.7);
        // Lobes lean towards the tip.
        const lobe = @abs(@sin(std.math.pi * (4.2 * along - 1.1 * side + 0.15)));
        const edge = width * (0.5 + 0.5 * std.math.pow(f32, lobe, 0.6)) - side;
        if (edge < 0 and !stalk) return;
        const rib = smooth(0.035, 0.008, side);
        const veins = smooth(0.2, 0.05, @abs(@sin(std.math.pi * (4.2 * along - 1.1 * side + 0.65)))) * smooth(0, 0.1, edge);
        const curl = (0.4 + at.random[0]) * (1 - 0.7 * l.age);
        const h = l.bed[at.texel] + 0.0015 + curl * (0.007 * at.y * at.y + 0.005 * at.x * at.x) + 0.0008 * (0.6 * rib + 0.4 * veins) + 0.00015 * l.grain[at.texel];
        // One lying well above keeps its place.
        if (h < l.s.height[at.texel] - 0.004) return;
        l.s.height[at.texel] = h;
        const fresh = material.ramp(at.random[1], &.{ .{ 0, .{ 0.15, 0.065, 0.024 } }, .{ 0.4, .{ 0.27, 0.12, 0.036 } }, .{ 0.75, .{ 0.37, 0.19, 0.06 } }, .{ 1, .{ 0.42, 0.29, 0.10 } } });
        var c = mix(fresh, .{ 0.07, 0.042, 0.026 }, 0.85 * l.age);
        c = shade(c, (0.8 + 0.4 * at.random[2]) * (1 + 0.1 * l.grain[at.texel]));
        c = mix(c, shade(c, 0.45), smooth(0.12, 0, edge) * 0.7 * at.random[3]);
        l.s.color[at.texel] = mix(c, shade(c, 1.5) + material.Color{ 0.02, 0.015, 0.005 }, 0.7 * rib + 0.35 * veins);
        l.s.roughness[at.texel] = 0.62 + 0.25 * l.age;
    }
};
