//! Six-sided tiles under a thick glaze, dull grout between. The glaze is a clear
//! coat on the tiles alone (`Finish.masked`, by `Surface.finish`).

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.6, 0.6 };

pub fn make(m: material.Maker) !material.Surface {
    const tiles = try m.tiles(.{ .size = .{ 0.06, 0.052 }, .lay = .hexagons, .seed = 1 });
    const cloud = try m.noise(.{ .size = .{ 0.02, 0.02 }, .seed = 2, .octaves = 4 });
    const grit = try m.noise(.{ .size = .{ 0.0015, 0.0015 }, .seed = 3, .octaves = 3 });
    const pool = try m.blur(tiles.edge, 0.004);
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field(), .finish = try m.field() };
    for (out.height, out.color, out.roughness, out.finish.?, tiles.edge, tiles.id, tiles.tilt, cloud, grit, pool) |*h, *c, *r, *glaze, edge, id, tilt, k, g, deep| {
        const on = smooth(0.0012, 0.0022, edge);
        h.* = on * (0.0014 + 0.0006 * smooth(0.001, 0.008, edge) + 0.0002 * tilt) + 0.00008 * g * (1 - on);
        // Glaze is thin on a tile's rim and pools towards its middle, where its colour is deepest.
        const green = material.mix(.{ 0.20, 0.36, 0.30 }, .{ 0.015, 0.11, 0.095 }, smooth(0.001, 0.02, deep) + 0.12 * k);
        const tile = material.shade(green, 0.65 + 0.7 * id);
        c.* = material.mix(material.shade(.{ 0.34, 0.31, 0.27 }, 1 + 0.12 * g), tile, on);
        r.* = material.lerp(0.92, 0.5, on);
        glaze.* = on;
    }
    return out;
}
