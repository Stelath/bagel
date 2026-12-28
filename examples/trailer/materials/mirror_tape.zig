//! Strips of aluminised tape on a large even surface: a soft mirror, blotched where the glue drew it, scratched all over.

const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 2, 2 };

pub fn make(m: material.Maker) !material.Surface {
    const out = try taped(m, .{ 0.47, 0.505, 0.56 }, 0.13, 0);
    // Glue shows through the scratches: a fifth of it is a plain grey, so that it is not black where it mirrors the dark.
    @memset(out.metal.?, 0.8);
    return out;
}

/// `dashed`: how dark the row of dashes is where two strips meet.
pub fn taped(m: material.Maker, colour: material.Color, rough: f32, dashed: f32) !material.Surface {
    const wave = try m.noise(.{ .size = .{ 0.11, 0.6 }, .seed = 1, .octaves = 2 });
    const blot = try m.noise(.{ .size = .{ 0.13, 0.16 }, .seed = 2, .octaves = 6, .gain = 0.6 });
    const pucker = try m.noise(.{ .size = .{ 0.02, 0.028 }, .seed = 3, .octaves = 3 });
    // The foil of the dish is rubbed one way: streaks that break up what it mirrors and glitter where light runs across them.
    const rubbed = try m.noise(.{ .size = .{ 0.006, 0.2 }, .seed = 5, .octaves = 3, .gain = 0.6 });
    const scratch = try m.field();
    @memset(scratch, 0);
    if (dashed == 0) m.scatter(.{ .density = 420, .size = .{ 0.07, 0.0021 }, .smallest = 0.12, .fine = 2, .seed = 4 }, Hair{ .on = scratch });
    var out = try m.surface();
    out.metal = try m.field();
    @memset(out.metal.?, 1);
    for (out.height, out.color, out.roughness, wave, blot, pucker, rubbed, scratch, 0..) |*h, *c, *r, w, b, p, g, x, i| {
        const streak: f32 = if (dashed == 0) g else 0;
        const at = m.place(i);
        const across = @mod(at[0] * size[0], 0.25) - 0.125;
        const seam = smooth(0.0016, 0.0006, @abs(across));
        const dash = dashed * smooth(0.0034, 0.0022, @abs(across - 0.004)) * smooth(0.011, 0.0095, @abs(@mod(at[1] * size[1], 0.05) - 0.025));
        h.* = @as(f32, if (dashed == 0) 0.00009 else 0.0003) * w + 0.000012 * p + 0.00002 * streak - 0.00001 * x + 0.00006 * smooth(-0.001, 0.001, across);
        c.* = material.shade(colour, 1 - 0.1 * smooth(-0.6, 2, b) - 0.06 * seam - 0.6 * dash);
        r.* = std.math.clamp(rough + (if (dashed == 0) @as(f32, 0.02) else 0.004) * b + 0.06 * streak + 0.16 * x + 0.1 * seam + 0.3 * dash, 0.08, 0.8);
    }
    return out;
}

const Hair = struct {
    on: material.Field,

    pub fn draw(s: Hair, at: material.Spot) void {
        if (@abs(at.y) < 1 - at.x * at.x) s.on[at.texel] = @max(s.on[at.texel], 0.3 + 0.7 * at.random[0]);
    }
};
