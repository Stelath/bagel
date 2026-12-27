//! The floor of a spruce wood: needles in loose mats over damp black soil, with crumbled leaves, bark flakes and bits of
//! twig among them.

const material = @import("material");
const litter = @import("litter_floor.zig");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 1.3, .specular = 0.15 };

// Rain has taken the red out of them.
const wet: [4]material.Color = .{ .{ 0.040, 0.029, 0.021 }, .{ 0.092, 0.066, 0.050 }, .{ 0.165, 0.122, 0.092 }, .{ 0.26, 0.21, 0.155 } };

// Rain has taken the red out of them.
const wet: [4]material.Color = .{ .{ 0.040, 0.029, 0.021 }, .{ 0.092, 0.066, 0.050 }, .{ 0.165, 0.122, 0.092 }, .{ 0.26, 0.21, 0.155 } };

pub fn make(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.35, 0.35 }, .seed = 1, .octaves = 4 });
    const lumps = try m.noise(.{ .size = .{ 0.03, 0.03 }, .seed = 2, .octaves = 4, .gain = 0.55 });
    const grain = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 3, .octaves = 4, .gain = 0.8 });
    const wear = try m.noise(.{ .size = .{ 0.008, 0.008 }, .seed = 4, .octaves = 3, .gain = 0.6 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, swell, lumps, grain) |*h, *c, *r, s, l, g| {
        h.* = 0.0035 * s + 0.0022 * l + 0.0004 * g;
        c.* = shade(mix(.{ 0.009, 0.006, 0.004 }, .{ 0.026, 0.017, 0.010 }, 0.4 + 0.25 * l), 1 + 0.2 * g);
        r.* = 0.5;
    }
    // Rain has washed them together, and off a sixth of the ground.
    const mats = try m.noise(.{ .size = .{ 0.16, 0.12 }, .seed = 5, .octaves = 4, .gain = 0.55 });
    for (mats, swell) |*v, s| v.* = 0.04 + 0.96 * smooth(-1.3, -0.3, v.* + 0.3 * s);

    for ([_]f32{ 1, 0.8, 0.5 }, [_]f32{ 0.45, 0.6, 0.8 }, 0..) |age, bright, i| {
        const seed: u32 = @intCast(i);
        m.scatter(.{ .density = 420, .size = .{ 0.040, 0.026 }, .smallest = 0.35, .fine = 1.5, .where = mats, .seed = 20 + seed }, litter.Leaf{ .s = out, .bed = try m.blur(out.height, 0.006), .grain = grain, .wear = wear, .age = age });
        m.scatter(.{ .density = 17000, .size = .{ 0.020, 0.0026 }, .smallest = 0.6, .where = mats, .seed = 30 + seed }, litter.Needle{ .s = out, .bed = try m.blur(out.height, 0.003), .bright = bright, .tones = wet });
        const bark = try m.patches(.{ .density = 40, .size = .{ 0.030, 0.018 }, .smallest = 0.3, .fine = 1.5, .corners = 0.8, .where = mats, .bend = .{ .x = try m.scale(grain, 0.0008), .y = try m.scale(wear, 0.0008) }, .seed = 40 + seed });
        const bed = try m.blur(out.height, 0.008);
        for (bark.inside, bark.id, bark.x, bed, grain, 0..) |in, id, x, under, g, k| {
            const top = under + 0.0015 + 0.0015 * x * (2 * id - 1);
            if (in <= 0 or top < out.height[k]) continue;
            out.height[k] = top;
            out.color[k] = shade(mix(.{ 0.034, 0.021, 0.014 }, .{ 0.088, 0.060, 0.044 }, id), 1 + 0.25 * g);
            out.roughness[k] = 0.85;
        }
    }
    m.scatter(.{ .density = 90, .size = .{ 0.070, 0.0080 }, .smallest = 0.3, .fine = 1.5, .where = mats, .seed = 50 }, litter.Stick{ .s = out, .bed = try m.blur(out.height, 0.006), .grain = grain });

    const open = try m.openness(out.height, 0.010);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.1 + 0.9 * smooth(0.35, 0.92, o));
    return out;
}
