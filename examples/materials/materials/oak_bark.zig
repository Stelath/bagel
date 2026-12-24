//! The bark of an old oak: ridges that part and meet again, broken across into plates and those into flakes, dark and
//! damp in the furrows, weathered grey on the crests, with a film of algae and crusts of lichen.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 1, 2 };
pub const finish: material.Finish = .{ .vary = 1.3, .specular = 0.5 };

pub fn make(m: material.Maker) !material.Surface {
    // Nothing on a tree is straight: these push every other pattern about.
    const sway = try m.noise(.{ .size = .{ 0.16, 0.34 }, .seed = 1, .octaves = 3 });
    const jitter = try m.noise(.{ .size = .{ 0.02, 0.03 }, .seed = 2, .octaves = 3 });
    const drop = try m.noise(.{ .size = .{ 0.05, 0.12 }, .seed = 3, .octaves = 3 });
    const across = try m.field();
    const down = try m.field();
    for (across, down, sway, jitter, drop) |*x, *y, s, j, d| {
        x.* = 0.009 * s + 0.0009 * j;
        y.* = 0.011 * d + 0.0006 * j;
    }

    const by: material.Bend = .{ .x = across, .y = down };
    const furrows = try m.bend(try m.noise(.{ .size = .{ 0.036, 0.2 }, .seed = 4, .octaves = 2, .gain = 0.6 }), by);
    const plates = try m.cells(.{ .size = .{ 0.027, 0.052 }, .seed = 5, .bend = by });
    const flakes = try m.cells(.{ .size = .{ 0.009, 0.015 }, .seed = 6, .bend = by });
    const breaks = try m.bend(try m.noise(.{ .size = .{ 0.055, 0.03 }, .seed = 11, .octaves = 2 }), by);
    const fibres = try m.bend(try m.noise(.{ .size = .{ 0.004, 0.022 }, .seed = 7, .octaves = 5, .gain = 0.8 }), by);
    const grain = try m.noise(.{ .size = .{ 0.009, 0.012 }, .seed = 8, .octaves = 6, .gain = 0.82 });

    const height = try m.field();
    const crest = try m.field();
    for (height, crest, furrows, breaks, plates.inside, plates.id, plates.tilt, flakes.inside, flakes.id, flakes.tilt, fibres, grain, jitter) |*h, *c, f, b, pe, pi, pt, fe, fi, ft, fib, g, j| {
        c.* = smooth(-1.0, 0.1, f + 0.15 * j + 0.1 * g);
        const crack = 1 - smooth(0.0, 0.2, pe + 0.03 * j + 0.03 * g);
        // Cracks straight across a ridge, where the trunk grew longer than its bark.
        const split = 1 - smooth(0.0, 0.16, @abs(b) + 0.03 * g);
        const chip = 1 - smooth(0.0, 0.25, fe + 0.05 * g);
        const plate = 0.003 * pi + 0.0022 * pt - 0.004 * crack - 0.003 * split * smooth(0.3, 0.8, pi);
        const flake = 0.0015 * fi + 0.0012 * ft - 0.0006 * chip;
        h.* = 0.0095 * c.* + (0.45 + 0.55 * c.*) * (plate + flake) + 0.00024 * fib + 0.0003 * g;
    }

    const color = try m.colors();
    const roughness = try m.field();
    const near = try m.blur(height, 0.0025);
    const wide = try m.blur(height, 0.015);
    const patches = try m.noise(.{ .size = .{ 0.25, 0.4 }, .seed = 9, .octaves = 4 });
    const spots = try m.noise(.{ .size = .{ 0.03, 0.045 }, .seed = 10, .octaves = 5, .gain = 0.6 });
    for (color, roughness, height, near, wide, crest, plates.id, flakes.id, fibres, grain, patches, spots) |*c, *r, h, n, w, top, pi, fi, fib, g, p, s| {
        const lie = smooth(-0.008, 0.007, h - w); // 0 deep in a furrow, 1 on a crest
        var bark = mix(.{ 0.030, 0.019, 0.011 }, .{ 0.108, 0.073, 0.036 }, smooth(0, 0.55, lie));
        bark = mix(bark, .{ 0.158, 0.122, 0.078 }, smooth(0.5, 1, lie));
        // Each plate has weathered in its own way: some red where the outer layer fell, some grey.
        bark = mix(bark, bark * material.Color{ 1.35, 0.95, 0.7 }, smooth(0.6, 1, fi) * 0.6);
        bark = mix(bark, .{ 0.130, 0.124, 0.098 }, smooth(0.6, 1, pi) * 0.6 * top);
        bark = shade(bark, 1 + 0.09 * fib + 0.17 * g + 0.3 * (fi - 0.5) + 110 * @max(@min(h - n, 0.0012), -0.003));
        const algae = smooth(0.1, 1.6, p + 0.5 * s) * (0.35 + 0.65 * lie);
        bark = mix(bark, bark * material.Color{ 0.78, 0.95, 0.35 } + material.Color{ 0.003, 0.008, 0 }, algae * 0.85);
        const lichen = smooth(2.1, 2.3, s + 0.35 * p + 0.1 * g) * smooth(0.45, 0.75, lie);
        bark = mix(bark, shade(.{ 0.25, 0.28, 0.21 }, 1 + 0.2 * g), lichen * 0.8);
        c.* = bark;
        r.* = 0.95 - 0.05 * lie + 0.02 * g;
    }
    return .{ .height = height, .color = color, .roughness = roughness };
}
