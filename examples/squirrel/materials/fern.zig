//! One leaflet of a fern, and its outline: a row of small round lobes down either side of its rib.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 0.02, 0.06 };
pub const finish: material.Finish = .{ .through = .{ 1.4, 1.1, 0.4 } };

/// How much of its half width it has at `along` 0 to 1 from its stalk, on its side -1 or 1.
pub fn edge(along: f32, side: f32) f32 {
    const lobe = @sqrt(@abs(@sin(std.math.pi * (11 * along + 0.25 * side))));
    return 0.95 * std.math.pow(f32, @max(1 - along, 0), 0.6) * (0.35 + 0.65 * lobe);
}

pub fn make(m: material.Maker) !material.Surface {
    const mottle = try m.noise(.{ .size = .{ 0.006, 0.01 }, .seed = 1, .octaves = 4 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, mottle, 0..) |*h, *c, *r, k, i| {
        const right, const up = m.place(i);
        const x = 2 * right - 1;
        const rib = smooth(0.08, 0.02, @abs(x));
        // A vein to the tip of each lobe.
        const vein = smooth(0.3, 0.05, @abs(@sin(std.math.pi * (11 * up - 0.7 * @abs(x)))) - 0.7) * (1 - @abs(x));
        h.* = 0.0002 * vein - 0.0002 * rib;
        c.* = material.shade(material.mix(.{ 0.038, 0.086, 0.012 }, .{ 0.068, 0.118, 0.018 }, rib + 0.2 * k), 1 + 0.08 * k);
        r.* = 0.6;
    }
    return out;
}
