//! A painted steel plate left outside: paint chipped to primer and bare metal, rust eating out from the chips and
//! running down in the rain.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 1, 1 };

pub fn make(m: material.Maker) !material.Surface {
    const wear = try m.noise(.{ .size = .{ 0.22, 0.2 }, .seed = 1, .octaves = 7, .gain = 0.62 });
    const grain = try m.noise(.{ .size = .{ 0.006, 0.006 }, .seed = 2, .octaves = 4, .gain = 0.8 });
    const bumps = try m.noise(.{ .size = .{ 0.02, 0.02 }, .seed = 3, .octaves = 4, .gain = 0.6 });
    const dents = try m.noise(.{ .size = .{ 0.3, 0.3 }, .seed = 4, .octaves = 2 });
    const grime = try m.noise(.{ .size = .{ 0.03, 0.4 }, .seed = 5, .octaves = 4 });

    // Where paint is gone, and scratches through it.
    const bare = try m.field();
    for (bare, wear) |*b, w| b.* = smooth(1.42, 1.46, w);
    m.scatter(.{ .density = 28, .size = .{ 0.16, 0.0016 }, .smallest = 0.15, .turn = 0.9, .seed = 6 }, Scratch{ .bare = bare });
    const from = try m.distance(bare);
    const wet = try m.field();
    for (wet, bare, wear) |*w, b, n| w.* = b * smooth(1.45, 1.7, n);
    const run = try m.drip(wet, 0.12);

    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field(), .metal = try m.field() };
    for (out.height, out.color, out.roughness, out.metal.?, bare, from, run, wear, grain, bumps, dents, grime) |*h, *c, *r, *metal, b, d, w, n, g, l, dent, gr| {
        // Old chips have rusted through, fresh ones still shine; and rust lifts the paint around it.
        const rust = b * smooth(1.44, 1.62, n + 0.06 * l);
        const lifted = (1 - b) * smooth(0.012, 0, d) * smooth(1.2, 1.4, n);
        h.* = 0.0012 * dent + (1 - b) * 0.00045 + 0.0009 * lifted + rust * (0.0005 + 0.0004 * l + 0.0002 * g) + 0.00002 * g;
        const paint = shade(mix(.{ 0.045, 0.19, 0.21 }, .{ 0.085, 0.24, 0.24 }, 0.5 + 0.3 * dent), 1 + 0.03 * g + 0.06 * l);
        const primer = smooth(0.0035, 0.002, d) * (1 - b);
        const oxide = material.ramp(0.5 + 0.22 * l + 0.14 * g, &.{ .{ 0, .{ 0.045, 0.018, 0.012 } }, .{ 0.5, .{ 0.19, 0.065, 0.022 } }, .{ 1, .{ 0.40, 0.17, 0.05 } } });
        var skin = mix(paint, .{ 0.42, 0.40, 0.36 }, primer * 0.8);
        const stain = @max(w * smooth(-1.2, 1, gr), 0.8 * lifted);
        skin = mix(skin, .{ 0.24, 0.085, 0.026 }, 0.8 * stain);
        skin = mix(skin, shade(skin, 0.55), 0.6 * smooth(0.5, 2, gr));
        c.* = mix(skin, mix(.{ 0.50, 0.49, 0.47 }, oxide, rust), b);
        metal.* = b * (1 - rust);
        r.* = material.lerp(0.38 + 0.12 * stain + 0.05 * l + 0.1 * smooth(0, 2, gr), material.lerp(0.35 + 0.05 * g, 0.93, rust), b);
    }
    return out;
}

const Scratch = struct {
    bare: material.Field,

    pub fn draw(s: Scratch, at: material.Spot) void {
        // Thin at the ends, and not all go through.
        if (at.random[0] < 0.6 and @abs(at.y) < 1 - at.x * at.x) s.bare[at.texel] = 1;
    }
};
