//! Snow the wind has packed: dented all over where bits fell on it and settled, with the soft edge of a slab here and there
//! where it was scoured, and crumbs in the hollows.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 1.2, 1.2 };
pub const finish: material.Finish = .{ .vary = 0.8, .specular = 0.5, .skin = .{ 0.10, 0.11, 0.12 }, .skin_depth = 0.03 };

pub fn make(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.42, 0.26 }, .seed = 1, .octaves = 3 });
    const ragged = try m.noise(.{ .size = .{ 0.05, 0.03 }, .seed = 2, .octaves = 4, .gain = 0.6 });
    const along = try m.noise(.{ .size = .{ 0.06, 0.04 }, .seed = 3, .octaves = 4, .gain = 0.6 });
    const grain = try m.noise(.{ .size = .{ 0.0028, 0.0028 }, .seed = 4, .octaves = 3, .gain = 0.9 });
    const lumps = try m.noise(.{ .size = .{ 0.021, 0.017 }, .seed = 5, .octaves = 3, .gain = 0.55 });
    const broken = try m.noise(.{ .size = .{ 0.36, 0.30 }, .seed = 6, .octaves = 4, .gain = 0.6 });
    const by: material.Bend = .{ .x = try m.scale(ragged, 0.007), .y = try m.scale(along, 0.006) };

    const out = try m.surface();
    const dents = try m.noise(.{ .size = .{ 0.034, 0.030 }, .seed = 7, .octaves = 2, .gain = 0.45 });
    for (out.height, swell, dents, ragged) |*h, s, d, g| h.* = 0.012 * s + 0.0030 * smooth(-1.1, 0.9, d) * (1 + 0.35 * s) + 0.0005 * g;
    // The slabs: each lies on the ones before, thin, level and cut off sharp.
    const scoured = try m.field();
    for (scoured, broken) |*s, b| s.* = smooth(-0.7, 0.8, b);
    for ([_]f32{ 0.42, 0.26 }, 0..) |wide, i| {
        const seed: u32 = @intCast(i);
        const slabs = try m.patches(.{ .density = 0.12 / (wide * wide), .size = .{ wide, 0.6 * wide }, .smallest = 0.3, .corners = 0.3, .turn = 0.35, .where = scoured, .bend = by, .seed = 10 + seed });
        const bed = try m.blur(out.height, 0.03);
        for (out.height, slabs.inside, slabs.id, slabs.y, bed) |*h, in, id, y, under| {
            const on = smooth(0, 0.020, in);
            if (on == 0) continue;
            // Steep to the wind, and running out into the snow behind.
            const top = under + (0.0025 + 0.0055 * id) * smooth(-1.0, 0.5, y);
            h.* = material.lerp(h.*, @max(h.*, top), on);
        }
    }
    const open = try m.openness(out.height, 0.03);
    const low = try m.field();
    for (low, open, broken) |*l, o, b| l.* = smooth(0.95, 0.55, o) * smooth(-0.2, 0.9, b) + 0.25 * smooth(0.9, 1.7, b);
    const crumbs = try m.patches(.{ .density = 1700, .size = .{ 0.026, 0.016 }, .smallest = 0.10, .fine = 2.6, .corners = 1, .where = low, .bend = .{ .x = try m.scale(lumps, 0.0009), .y = try m.scale(ragged, 0.0009) }, .seed = 20 });
    const bed = try m.blur(out.height, 0.004);
    for (out.height, crumbs.inside, crumbs.id, crumbs.x, crumbs.y, crumbs.half, bed, lumps, grain) |*h, in, id, x, y, half, under, l, g| {
        if (in > 0) {
            // A broken bit, flat on top and leaning one way or another.
            const way = std.math.tau * @mod(id * 61, 1);
            const flat = 0.55 + 0.45 * @mod(id * 337, 1) + 0.5 * (x * @cos(way) + y * @sin(way));
            h.* = @max(h.*, under + half * std.math.clamp(@min(in / (0.55 * half), flat), 0, 1.1) + 0.0002 * l);
        }
        h.* += 0.00025 * l + 0.00014 * g;
    }
    const near = try m.openness(out.height, 0.008);
    const far = try m.openness(out.height, 0.05);
    for (out.color, out.roughness, near, far, grain) |*c, *r, n, f, g| {
        // Light goes on through it, so a hollow is hardly darker, and bluer.
        const dark = 0.15 * (1 - smooth(0.2, 0.9, n)) + 0.5 * (1 - smooth(0.4, 1, f));
        c.* = shade(mix(.{ 0.86, 0.885, 0.91 }, .{ 0.62, 0.68, 0.74 }, dark), 1 + 0.012 * g);
        r.* = 0.62;
    }
    return out;
}
