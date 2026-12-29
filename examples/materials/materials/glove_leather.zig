//! Work-glove leather: small pebbles between fine folds, creased where a hand bends it and rubbed smooth on the crests.

const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.16, 0.16 };
/// The oil it is dressed with, thin and uneven.
pub const finish: material.Finish = .{ .coat = 0.25, .coat_roughness = 0.5, .vary = 0.3 };

pub fn make(m: material.Maker) !material.Surface {
    const pebbles = try m.cells(.{ .size = .{ 0.0011, 0.0009 }, .seed = 1 });
    const fine = try m.cells(.{ .size = .{ 0.0005, 0.0005 }, .seed = 2 });
    const folds = try m.noise(.{ .size = .{ 0.022, 0.007 }, .seed = 3, .octaves = 3 });
    const worn = try m.ranked(try m.noise(.{ .size = .{ 0.035, 0.030 }, .seed = 4, .octaves = 4 }));
    const out = try m.surface();
    for (out.height, out.color, out.roughness, pebbles.inside, pebbles.id, fine.inside, folds, worn) |*h, *c, *r, pebble, id, f, fold, w| {
        const up = smooth(0, 0.45, pebble);
        // A crease lies where the folds change side.
        const crease = 1 - smooth(0, 0.45, @abs(fold));
        const rubbed = up * smooth(0.55, 1, w) * (1 - crease);
        h.* = 0.00009 * up * (0.7 + 0.6 * id) + 0.00002 * smooth(0, 0.4, f) + 0.00030 * fold - 0.00010 * crease;
        const black = material.mix(.{ 0.012, 0.012, 0.013 }, .{ 0.040, 0.037, 0.034 }, rubbed);
        c.* = material.shade(black, (0.55 + 0.45 * up) * (1 - 0.15 * crease));
        r.* = 0.68 - 0.16 * rubbed;
    }
    return out;
}
