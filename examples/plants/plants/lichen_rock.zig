//! Weathered granite under lichens: map lichen in yellow-green with its black rim, grey-white crusts and a few of orange.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 1.2, 1.2 };

pub fn make(m: material.Maker) !material.Surface {
    const lumps = try m.noise(.{ .size = .{ 0.16, 0.16 }, .seed = 1, .octaves = 7, .gain = 0.55 });
    const veins = try m.noise(.{ .size = .{ 0.5, 0.35 }, .seed = 2, .octaves = 4 });
    const parts = try m.noise(.{ .size = .{ 0.2, 0.2 }, .seed = 3, .octaves = 2 });
    const grains = try m.cells(.{ .size = .{ 0.0045, 0.0045 }, .seed = 4 });
    const frayed = try m.noise(.{ .size = .{ 0.02, 0.02 }, .seed = 5, .octaves = 4, .gain = 0.7 });
    const where = try m.noise(.{ .size = .{ 0.4, 0.4 }, .seed = 6, .octaves = 3 });
    const wander: material.Bend = .{ .x = try m.scale(frayed, 0.0025), .y = try m.scale(lumps, 0.004) };
    const large = try m.cells(.{ .size = .{ 0.075, 0.075 }, .seed = 7, .bend = wander });
    const small = try m.cells(.{ .size = .{ 0.026, 0.026 }, .seed = 8, .bend = wander });
    // The crust itself is cracked into islands a millimetre or two wide.
    const islands = try m.cells(.{ .size = .{ 0.0022, 0.0022 }, .seed = 9 });

    const out = try m.surface();
    for (out.height, out.color, out.roughness, lumps, veins, parts, 0..) |*h, *c, *r, l, v, s, i| {
        const crack = smooth(0.035, 0, @abs(v)) * smooth(0.2, 0.8, s);
        const id = grains.id[i];
        // Feldspar, quartz and mica.
        const grain: material.Color = if (id < 0.55) .{ 0.27, 0.245, 0.215 } else if (id < 0.85) .{ 0.17, 0.165, 0.16 } else .{ 0.045, 0.043, 0.042 };
        c.* = shade(mix(grain, .{ 0.20, 0.18, 0.155 }, 0.35), 1 + 0.16 * l - 0.6 * crack);
        h.* = 0.006 * l + 0.0004 * grains.tilt[i] - 0.006 * crack;
        r.* = 0.82 - 0.2 * @as(f32, if (id >= 0.85) 1 else 0);

        for ([_]material.CellShape{ large, small }, 0..) |of, n| {
            const kind = of.id[i];
            // Colonies stand together, and each has grown for its own time.
            const age = 0.62 * (kind * 7 - @floor(kind * 7)) + 0.3 * where[i] + 0.12;
            const in = age - (1 - of.inside[i]) + 0.05 * frayed[i];
            if (age < 0.2 or in < 0) continue;
            const crust = smooth(0, 0.05, in);
            const rim = smooth(0.09, 0.04, in);
            const yellow = kind < 0.45;
            var color: material.Color = if (yellow) .{ 0.27, 0.31, 0.045 } else if (kind < 0.88) .{ 0.36, 0.375, 0.33 } else .{ 0.52, 0.20, 0.025 };
            color = shade(color, 0.85 + 0.35 * islands.id[i] + 0.1 * frayed[i]);
            const gap = smooth(0.25, 0.05, islands.inside[i]);
            color = mix(color, if (yellow) .{ 0.03, 0.03, 0.022 } else shade(color, 0.45), 0.75 * gap);
            if (yellow) color = mix(color, .{ 0.022, 0.022, 0.018 }, rim);
            // The oldest of them die from the middle.
            const bare = smooth(0.55, 0.75, in + 0.1 * frayed[i]) * @as(f32, if (n == 0) 1 else 0);
            const here = crust * (1 - 0.8 * bare);
            c.* = mix(c.*, color, here);
            h.* += here * 0.0009 * (1 - gap);
            r.* = material.lerp(r.*, 0.95, here);
        }
    }
    return out;
}
