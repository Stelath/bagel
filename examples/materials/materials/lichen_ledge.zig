//! Red-brown rock that weather takes off sheet by sheet, its broken edges under pale lichen in crumbs of all sizes, its sound
//! face stained and almost bare.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 0.7, .specular = 0.6 };

pub fn make(m: material.Maker) !material.Surface {
    const wide = try m.noise(.{ .size = .{ 0.9, 0.6 }, .seed = 1, .octaves = 5, .gain = 0.55 });
    const rough = try m.noise(.{ .size = .{ 0.05, 0.03 }, .seed = 2, .octaves = 5, .gain = 0.65 });
    const drift = try m.noise(.{ .size = .{ 0.4, 0.25 }, .seed = 3, .octaves = 4 });
    const by: material.Bend = .{ .x = try m.scale(rough, 0.004), .y = try m.field() };
    for (by.y, drift, rough) |*y, d, r| y.* = 0.014 * d + 0.0018 * r;
    // Its sheets lie nearly level, thick and thin, and end where they broke.
    const thick = try m.bend(try m.noise(.{ .size = .{ 0.36, 0.11 }, .seed = 4, .octaves = 5, .gain = 0.55 }), by);
    const thin = try m.bend(try m.noise(.{ .size = .{ 0.13, 0.035 }, .seed = 5, .octaves = 4, .gain = 0.6 }), by);
    const grain = try m.noise(.{ .size = .{ 0.012, 0.007 }, .seed = 6, .octaves = 5, .gain = 0.8 });
    const speck = try m.noise(.{ .size = .{ 0.0022, 0.0022 }, .seed = 7, .octaves = 2, .gain = 0.9 });
    const streak = try m.bend(try m.noise(.{ .size = .{ 0.22, 0.012 }, .seed = 8, .octaves = 5, .gain = 0.75 }), by);
    const rust = try m.noise(.{ .size = .{ 0.30, 0.16 }, .seed = 9, .octaves = 6, .gain = 0.68 });
    const skin = try m.noise(.{ .size = .{ 0.5, 0.3 }, .seed = 10, .octaves = 5, .gain = 0.62 });

    const out = try m.surface();
    const broken = try m.field();
    const edge = try m.field();
    for (out.height, broken, edge, wide, thick, thin, rough, grain, streak) |*h, *b, *e, w, t, n, r, g, s| {
        b.* = smooth(-0.55, 0.35, w + 0.25 * t);
        const plate = sheet(t * 1.5 + 0.10 * r);
        const flake = sheet(n * 1.3 + 0.10 * r);
        h.* = 0.0060 * w + b.* * (0.0062 * plate[0] + 0.0013 * flake[0] + 0.0006 * r) + 0.0003 * (1 - b.*) * r + 0.00016 * g + 0.00025 * s;
        e.* = b.* * @max(plate[1], 0.6 * flake[1]);
    }
    // A few joints stand across the sheets.
    const joints = try m.cells(.{ .size = .{ 0.7, 0.5 }, .seed = 12, .bend = .{ .x = try m.scale(drift, 0.05), .y = try m.scale(wide, 0.05) } });
    for (out.height, joints.inside, broken, rough) |*h, in, b, r| h.* -= 0.006 * (1 - smooth(0.001, 0.010, in + 0.0015 * r)) * b;
    const open = try m.openness(out.height, 0.02);
    for (out.color, out.roughness, broken, edge, rust, skin, streak, grain, speck, open) |*c, *q, b, e, u, k, s, g, p, o| {
        const sound = mix(.{ 0.044, 0.027, 0.0215 }, .{ 0.062, 0.030, 0.0195 }, smooth(-0.8, 1.4, u + 0.5 * s));
        const fresh = mix(.{ 0.028, 0.0145, 0.0105 }, .{ 0.066, 0.026, 0.0130 }, smooth(-0.6, 1.5, 0.8 * u + 0.7 * s));
        c.* = mix(sound, fresh, 0.85 * b);
        // A dark skin of manganese where water sat.
        c.* = mix(c.*, .{ 0.0225, 0.0165, 0.0155 }, 0.75 * smooth(0.1, 1.1, k + 0.35 * s));
        c.* = mix(c.*, .{ 0.086, 0.034, 0.0140 }, 0.36 * smooth(1.1, 2.1, u + 0.5 * s + 0.25 * g));
        c.* = shade(c.*, (1 + 0.13 * g + 0.12 * p + 0.10 * s) * (1 + 0.25 * e));
        c.* = shade(c.*, 0.30 + 0.70 * smooth(0.30, 0.95, o));
        q.* = 0.80 + 0.05 * k;
    }

    const shelter = try m.noise(.{ .size = .{ 0.55, 0.13 }, .seed = 13, .octaves = 6, .gain = 0.72 });
    const where = try m.field();
    for (where, broken, wide, shelter, open) |*w, b, a, s, o| w.* = std.math.clamp((0.07 + 0.30 * b + 0.06 * a + 0.20 * s) * smooth(0.10, 0.75, o), 0.03, 0.72);
    try m.crumbs(out, .{ .where = where, .heap = 0.045, .large = 0.0095, .colors = .{ .{ 0.120, 0.112, 0.080 }, .{ 0.290, 0.282, 0.222 } }, .seed = 20 });
    for (where, rust, skin) |*w, u, k| w.* = 0.10 * smooth(0.6, 1.8, 0.7 * u - 0.7 * k);
    try m.crumbs(out, .{ .where = where, .heap = 0.03, .large = 0.007, .rise = 0.001, .colors = .{ .{ 0.17, 0.115, 0.070 }, .{ 0.31, 0.225, 0.140 } }, .seed = 40 });

    const deep = try m.openness(out.height, 0.006);
    for (out.color, deep) |*c, o| c.* = shade(c.*, 0.45 + 0.55 * smooth(0.35, 0.95, o));
    return out;
}

/// The height of a stack of sheets that ends where `x` passes from one whole number to the next, and how near that edge is.
fn sheet(x: f32) [2]f32 {
    const floor = @floor(x);
    const f = x - floor;
    return .{ floor + smooth(0.80, 1, f) + 0.25 * f, smooth(0.70, 0.95, f) };
}
