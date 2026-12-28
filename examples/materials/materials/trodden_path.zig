//! A path through a wood, wet red-brown earth trodden flat: shallow dents that hold the damp, needles pressed into it, and
//! pale flecks of bleached leaf and small stones.

const material = @import("material");
const litter = @import("litter_floor.zig");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const lerp = material.lerp;

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 1.3, .specular = 0.25 };

pub fn make(m: material.Maker) !material.Surface {
    const across = try m.noise(.{ .size = .{ 0.08, 0.08 }, .seed = 1, .octaves = 4, .gain = 0.5 });
    const down = try m.noise(.{ .size = .{ 0.08, 0.08 }, .seed = 2, .octaves = 4, .gain = 0.5 });
    const crumbs = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 3, .octaves = 4, .gain = 0.6 });
    const grain = try m.noise(.{ .size = .{ 0.004, 0.004 }, .seed = 4, .octaves = 3, .gain = 0.8 });
    const steps = try m.patches(.{ .density = 26, .size = .{ 0.25, 0.17 }, .smallest = 0.4, .bend = .{ .x = try m.scale(across, 0.012), .y = try m.scale(down, 0.012) }, .seed = 5 });

    const dents = try m.field();
    for (dents, steps.inside, steps.id) |*d, in, id| d.* = smooth(0, 0.035, in) * (0.3 + 0.7 * id);
    const out = try m.surface();
    for (out.height, out.color, out.roughness, try m.blur(dents, 0.012), across, crumbs, grain) |*h, *c, *r, d, a, k, g| {
        // Trodden flat where a foot stood, crumbly between.
        const loose = 1 - 0.75 * d;
        h.* = -0.010 * d + 0.0020 * a + loose * (0.0012 * k + 0.0003 * g);
        const wet = smooth(-0.4, 1, 1.6 * d - 0.5 * a);
        c.* = shade(mix(.{ 0.032, 0.0195, 0.0185 }, .{ 0.016, 0.0098, 0.0092 }, wet), 1 + 0.18 * k + 0.12 * g);
        r.* = lerp(0.75, 0.38, wet);
    }
    m.scatter(.{ .density = 1600, .size = .{ 0.020, 0.0026 }, .smallest = 0.6, .seed = 10 }, litter.Needle{ .s = out, .bed = try m.blur(out.height, 0.004), .bright = 0.45 });

    // The flecks come in drifts.
    const drift = try m.noise(.{ .size = .{ 0.4, 0.4 }, .seed = 6, .octaves = 3 });
    for (drift) |*v| v.* = smooth(-1.6, 1.4, v.*);
    const flecks = try m.patches(.{ .density = 60, .size = .{ 0.030, 0.020 }, .smallest = 0.17, .fine = 2.2, .corners = 0.7, .where = drift, .bend = .{ .x = try m.scale(crumbs, 0.0010), .y = try m.scale(grain, 0.0006) }, .seed = 20 });
    for (flecks.inside, flecks.id, flecks.half, crumbs, grain, 0..) |in, id, half, k, g, i| {
        const cover = smooth(0, 0.0006, in);
        if (cover == 0) continue;
        // One in three is a stone, the rest scraps of leaf, browner and half sunk.
        const stone = id > 0.67;
        const dirt = smooth(0.2, 1.6, k + (if (stone) @as(f32, 0) else 0.5));
        const pale: material.Color = if (stone) .{ 0.27, 0.255, 0.24 } else .{ 0.28, 0.215, 0.165 };
        const color = shade(pale, (0.7 + 0.45 * @mod(id * 31, 1)) * (1 + 0.08 * g));
        out.height[i] += cover * (if (stone) 0.7 * half * @sqrt(smooth(0, half, in)) else 0.0008);
        out.color[i] = mix(out.color[i], mix(color, out.color[i], 0.75 * dirt), cover);
        out.roughness[i] = lerp(out.roughness[i], 0.6, cover);
    }
    const open = try m.openness(out.height, 0.010);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.45 + 0.55 * smooth(0.4, 0.95, o));
    return out;
}
