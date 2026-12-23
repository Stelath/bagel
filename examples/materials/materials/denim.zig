//! Denim: blue threads down over three white ones across, faded where it has rubbed.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.16, 0.16 };

pub fn make(m: material.Maker) !material.Surface {
    const cloth = try m.weave(.{ .size = .{ 0.0008, 0.001 }, .over = 3, .under = 1, .seed = 1 });
    const slub = try m.noise(.{ .size = .{ 0.0008, 0.03 }, .seed = 2, .octaves = 3 });
    const worn = try m.ranked(try m.noise(.{ .size = .{ 0.05, 0.08 }, .seed = 3, .octaves = 4 }));
    const out: material.Surface = .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    for (out.height, out.color, out.roughness, cloth.height, cloth.id, cloth.down, slub, worn) |*h, *c, *r, up, id, down, s, w| {
        h.* = 0.0003 * up + 0.00003 * s;
        // The dye never reached the thread's heart, which rubbing brings out on its crest.
        const fade = 0.3 * smooth(0.6, 1, up) * smooth(0.3, 1, w) + 0.12 * id;
        const blue = material.mix(.{ 0.030, 0.055, 0.135 }, .{ 0.35, 0.42, 0.52 }, fade);
        const thread = material.mix(.{ 0.42, 0.42, 0.40 }, blue, down);
        c.* = material.shade(thread, (0.35 + 0.65 * up) * (1 + 0.12 * s));
        r.* = 0.9;
    }
    return out;
}
