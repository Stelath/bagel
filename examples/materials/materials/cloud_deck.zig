const std = @import("std");
const material = @import("material");

pub const size = .{ 240_000, 240_000 };
pub const finish: material.Finish = .{ .glow = .{ 1000, 600, 230 }, .specular = 0 };

pub fn make(m: material.Maker) !material.Surface {
    return lit(m, .{ .near = 0.09, .from = 0.2, .to = 0.6, .rim = 1, .rough = 0.12, .tone = .{ 1, 1, 0.9 } });
}

/// A deck of cloud that glows more with distance: `near` of the whole up to the share `from` of the picture's radius, all of it at `to`, and `rim` where the deck meets the sky.
pub fn lit(m: material.Maker, by: struct { near: f32, from: f32, to: f32, rim: f32, rough: f32, tone: [3]f32 }) !material.Surface {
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
        const lump = 0.6 * b + 0.4 * k;
        h.* = 420 * lump;
        const far = std.math.clamp((share - by.from) / (by.to - by.from), 0, 1);
        glow.* = std.math.clamp(std.math.lerp(by.near, 1, far * far) * std.math.lerp(1, by.rim, material.smooth(by.to, 0.82, share)) * (1 - by.rough + by.rough * lump), 0, 1);
        c.* = material.shade(by.tone, 1 - by.rough + by.rough * lump);
        r.* = 0.9;
    }
    return out;
}
