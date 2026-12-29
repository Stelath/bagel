//! A bike trail down dry hills: ochre dust that tyres have rolled smooth, drawn out along the tile, with broken bits of its
//! sandstone trodden in and a few that lie loose. `stony_bank.zig` is the earth beside it, where nobody rides.

const std = @import("std");
const material = @import("material");
const gravel = @import("river_gravel.zig");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const lerp = material.lerp;

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 1.5, .specular = 0.3 };

/// The dust that lies on it, the earth inside, and what the iron that dyes it makes of the stones, which are of the same rock.
pub const Soil = struct {
    dust: material.Color = .{ 0.340, 0.222, 0.128 },
    earth: material.Color = .{ 0.235, 0.137, 0.072 },
    rust: material.Color = .{ 1.25, 0.90, 0.60 },
};

pub fn make(m: material.Maker) !material.Surface {
    return laid(m, .{}, 0, &.{
        .{ .count = 5, .long = .{ 0.06, 0.12 }, .sunk = 1.5, .worn = .{ 0.15, 0.5 }, .rocks = &.{.sandstone} },
        .{ .count = 110, .long = .{ 0.018, 0.055 }, .sunk = 1.3, .worn = .{ 0.1, 0.45 }, .rocks = &.{.sandstone} },
        .{ .count = 900, .long = .{ 0.005, 0.018 }, .sunk = 0.8, .worn = .{ 0.1, 0.5 }, .rocks = &.{.sandstone} },
        .{ .count = 9000, .long = .{ 0.002, 0.005 }, .sunk = 0.5, .rocks = &.{.sandstone} },
    });
}

/// The earth, from 0, ridden smooth, to 1, broken into clods; and its stones.
pub fn laid(m: material.Maker, soil: Soil, loose: f32, stones: []const gravel.Range) !material.Surface {
    const broad = try m.noise(.{ .size = .{ 0.4, 0.7 }, .seed = 1, .octaves = 4, .gain = 0.55 });
    const drawn = try m.noise(.{ .size = .{ 0.05, 1.0 }, .seed = 2, .octaves = 5, .gain = 0.6 });
    const uneven = try m.noise(.{ .size = .{ 0.06, 0.06 }, .seed = 3, .octaves = 5, .gain = 0.55 });
    const grain = try m.noise(.{ .size = .{ 0.005, 0.005 }, .seed = 4, .octaves = 3, .gain = 0.8 });
    const clods = try m.patches(.{ .density = 420, .size = .{ 0.055, 0.042 }, .smallest = 0.2, .fine = 2.5, .corners = 0.7, .bend = .{ .x = try m.scale(uneven, 0.004), .y = try m.scale(broad, 0.004) }, .seed = 5 });

    const out = try m.surface();
    for (out.height, out.color, out.roughness, 0..) |*h, *c, *r, i| {
        h.* = lerp(0.004, 0.010, loose) * broad[i] + lerp(0.0009, 0, loose) * drawn[i] + lerp(0.0010, 0.0050, loose) * uneven[i] + 0.0004 * grain[i];
        // What was ridden lies under its own dust; broken earth shows its darker inside.
        const dusty = smooth(-2.4, 1.0, 0.6 * broad[i] + 0.12 * drawn[i] + 0.25 * uneven[i] - 1.5 * loose);
        c.* = shade(mix(soil.earth, soil.dust, dusty), 1 + 0.05 * uneven[i] + 0.08 * grain[i] + 0.03 * drawn[i]);
        const on = loose * smooth(0, 0.004, clods.inside[i]);
        if (on > 0) {
            const half = clods.half[i];
            h.* += on * 0.9 * half * @sqrt(smooth(0, half, clods.inside[i]));
            c.* = mix(c.*, shade(mix(soil.earth, soil.dust, 0.55 * clods.id[i]), 0.85 + 0.25 * @mod(clods.id[i] * 31, 1) + 0.09 * grain[i]), on);
        }
        r.* = 0.93;
    }
    const bare = try m.gpa.dupe(f32, out.height);
    try gravel.stones(m, out, stones, 6);
    // Dust lies on the stones too, most on what hardly stands out.
    for (out.height, bare, out.color, grain, uneven) |h, b, *c, g, u| {
        const up = h - b;
        if (up > 0) c.* = mix(c.* * soil.rust, shade(soil.dust, 0.95 + 0.08 * g), std.math.clamp(smooth(0.014, 0.001, up) * 0.65 + 0.22 + 0.08 * u, 0, 0.9));
    }
    const open = try m.openness(out.height, 0.015);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.4 + 0.6 * smooth(0.3, 0.9, o));
    return out;
}
