//! The wood of a dead trunk whose bark is gone: grey fibres down the tile, split along them, and where rot has got in brown
//! and broken into cubes.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.3, 0.6 };
pub const finish: material.Finish = .{ .vary = 0.4, .specular = 0.4 };

pub fn make(m: material.Maker) !material.Surface {
    const sway = try m.noise(.{ .size = .{ 0.10, 0.20 }, .seed = 1, .octaves = 3 });
    const rough = try m.noise(.{ .size = .{ 0.012, 0.018 }, .seed = 2, .octaves = 3 });
    const by: material.Bend = .{ .x = try m.scale(sway, 0.006), .y = try m.field() };
    @memset(by.y, 0);
    // Years, and the fibres in them.
    const years = try m.bend(try m.noise(.{ .size = .{ 0.007, 0.25 }, .seed = 3, .octaves = 2 }), by);
    const fibre = try m.bend(try m.noise(.{ .size = .{ 0.0011, 0.035 }, .seed = 4, .octaves = 3, .gain = 0.7 }), by);
    const grain = try m.noise(.{ .size = .{ 0.0015, 0.0015 }, .seed = 5, .octaves = 2, .gain = 0.8 });
    const splits = try m.patches(.{ .density = 260, .size = .{ 0.008, 0.30 }, .smallest = 0.18, .fine = 1.6, .turn = 0.05, .bend = by, .seed = 6 });
    // Rot starts from the splits.
    const spread = try m.noise(.{ .size = .{ 0.05, 0.24 }, .seed = 7, .octaves = 5, .gain = 0.6 });
    for (spread, splits.inside) |*s, in| s.* += 0.5 * smooth(-0.001, 0.001, in);
    const rot = try m.ranked(spread);
    const cubes = try m.cells(.{ .size = .{ 0.015, 0.022 }, .jitter = 0.45, .seed = 8, .bend = .{ .x = try m.scale(rough, 0.0012), .y = try m.scale(rough, -0.0014) } });

    const out = try m.surface();
    for (out.height, out.color, out.roughness, years, fibre, grain, rot, cubes.inside, cubes.id, cubes.tilt, 0..) |*h, *c, *r, year, f, g, share, in, id, tilt, i| {
        const rotten = smooth(0.60, 0.74, share + 0.04 * f);
        const sound: material.Color = mix(mix(.{ 0.115, 0.090, 0.066 }, .{ 0.225, 0.188, 0.146 }, 0.5 + 0.2 * year + 0.22 * f), .{ 0.115, 0.066, 0.036 }, 0.75 * smooth(0.40, 0.68, share + 0.03 * f));
        const brown = shade(mix(.{ 0.060, 0.030, 0.016 }, .{ 0.155, 0.082, 0.042 }, 0.2 + 0.6 * id + 0.12 * f), 1 + 0.12 * g);
        const gap = (1 - smooth(0.02, 0.10 + 0.08 * id, in)) * smooth(-1.2, 0.4, g + 2 * id);
        // Rot shrinks: it lies deeper, and its cubes stand apart and lean.
        h.* = 0.0006 * year + 0.0005 * f + 0.00006 * g - rotten * (0.0035 + 0.0030 * gap - 0.0022 * id - 0.0010 * tilt);
        c.* = mix(sound, shade(brown, 1 - 0.55 * gap), rotten);
        r.* = 0.88 + 0.07 * rotten;
        const split = smooth(0, 0.0012, splits.inside[i]);
        h.* -= 0.007 * split * smooth(0, 0.8, splits.inside[i] / @max(splits.half[i], 1e-4));
        c.* = shade(c.*, 1 - 0.55 * split);
    }
    const open = try m.openness(out.height, 0.006);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.25 + 0.75 * smooth(0.35, 0.95, o));
    return out;
}
