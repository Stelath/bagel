const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 240_000, 240_000 };
pub const finish: material.Finish = .{ .glow = .{ 1000, 930, 770 }, .specular = 0 };

const shadow = .{ .right = 31.5, .behind = 16.3, .radius = 60.0, .soft = 95.0 };

pub fn make(m: material.Maker) !material.Surface {
    return lit(m, 0.45, 0.4, 0.8);
}

/// A deck of cloud round the moon's shadow. Its glow rises from `near` at the share `from` of the picture's radius to the whole at `to`.
pub fn lit(m: material.Maker, near: f32, from: f32, to: f32) !material.Surface {
    const wander = try m.noise(.{ .size = .{ 30_000, 30_000 }, .seed = 1, .octaves = 4 });
    const drift = try m.noise(.{ .size = .{ 30_000, 30_000 }, .seed = 2, .octaves = 4 });
    const bend: material.Bend = .{ .x = try m.scale(wander, 2500), .y = try m.scale(drift, 2500) };
    const bands = try m.bend(try m.noise(.{ .size = .{ 30_000, 7_500 }, .seed = 3, .octaves = 4 }), bend);
    const heaps = try m.bend(try m.noise(.{ .size = .{ 3_600, 2_400 }, .seed = 4, .octaves = 4, .gain = 0.45 }), bend);
    var out = try m.surface();
    out.finish = try m.field();
    const side: f32 = @floatFromInt(m.side);
    for (out.height, out.color, out.roughness, out.finish.?, bands, heaps, 0..) |*h, *c, *r, *glow, b, k, i| {
        const x = 2 * (@as(f32, @floatFromInt(i % m.side)) + 0.5) / side - 1;
        const y = 2 * (@as(f32, @floatFromInt(i / m.side)) + 0.5) / side - 1;
        const share = @min(@sqrt(x * x + y * y), 0.99);
        const km = 120 / (1 - share);
        const off = @sqrt((x * km - shadow.right) * (x * km - shadow.right) + (y * km - shadow.behind) * (y * km - shadow.behind)) - shadow.radius;
        const lump = 0.6 * b + 0.4 * k;
        h.* = 420 * lump;
        const day = smooth(-12, shadow.soft, off + 7 * lump);
        glow.* = std.math.clamp(day * std.math.lerp(near, 1, smooth(from, to, share)) * (0.90 + 0.10 * lump), 0, 1);
        c.* = material.shade(.{ 0.60, 0.61, 0.63 }, 1 + 0.10 * lump);
        r.* = 0.9;
    }
    return out;
}
