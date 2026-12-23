//! Paving for a cartoon: fat rounded stones in clear flat colours, a light rim, a few bold cracks and no grain at all.

const material = @import("material");
const smooth = material.smooth;
const mix = material.mix;

pub const size = .{ 2, 2 };

pub fn make(m: material.Maker) !material.Surface {
    const wobble = try m.noise(.{ .size = .{ 0.25, 0.25 }, .seed = 1 });
    const wave = try m.noise(.{ .size = .{ 0.25, 0.25 }, .seed = 2 });
    const stones = try m.cells(.{ .size = .{ 0.4, 0.33 }, .seed = 3, .jitter = 0.75, .bend = .{ .x = try m.scale(wobble, 0.018), .y = try m.scale(wave, 0.018) } });
    const cracks = try m.noise(.{ .size = .{ 0.3, 0.3 }, .seed = 4, .octaves = 2 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (out.height, out.color, out.roughness, stones.edge, stones.id, stones.tilt, cracks) |*h, *c, *r, edge, id, tilt, k| {
        const stone = smooth(0.06, 0.24, edge);
        const crack = smooth(0.05, 0.02, @abs(k)) * smooth(0.3, 0.4, edge) * smooth(0.6, 0.62, id);
        h.* = 0.045 * stone + 0.012 * tilt * stone - 0.012 * crack;
        const body = material.ramp(id, &.{ .{ 0, .{ 0.20, 0.24, 0.42 } }, .{ 0.5, .{ 0.32, 0.36, 0.52 } }, .{ 1, .{ 0.46, 0.44, 0.56 } } });
        const rim = smooth(0.12, 0.16, edge) * smooth(0.27, 0.23, edge);
        c.* = mix(mix(.{ 0.10, 0.20, 0.09 }, body, smooth(0.09, 0.12, edge)), .{ 0.66, 0.68, 0.76 }, 0.55 * rim);
        c.* = mix(c.*, .{ 0.10, 0.11, 0.22 }, 0.8 * crack);
        r.* = 0.75;
    }
    return out;
}
