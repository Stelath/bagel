//! Printed cotton of a work shirt: a plain weave of uneven thread, blots of grey and black over each other, softly creased.
//! 1024 threads a side: 4096 texels show them, fewer the print alone.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;

pub const size = .{ 0.45, 0.45 };
pub const finish: material.Finish = .{ .vary = 0.35, .specular = 0.3, .cloth = .{ 0.05, 0.05, 0.05 }, .cloth_roughness = 0.7 };

pub fn make(m: material.Maker) !material.Surface {
    const threads = try m.weave(.{ .size = .{ size[0] / 1024.0, size[1] / 1024.0 }, .seed = 1 });
    const slub = try m.noise(.{ .size = .{ 0.006, 0.0009 }, .seed = 2, .octaves = 2 });
    const crease = try m.noise(.{ .size = .{ 0.060, 0.045 }, .seed = 3, .octaves = 3 });
    const worn = try m.noise(.{ .size = .{ 0.15, 0.15 }, .seed = 4, .octaves = 4 });
    const out = try m.surface();
    for (out.color) |*c| c.* = .{ 0.155, 0.158, 0.160 };
    const x = try m.noise(.{ .size = .{ 0.035, 0.035 }, .seed = 5, .octaves = 4 });
    const y = try m.noise(.{ .size = .{ 0.035, 0.035 }, .seed = 6, .octaves = 4 });
    const by: material.Bend = .{ .x = try m.scale(x, 0.006), .y = try m.scale(y, 0.006) };
    // The print, screen after screen.
    for ([_]material.Color{ .{ 0.066, 0.068, 0.070 }, .{ 0.300, 0.300, 0.295 }, .{ 0.017, 0.017, 0.018 } }, [_]f32{ 260, 130, 210 }, 0..) |ink, density, i| {
        const blots = try m.patches(.{ .density = density, .size = .{ 0.12, 0.07 }, .smallest = 0.17, .fine = 1.5, .turn = 0.6, .bend = by, .seed = 10 + @as(u32, @intCast(i)) });
        for (out.color, blots.inside) |*c, in| c.* = mix(c.*, ink, smooth(-0.0002, 0.0004, in));
    }
    for (out.height, out.color, out.roughness, threads.crest, threads.id, slub, crease, worn) |*h, *c, *r, up, id, s, f, w| {
        h.* = 0.00008 * up + 0.00001 * s + 0.0006 * f;
        // Washing takes the ink off the crests first.
        c.* = mix(c.*, .{ 0.24, 0.24, 0.24 }, 0.10 * smooth(-0.5, 1.5, w) * up);
        c.* = shade(c.*, (0.78 + 0.22 * up) * (0.95 + 0.10 * id) * (1 + 0.04 * s));
        r.* = 0.9;
    }
    return out;
}
