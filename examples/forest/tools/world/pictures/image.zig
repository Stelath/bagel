//! Trial pictures: binary PPM files, shaded relief and colour ramps.

const std = @import("std");
const pool = @import("../pool.zig");

pub const Image = struct {
    w: usize,
    h: usize,
    rgb: []u8,

    pub fn init(gpa: std.mem.Allocator, w: usize, h: usize) !Image {
        const rgb = try gpa.alloc(u8, w * h * 3);
        @memset(rgb, 0);
        return .{ .w = w, .h = h, .rgb = rgb };
    }

    pub fn deinit(img: Image, gpa: std.mem.Allocator) void {
        gpa.free(img.rgb);
    }

    pub fn set(img: Image, x: usize, y: usize, c: [3]f32) void {
        for (0..3) |k| img.rgb[(y * img.w + x) * 3 + k] = @intFromFloat(@round(std.math.clamp(c[k], 0, 1) * 255));
    }

    pub fn get(img: Image, x: usize, y: usize) [3]f32 {
        var c: [3]f32 = undefined;
        for (0..3) |k| c[k] = @as(f32, @floatFromInt(img.rgb[(y * img.w + x) * 3 + k])) / 255;
        return c;
    }

    pub fn write(img: Image, io: std.Io, dir: std.Io.Dir, name: []const u8) !void {
        var header: [64]u8 = undefined;
        const head = try std.fmt.bufPrint(&header, "P6\n{d} {d}\n255\n", .{ img.w, img.h });
        const file = try dir.createFile(io, name, .{});
        defer file.close(io);
        var buf: [1 << 16]u8 = undefined;
        var w = file.writer(io, &buf);
        try w.interface.writeAll(head);
        try w.interface.writeAll(img.rgb);
        try w.interface.flush();
    }
};

/// Lambert shading with the sun in the north-west, 45 degrees up. North is -z, the top of a picture.
pub fn shade(h: []const f32, n: usize, spacing: f32, x: usize, z: usize, exaggeration: f32) f32 {
    const l = if (x == 0) x else x - 1;
    const r = if (x == n - 1) x else x + 1;
    const u = if (z == 0) z else z - 1;
    const d = if (z == n - 1) z else z + 1;
    const gx = exaggeration * (h[z * n + r] - h[z * n + l]) / (@as(f32, @floatFromInt(r - l)) * spacing);
    const gz = exaggeration * (h[d * n + x] - h[u * n + x]) / (@as(f32, @floatFromInt(d - u)) * spacing);
    const len = @sqrt(gx * gx + gz * gz + 1);
    // Normal (-gx, 1, -gz) / len against the light direction (-0.5, 0.7071, -0.5).
    return @max(0, (0.5 * gx + 0.7071 * 1 + 0.5 * gz) / len);
}

/// Shading of an n by n grid box-filtered down to `size` by `size`.
pub fn relief(gpa: std.mem.Allocator, h: []const f32, n: usize, spacing: f32, size: usize, exaggeration: f32) ![]f32 {
    const out = try gpa.alloc(f32, size * size);
    const Ctx = struct { h: []const f32, n: usize, spacing: f32, size: usize, out: []f32, ex: f32 };
    pool.forRows(size, Ctx{ .h = h, .n = n, .spacing = spacing, .size = size, .out = out, .ex = exaggeration }, struct {
        fn row(c: Ctx, y: usize) void {
            const f = c.n / c.size;
            for (0..c.size) |x| {
                var sum: f32 = 0;
                for (0..f) |dz| for (0..f) |dx| {
                    sum += shade(c.h, c.n, c.spacing, x * f + dx, y * f + dz, c.ex);
                };
                c.out[y * c.size + x] = sum / @as(f32, @floatFromInt(f * f));
            }
        }
    }.row);
    return out;
}

pub fn ramp(t: f32, stops: []const [3]f32) [3]f32 {
    const s = std.math.clamp(t, 0, 1) * @as(f32, @floatFromInt(stops.len - 1));
    const i: usize = @min(@as(usize, @intFromFloat(s)), stops.len - 2);
    const f = s - @as(f32, @floatFromInt(i));
    var c: [3]f32 = undefined;
    for (0..3) |k| c[k] = stops[i][k] + (stops[i + 1][k] - stops[i][k]) * f;
    return c;
}

pub fn scale(c: [3]f32, s: f32) [3]f32 {
    return .{ c[0] * s, c[1] * s, c[2] * s };
}

pub fn mixColour(a: [3]f32, b: [3]f32, t: f32) [3]f32 {
    return .{ a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t };
}
