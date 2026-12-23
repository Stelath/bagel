//! Metallic car paint: fine flakes at every tilt in a deep red base. The gloss over it is its clear coat (`Finish`).

const material = @import("material");

pub const size = .{ 0.5, 0.5 };

pub fn make(m: material.Maker) !material.Surface {
    const flakes = try m.cells(.{ .size = .{ 0.0014, 0.0014 }, .seed = 1 });
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field(), .metal = try m.field() };
    for (out.height, out.color, out.roughness, out.metal.?, flakes.tilt, flakes.id) |*h, *c, *r, *metal, tilt, id| {
        h.* = 0.00005 * tilt;
        c.* = material.mix(.{ 0.20, 0.006, 0.010 }, .{ 0.62, 0.05, 0.04 }, id * id);
        metal.* = 0.75;
        r.* = 0.42;
    }
    return out;
}
