//! Bark of a grown spruce: thin round scales over each other with lifted edges, grey where they are old and red-brown where
//! one has just fallen, small lichens, and a green film of algae down the side the rain comes from.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.6, 1.2 };
pub const finish: material.Finish = .{ .vary = 0.5, .specular = 0.5 };

pub fn make(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.10, 0.22 }, .seed = 1, .octaves = 3 });
    const across = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 2, .octaves = 3 });
    const down = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 3, .octaves = 3 });
    const fibre = try m.noise(.{ .size = .{ 0.0016, 0.007 }, .seed = 4, .octaves = 4, .gain = 0.7 });
    const grain = try m.noise(.{ .size = .{ 0.0022, 0.0022 }, .seed = 5, .octaves = 3, .gain = 0.8 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, swell, fibre) |*h, *c, *r, s, f| {
        h.* = 0.0022 * s + 0.0002 * f;
        c.* = shade(.{ 0.095, 0.047, 0.029 }, 1 + 0.2 * f);
        r.* = 0.9;
    }
    // Three years' scales, the last ones smaller.
    for ([_]f32{ 0.027, 0.023, 0.018 }, 0..) |wide, i| {
        const seed: u32 = @intCast(i);
        const scales = try m.patches(.{ .density = 2.6 / (wide * wide), .size = .{ wide, 1.25 * wide }, .smallest = 0.35, .corners = 0.45, .turn = 0.5, .over = 0.7, .bend = .{ .x = try m.scale(across, 0.0011), .y = try m.scale(down, 0.0011) }, .seed = 10 + seed });
        const bed = try m.blur(out.height, 0.004);
        for (scales.inside, scales.id, scales.x, scales.y, scales.half, bed, fibre, grain, 0..) |in, id, x, y, half, under, f, g, k| {
            const cover = smooth(0, 0.0005, in);
            // Some have fallen, which bares the red below.
            if (cover == 0 or @mod(id * 23, 1) < 0.14) continue;
            const edge = smooth(0.35 * half, 0, in);
            // Held in the middle, lifted towards one end.
            const top = under + 0.0005 + 0.0008 * id + 0.0016 * edge * smooth(-0.6, 0.9, y + 0.4 * (id - 0.5) * x) + 0.00012 * f;
            if (top < out.height[k]) continue;
            const old = mix(.{ 0.112, 0.088, 0.071 }, .{ 0.168, 0.146, 0.125 }, id);
            const color = shade(mix(old, .{ 0.128, 0.078, 0.054 }, smooth(0.6, 1, @mod(id * 7, 1))), (1 + 0.16 * f + 0.08 * g) * (1 + 0.12 * edge));
            out.height[k] = material.lerp(out.height[k], top, cover);
            out.color[k] = mix(out.color[k], color, cover);
            out.roughness[k] = 0.85;
        }
    }
    try m.crust(out, .{ .density = 160, .size = 0.020, .smallest = 0.2, .colors = .{ .{ 0.15, 0.17, 0.135 }, .{ 0.27, 0.29, 0.24 } }, .rim = .{ 0.34, 0.36, 0.31 }, .edge = 0.0008, .rise = 0.0005, .grain = 0.0012, .gone = 0.2, .seed = 40 });

    const damp = try m.noise(.{ .size = .{ 0.10, 0.30 }, .seed = 6, .octaves = 4, .gain = 0.55 });
    const open = try m.openness(out.height, 0.006);
    for (out.color, damp, open, grain, 0..) |*c, d, o, g, i| {
        const film = smooth(0.35, 1.5, @cos(std.math.tau * m.place(i)[0]) + 0.45 * d + 0.15 * g);
        c.* = mix(c.*, shade(.{ 0.062, 0.085, 0.026 }, 1 + 0.15 * g), 0.62 * film * smooth(0.5, 0.9, o));
        c.* = shade(c.*, 0.25 + 0.75 * smooth(0.35, 0.95, o));
    }
    return out;
}
