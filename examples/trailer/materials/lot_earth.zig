//! Dry red earth that wheels and a blade have pressed flat: drawn into streaks down the tile, cracked where its crust dried,
//! with crumbs and small stones trodden in. `lot_earth_loose.zig` is the same earth broken up.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 4, 4 };
pub const finish: material.Finish = .{ .vary = 1.6, .specular = 0.35 };

/// The earth's own colour, and that of its dust.
pub const color: material.Color = .{ 0.190, 0.086, 0.060 };
pub const dust: material.Color = .{ 0.258, 0.135, 0.098 };

pub fn make(m: material.Maker) !material.Surface {
    const broad = try m.noise(.{ .size = .{ 0.8, 1.7 }, .seed = 1, .octaves = 4, .gain = 0.6 });
    const drawn = try m.noise(.{ .size = .{ 0.07, 1.3 }, .seed = 2, .octaves = 5, .gain = 0.65 });
    const uneven = try m.noise(.{ .size = .{ 0.09, 0.12 }, .seed = 3, .octaves = 5, .gain = 0.55 });
    const grain = try m.noise(.{ .size = .{ 0.007, 0.007 }, .seed = 4, .octaves = 3, .gain = 0.8 });
    const plates = try m.cells(.{ .size = .{ 0.13, 0.17 }, .seed = 5, .bend = .{ .x = try m.scale(uneven, 0.012), .y = try m.scale(drawn, 0.010) } });
    // Crumbs lie in drifts.
    const strewn = try m.noise(.{ .size = .{ 0.35, 0.6 }, .seed = 6, .octaves = 4, .gain = 0.7 });
    for (strewn) |*s| s.* = 0.10 + 0.9 * smooth(0.2, 2.0, s.*);
    const crumbs = try m.patches(.{ .density = 1500, .size = .{ 0.026, 0.020 }, .smallest = 0.14, .fine = 3, .corners = 0.7, .where = strewn, .bend = .{ .x = try m.scale(grain, 0.0006), .y = try m.scale(uneven, 0.0008) }, .seed = 7 });

    const out = try m.surface();
    for (out.height, out.color, out.roughness, 0..) |*h, *c, *r, i| {
        const dry = smooth(0.2, 1.4, broad[i] + 0.3 * uneven[i]);
        const crack = smooth(0.06, 0.015, plates.inside[i]) * dry;
        h.* = 0.0030 * broad[i] + 0.0006 * drawn[i] + 0.0022 * uneven[i] + 0.0005 * grain[i] - 0.004 * crack;
        c.* = shade(mix(color, dust, smooth(-1.4, 1.8, 0.8 * broad[i] + 0.2 * drawn[i] + 0.3 * uneven[i])), (1 + 0.07 * uneven[i] + 0.09 * grain[i] + 0.03 * drawn[i]) * (1 - 0.65 * crack));
        const on = smooth(0, 0.0012, crumbs.inside[i]);
        if (on > 0) {
            const half = crumbs.half[i];
            h.* += on * 0.8 * half * @sqrt(smooth(0, half, crumbs.inside[i]));
            c.* = mix(c.*, shade(mix(color, dust, crumbs.id[i]), 0.8 + 0.35 * @mod(crumbs.id[i] * 31, 1) + 0.08 * grain[i]), on);
        }
        r.* = 0.9;
    }
    const open = try m.openness(out.height, 0.012);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.4 + 0.6 * smooth(0.35, 0.95, o));
    return out;
}
