//! Lava crusting over: black plates of rock, the melt still glowing in the cracks (`Finish.glow`, by `Surface.finish`).

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 2, 2 };

pub fn make(m: material.Maker) !material.Surface {
    const wander = try m.noise(.{ .size = .{ 0.3, 0.3 }, .seed = 1, .octaves = 5 });
    const drift = try m.noise(.{ .size = .{ 0.3, 0.3 }, .seed = 2, .octaves = 5 });
    const plates = try m.cells(.{ .size = .{ 0.42, 0.42 }, .seed = 3, .bend = .{ .x = try m.scale(wander, 0.045), .y = try m.scale(drift, 0.045) } });
    const heat = try m.noise(.{ .size = .{ 0.7, 0.7 }, .seed = 4, .octaves = 3 });
    const rock = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = 5, .octaves = 6, .gain = 0.62 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field(), .finish = try m.field() };
    for (out.height, out.color, out.roughness, out.finish.?, plates.edge, plates.tilt, heat, rock) |*h, *c, *r, *glow, edge, tilt, t, k| {
        const wide = 0.05 + 0.045 * smooth(-1, 1.5, t);
        const crust = smooth(0.3 * wide, 1.6 * wide, edge + 0.012 * k);
        h.* = 0.045 * crust + 0.008 * tilt * crust + 0.0035 * k * crust;
        const melt = 1 - crust;
        glow.* = melt * melt * (0.35 + 0.65 * smooth(-0.8, 1.2, t));
        c.* = material.mix(.{ 0.10, 0.02, 0.008 }, material.shade(.{ 0.032, 0.029, 0.028 }, 1 + 0.25 * k), crust);
        r.* = material.lerp(0.5, 0.85, crust);
    }
    return out;
}
