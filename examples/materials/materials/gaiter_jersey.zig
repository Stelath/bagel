//! Thin dark jersey for a tube round the neck: columns of loops, each a V whose legs run up into the one above.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;
const shade = material.shade;

const columns = 144;
const rows = 184;
pub const size = .{ 0.1008, 0.1008 };
pub const finish: material.Finish = .{ .specular = 0.25, .cloth = .{ 0.05, 0.05, 0.055 }, .cloth_roughness = 0.8 };

pub fn make(m: material.Maker) !material.Surface {
    const pull = try m.noise(.{ .size = .{ 0.012, 0.02 }, .seed = 1, .octaves = 3 });
    const yarn = try m.noise(.{ .size = .{ 0.0003, 0.0003 }, .seed = 2, .octaves = 3, .gain = 0.8 });
    const lint = try m.noise(.{ .size = .{ 0.0010, 0.0010 }, .seed = 3, .octaves = 2 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, pull, yarn, lint, 0..) |*h, *c, *r, p, y, l, i| {
        const at = m.place(i);
        const across = at[0] * columns + 0.10 * p;
        const up = at[1] * rows + 0.16 * p + 0.05 * y;
        // Metres from the middle of its column, as a share of half of it: both legs mirror each other.
        const u = @abs(2 * (across - @floor(across)) - 1);
        var top: f32 = 0;
        for ([_]f32{ -1, 0, 1 }) |k| {
            // A leg stands over one row and a half, from the column's middle at its foot out to the side.
            const t = up - @floor(up) - k;
            if (t < -0.35 or t > 1.35) continue;
            const off = (u - (0.24 + 0.44 * smooth(-0.3, 1.2, 1 - t))) / 0.34;
            if (@abs(off) < 1) top = @max(top, @sqrt(1 - off * off) * (0.75 + 0.25 * @sin(std.math.pi * std.math.clamp((t + 0.35) / 1.7, 0, 1))) - 0.12 * k * (t - 0.5));
        }
        h.* = 0.00016 * top + 0.000012 * y;
        // The dye bleaches where it stands up. No patches: on so small a tile they would show its repeat.
        c.* = shade(material.mix(.{ 0.008, 0.009, 0.011 }, .{ 0.034, 0.035, 0.040 }, 0.9 * smooth(0.2, 1, top)), 1 + 0.10 * y + 0.25 * smooth(1.7, 2.6, l));
        r.* = 0.92;
    }
    return out;
}
