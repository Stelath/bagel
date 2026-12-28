//! Barks by a few numbers, for a recipe's `materials`: ridges that part and meet again, broken across into plates and those
//! into flakes, dark in the furrows, weathered on the crests, with a film of algae and crusts of lichen. An old oak's
//! unless told otherwise; with no depth and no plates it is a smooth one, as a beech's.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const Color = material.Color;

pub const Look = struct {
    /// Metres the image covers, round the trunk and up it.
    size: [2]f32 = .{ 1, 2 },
    texels: u32 = 2048,
    /// Metres between the corners of the mesh near the ground, which has the relief too: a third of a plate shows it.
    cell: f32 = 0.018,
    /// Metres from ridge to ridge and along one, and how deep the furrows between them are.
    ridge: [2]f32 = .{ 0.036, 0.14 },
    deep: f32 = 0.0095,
    /// Metres across and along a plate, and how far they stand off each other.
    plate: [2]f32 = .{ 0.027, 0.052 },
    lift: f32 = 0.0055,
    /// In the furrows, on the way up and on the crests: the brown of a maple. An oak is greyer. Linear.
    furrow: Color = .{ 0.030, 0.019, 0.011 },
    side: Color = .{ 0.108, 0.073, 0.036 },
    crest: Color = .{ 0.158, 0.122, 0.078 },
    /// How much lighter and darker it is from one part a hand or two wide to the next, in stops: rain, dust and age, no two
    /// sides of a trunk alike.
    weather: f32 = 0.2,
    /// How much of it is green with algae and grey with lichen, 0 to 1.
    algae: f32 = 0.5,
    lichen: f32 = 0.3,
    /// How many of its cells have a pore, 0 to 1: the short corky dashes across it that a young, smooth bark breathes through,
    /// as hazel, cherry and birch show them.
    pores: f32 = 0,
};

pub fn Bark(comptime b: Look) type {
    return struct {
        pub const size = b.size;
        pub const texels = b.texels;
        pub const cell = b.cell;

        pub fn make(m: material.Maker) !material.Surface {
            return paint(m, b);
        }
    };
}

fn paint(m: material.Maker, b: Look) !material.Surface {
    const wide = b.ridge[0];
    const tall = b.ridge[1];
    // Nothing on a tree is straight: these push every other pattern about.
    const sway = try m.noise(.{ .size = .{ 4.4 * wide, 1.7 * tall }, .seed = 1, .octaves = 3 });
    const jitter = try m.noise(.{ .size = .{ 0.55 * wide, 0.15 * tall }, .seed = 2, .octaves = 3 });
    const drop = try m.noise(.{ .size = .{ 1.4 * wide, 0.6 * tall }, .seed = 3, .octaves = 3 });
    const across = try m.field();
    const down = try m.field();
    for (across, down, sway, jitter, drop) |*x, *y, s, j, d| {
        x.* = wide * (0.25 * s + 0.025 * j);
        y.* = 0.055 * tall * d + 0.017 * wide * j;
    }
    const by: material.Bend = .{ .x = across, .y = down };
    const furrows = try m.bend(try m.noise(.{ .size = b.ridge, .seed = 4, .octaves = 2, .gain = 0.6 }), by);
    const plates = try m.cells(.{ .size = b.plate, .seed = 5, .bend = by });
    const flakes = try m.cells(.{ .size = .{ 0.33 * b.plate[0], 0.29 * b.plate[1] }, .seed = 6, .bend = by });
    const breaks = try m.bend(try m.noise(.{ .size = .{ 1.5 * wide, 0.15 * tall }, .seed = 11, .octaves = 2 }), by);
    const fibres = try m.bend(try m.noise(.{ .size = .{ 0.11 * wide, 0.11 * tall }, .seed = 7, .octaves = 5, .gain = 0.8 }), by);
    const grain = try m.noise(.{ .size = .{ 0.009, 0.012 }, .seed = 8, .octaves = 6, .gain = 0.82 });

    // Smooth bark and green stems have no old plates to have weathered.
    const worn = @min((b.deep + b.lift) / 0.006, 1);

    const out = try m.surface();
    const crest = try m.field();
    for (out.height, crest, furrows, breaks, plates.inside, plates.id, plates.tilt, flakes.inside, flakes.id, flakes.tilt, fibres, grain, jitter) |*h, *c, f, k, pe, pi, pt, fe, fi, ft, fib, g, j| {
        c.* = smooth(-1.0, 0.1, f + 0.15 * j + 0.1 * g);
        const crack = 1 - smooth(0.0, 0.2, pe + 0.03 * j + 0.03 * g);
        // Cracks straight across a ridge, where the trunk grew longer than its bark.
        const split = 1 - smooth(0.0, 0.16, @abs(k) + 0.03 * g);
        const chip = 1 - smooth(0.0, 0.25, fe + 0.05 * g);
        const plate = 0.75 * pi + 0.55 * pt - crack - 0.75 * split * smooth(0.3, 0.8, pi);
        const flake = 0.38 * fi + 0.3 * ft - 0.15 * chip;
        h.* = b.deep * c.* + (0.45 + 0.55 * c.*) * b.lift * (plate + flake) + @max(worn, 0.15) * (0.00024 * fib + 0.0003 * g);
    }

    const near = try m.blur(out.height, 0.0025);
    const far = try m.blur(out.height, 0.015);
    const patches = try m.noise(.{ .size = .{ 0.25, 0.4 }, .seed = 9, .octaves = 4 });
    const weather = try m.noise(.{ .size = .{ 0.3 * b.size[0], 0.25 * b.size[1] }, .seed = 13, .octaves = 3 });
    const spots = try m.noise(.{ .size = .{ 0.03, 0.045 }, .seed = 10, .octaves = 5, .gain = 0.6 });
    const rise = 0.55 * (b.deep + b.lift);
    for (out.color, out.roughness, out.height, near, far, crest, plates.id, flakes.id, fibres, grain, patches, spots, weather) |*c, *r, h, n, w, top, pi, fi, fib, g, p, s, age| {
        const lie = smooth(-1.05 * rise, 0.95 * rise, h - w); // 0 deep in a furrow, 1 on a crest
        var bark = mix(b.furrow, b.side, smooth(0, 0.55, lie));
        bark = mix(bark, b.crest, smooth(0.5, 1, lie));
        // Each plate has weathered in its own way: some red where the outer layer fell, some grey. A little: twice as much is a mosaic.
        bark = mix(bark, bark * Color{ 1.35, 0.95, 0.7 }, smooth(0.6, 1, fi) * 0.3 * worn);
        bark = mix(bark, mix(b.crest, .{ 0.10, 0.12, 0.12 }, 0.5), smooth(0.6, 1, pi) * 0.3 * top * worn);
        bark = shade(bark, 1 + @max(worn, 0.4) * (0.09 * fib + 0.17 * g) + 0.3 * worn * (fi - 0.5) + 110 * @max(@min(h - n, 0.0012), -0.003));
        const green = smooth(1.1 - 2 * b.algae, 2.6 - 2 * b.algae, p + 0.5 * s) * (0.35 + 0.65 * lie);
        bark = mix(bark, bark * Color{ 0.78, 0.95, 0.35 } + Color{ 0.003, 0.008, 0 }, green * 0.85);
        const crust = smooth(3 - 3 * b.lichen, 3.2 - 3 * b.lichen, s + 0.35 * p + 0.1 * g) * smooth(0.45, 0.75, lie);
        bark = mix(bark, shade(.{ 0.25, 0.28, 0.21 }, 1 + 0.2 * g), crust * 0.8);
        c.* = shade(bark, @exp2(b.weather * age));
        r.* = 0.95 - 0.05 * lie + 0.02 * g;
    }
    if (b.pores > 0) {
        const pores = try m.cells(.{ .size = .{ 0.006, 0.003 }, .seed = 12, .bend = by });
        for (out.color, out.height, out.roughness, pores.id, pores.inside, grain) |*c, *h, *r, id, in, g| {
            const pore = if (id < b.pores) smooth(0.25, 0.5, in + 0.08 * g) else 0;
            c.* = mix(c.*, b.crest * Color{ 1.5, 1.3, 1.05 }, 0.7 * pore);
            h.* += 0.0003 * pore;
            // The skin between them has a dull shine.
            r.* = 0.6 + 0.3 * pore;
        }
    }
    return out;
}
