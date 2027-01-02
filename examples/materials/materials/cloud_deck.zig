const std = @import("std");
const material = @import("material");
const smooth = material.smooth;

pub const size = .{ 240_000, 240_000 };
pub const finish: material.Finish = .{ .glow = .{ 530, 480, 375 }, .specular = 0 };

const shadow = .{ .right = 31.5, .behind = 16.3, .radius = 60.0, .soft = 95.0 };

pub fn make(m: material.Maker) !material.Surface {
    const wander = try m.noise(.{ .size = .{ 30_000, 30_000 }, .seed = 1, .octaves = 4 });
    const drift = try m.noise(.{ .size = .{ 30_000, 30_000 }, .seed = 2, .octaves = 4 });
    const bend: material.Bend = .{ .x = try m.scale(wander, 2500), .y = try m.scale(drift, 2500) };
    const bands = try m.bend(try m.noise(.{ .size = .{ 26_000, 7_000 }, .seed = 3, .octaves = 5 }), bend);
    const heaps = try m.bend(try m.noise(.{ .size = .{ 3_600, 2_400 }, .seed = 4, .octaves = 6, .gain = 0.55 }), bend);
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
        const along = 1 - 0.62 * smooth(0, 0.55, x / @max(share, 1e-3));
        glow.* = std.math.clamp(day * along * (0.80 + 0.16 * lump), 0, 1);
        c.* = material.shade(.{ 0.60, 0.61, 0.63 }, 1 + 0.14 * lump);
        r.* = 0.9;
    }
    return out;
}
