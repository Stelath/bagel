//! An old brick wall: hand-made bricks, each fired to its own red, worn round at the corners, in crumbling lime mortar,
//! with lime run out of the joints and soot in the hollows.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 1.8, 1.8 };

pub fn make(m: material.Maker) !material.Surface {
    const wander = try m.noise(.{ .size = .{ 0.09, 0.05 }, .seed = 1, .octaves = 3 });
    const sag = try m.noise(.{ .size = .{ 0.12, 0.1 }, .seed = 2, .octaves = 3 });
    const bricks = try m.tiles(.{ .size = .{ 0.225, 0.075 }, .shift = 0.5, .seed = 3, .bend = .{ .x = try m.scale(wander, 0.0014), .y = try m.scale(sag, 0.0016) } });
    const grain = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 4, .octaves = 5, .gain = 0.8 });
    const lumps = try m.noise(.{ .size = .{ 0.05, 0.04 }, .seed = 5, .octaves = 3 });
    const patches = try m.noise(.{ .size = .{ 0.5, 0.4 }, .seed = 6, .octaves = 5, .gain = 0.6 });

    const height = try m.field();
    const brick = try m.field();
    const chips = try m.noise(.{ .size = .{ 0.03, 0.02 }, .seed = 7, .octaves = 4, .gain = 0.6 });
    for (height, brick, bricks.edge, bricks.id, bricks.tilt, grain, lumps, chips) |*h, *b, e, id, tilt, g, l, c| {
        const worn = 0.005 + 0.0022 * c + 0.004 * smooth(1.2, 2.2, c);
        b.* = smooth(worn, worn + 0.0035, e);
        const face = 0.009 + 0.003 * id + 0.0014 * tilt + 0.0007 * l - 0.0012 * smooth(1.1, 1.8, g) + 0.002 * smooth(0, 0.014, e - worn);
        h.* = material.lerp(0.0012 * l + 0.0006 * g, face, b.*) + 0.00022 * g;
    }

    const color = try m.colors();
    const roughness = try m.field();
    const open = try m.openness(height, 0.03);
    // Lime washed out of the joints runs down over the bricks.
    const lime = try m.field();
    for (lime, brick, patches, chips) |*l, b, p, c| l.* = (1 - b) * smooth(0.6, 1.8, p + 0.5 * c);
    const run = try m.drip(lime, 0.05);
    for (color, roughness, brick, bricks.id, grain, lumps, chips, patches, open, run) |*c, *r, b, id, g, l, ch, p, o, lm| {
        var fired = material.ramp(id, &.{
            .{ 0, .{ 0.085, 0.032, 0.024 } },  .{ 0.25, .{ 0.20, 0.062, 0.034 } }, .{ 0.6, .{ 0.27, 0.095, 0.048 } },
            .{ 0.85, .{ 0.32, 0.14, 0.075 } }, .{ 1, .{ 0.36, 0.20, 0.12 } },
        });
        fired = shade(fired, 1 + 0.12 * l + 0.13 * g + 0.1 * ch);
        const mortar = shade(.{ 0.33, 0.30, 0.25 }, 1 + 0.1 * g + 0.08 * l);
        var wall = mix(mortar, fired, b);
        wall = mix(wall, shade(.{ 0.50, 0.48, 0.44 }, 1 + 0.08 * g), 0.5 * lm * smooth(-0.6, 0.8, ch + 0.4 * g));
        const soot = smooth(0.95, 0.55, o) * 0.6 + 0.25 * smooth(0.4, 1.6, -p);
        c.* = mix(wall, wall * material.Color{ 0.3, 0.29, 0.28 }, soot);
        r.* = 0.9 + 0.03 * g;
    }
    return .{ .height = height, .color = color, .roughness = roughness };
}
