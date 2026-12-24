//! `look <file.png>`: a quick picture of the material, shaded without the engine, to judge a change by in a second or
//! two: on the left two tiles one over the other, where a repeat shows, and on the right a quarter of one from near.

const std = @import("std");
const material = @import("material");
const recipe = @import("recipe");

const side = 1024;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const m: material.Maker = .{ .gpa = arena, .side = side, .size = recipe.size };
    const s = try recipe.make(m);
    const made = try material.images(m, s);
    const open = try m.openness(s.height, 0.03);
    const lit = try arena.alloc(material.Color, side * side);
    const sun: material.Color = .{ -0.55, 0.45, 0.7 };
    for (lit, s.color, open, 0..) |*l, color, o, i| {
        const n = @as(material.Color, .{ @floatFromInt(made.normal[i * 4]), @floatFromInt(made.normal[i * 4 + 1]), @floatFromInt(made.normal[i * 4 + 2]) }) / @as(material.Color, @splat(127.5)) - @as(material.Color, @splat(1));
        const dot = @max(0, @reduce(.Add, n * sun));
        const gloss = std.math.pow(f32, @max(0, @reduce(.Add, n * material.Color{ -0.3, 0.24, 0.92 })), 2 / @max(0.002, std.math.pow(f32, s.roughness[i], 4))) * (1 - s.roughness[i]);
        const metal = if (s.metal) |f| f[i] else 0;
        l.* = material.shade(color, (1.5 * dot + 0.35 * o) * (1 - 0.6 * metal)) + material.shade(material.mix(@splat(0.04), color, metal), 4 * gloss);
        if (s.opacity) |f| if (f[i] < 0.5) {
            l.* = .{ 0.3, 0.45, 0.7 };
        };
    }
    const out = try arena.alloc(u8, side * side * 4);
    for (0..side) |y| for (0..side) |x| {
        const half = side / 2;
        var sum: material.Color = @splat(0);
        // Two texels to a pixel each way on the left, and two pixels to a texel on the right.
        if (x < half) {
            for (0..4) |k| sum += lit[(y * 2 + k / 2) % side * side + x * 2 + k % 2] / @as(material.Color, @splat(4));
        } else sum = lit[y / 2 * side + (x - half) / 2 + side / 4];
        inline for (0..3) |c| out[(y * side + x) * 4 + c] = @intFromFloat(255 * std.math.pow(f32, std.math.clamp(sum[c], 0, 1), 1.0 / 2.2));
        out[(y * side + x) * 4 + 3] = 255;
    };
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = try material.png(arena, out) });
}
