const std = @import("std");
const format = @import("world_format");
const noise = @import("noise");

const size = 256;
const samples = 512;
const texels = 1024;
const low = -4;
const high = 16;
const stand = 100;

const V = [2]f32;

const rise = [_]V{ .{ -60, 0 }, .{ 0, 0 }, .{ 19, 0 }, .{ 28, -0.42 }, .{ 34, -0.25 }, .{ 42, 0.45 }, .{ 58, 1.4 }, .{ 80, 3.0 }, .{ 110, 6.2 }, .{ 140, 9.0 }, .{ 165, 10.2 }, .{ 200, 9.8 }, .{ 260, 7 }, .{ 400, 0 } };

const Way = struct { half: f32, share: f32, points: []const V };
const gauge = 0.95;
const ways = [_]Way{
    .{ .half = gauge, .share = 1, .points = &.{ .{ 0.6, 28.5 }, .{ -0.42, 33.6 }, .{ -1.23, 38.6 }, .{ -1.58, 43.7 }, .{ -0.95, 50.7 }, .{ 1.43, 57.3 }, .{ 5.61, 61.9 }, .{ 19.4, 71.3 }, .{ 44, 84 }, .{ 100, 108 } } },
    .{ .half = gauge, .share = 0.9, .points = &.{ .{ -70, 62 }, .{ -40, 66 }, .{ -23.8, 70.4 }, .{ -11, 80 }, .{ 2.3, 91 }, .{ 14.6, 101.7 }, .{ 30.4, 118.8 }, .{ 50, 150 } } },
    .{ .half = gauge, .share = 0.65, .points = &.{ .{ 0.6, 28.5 }, .{ -1.5, 22 }, .{ -3.8, 16.8 }, .{ -5.9, 14.4 }, .{ -7.4, 12.3 }, .{ -16, 7 } } },
    .{ .half = 0, .share = 1, .points = &.{ .{ -0.6, 0.6 }, .{ 0.5, 2.2 }, .{ 1.38, 3.2 }, .{ 2.02, 3.9 }, .{ 3.06, 5.1 }, .{ 6, 8.4 }, .{ 12, 15 } } },
};

fn heightAt(right: f32, ahead: f32) f32 {
    const last = rise.len - 1;
    const i = for (rise[1..], 0..) |p, k| {
        if (ahead <= p[0]) break k;
    } else last - 1;
    const a = rise[i];
    const b = rise[i + 1];
    const wide = b[0] - a[0];
    const t = std.math.clamp((ahead - a[0]) / wide, 0, 1);
    const h = (1 + 2 * t) * (1 - t) * (1 - t) * a[1] + t * (1 - t) * (1 - t) * wide * steep(i) + t * t * (3 - 2 * t) * b[1] - t * t * (1 - t) * wide * steep(i + 1);
    const far = noise.smoothstep(20, 70, ahead);
    return h + far * (0.35 + 0.4 * noise.fbm(right / 45, ahead / 45, 3, 3, 0.5) - 0.00008 * (right + 20) * (right + 20)) + 0.05 * noise.fbm(right / 6, ahead / 6, 4, 2, 0.5) * noise.smoothstep(2, 6, ahead);
}

fn steep(i: usize) f32 {
    const a = rise[if (i == 0) 0 else i - 1];
    const b = rise[@min(i + 1, rise.len - 1)];
    return (b[1] - a[1]) / (b[0] - a[0]);
}

fn cropAt(right: f32, ahead: f32) f32 {
    var bare: f32 = 0;
    const p: V = .{ right + 0.10 * noise.gradient(right / 1.3, ahead / 1.3, 5), ahead + 0.10 * noise.gradient(right / 1.3, ahead / 1.3, 6) };
    for (ways) |w| {
        var away = std.math.inf(f32);
        for (1..w.points.len) |i| {
            const before = w.points[i - 1];
            const after = w.points[i];
            const first = if (i > 1) w.points[i - 2] else before;
            const last = if (i + 1 < w.points.len) w.points[i + 1] else after;
            var from = before;
            for (1..9) |k| {
                const to = between(first, before, after, last, @as(f32, @floatFromInt(k)) / 8);
                away = @min(away, distance(p, from, to));
                from = to;
            }
        }
        bare = @max(bare, w.share * (1 - noise.smoothstep(0.22, 0.75, @abs(away - w.half))));
    }
    const hollow = std.math.hypot((right + 2.3) / 1.2, (ahead - 6.3) / 0.65) + 0.35 * noise.fbm(right / 0.7, ahead / 0.7, 7, 3, 0.5);
    bare = @max(bare, 0.95 * (1 - noise.smoothstep(0.55, 1.15, hollow)));
    const shade = std.math.hypot((right - 9) / 5.5, (ahead - 37) / 3.2);
    bare = @max(bare, 0.5 * (1 - noise.smoothstep(0.5, 1.1, shade)));
    bare = @max(bare, noise.smoothstep(0.9, 0.5, std.math.hypot(@max(@abs(right - 24) - 12, 0) / 2.5, (ahead - 39.5) / 3.5)));
    return 1 - bare;
}

fn between(a: V, b: V, c: V, d: V, t: f32) V {
    var out: V = undefined;
    for (&out, a, b, c, d) |*o, p, q, r, s| o.* = 0.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t + (3 * q - p - 3 * r + s) * t * t * t);
    return out;
}

fn distance(p: V, a: V, b: V) f32 {
    const ab: V = .{ b[0] - a[0], b[1] - a[1] };
    const t = std.math.clamp(((p[0] - a[0]) * ab[0] + (p[1] - a[1]) * ab[1]) / @max(ab[0] * ab[0] + ab[1] * ab[1], 1e-9), 0, 1);
    return std.math.hypot(p[0] - a[0] - t * ab[0], p[1] - a[1] - t * ab[1]);
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) {
        std.debug.print("usage: world <output folder>\n", .{});
        return 2;
    }
    const gpa = init.arena.allocator();
    const io = init.io;
    try std.Io.Dir.cwd().createDirPath(io, args[1]);
    const dir = try std.Io.Dir.cwd().openDir(io, args[1], .{});
    defer dir.close(io);

    const spacing = @as(f32, size) / samples;
    const scale = @as(f32, high - low) / 65535;
    const heights = try gpa.alloc(u16, samples * samples);
    for (heights, 0..) |*h, i| {
        const x = -size / 2 + spacing * @as(f32, @floatFromInt(i % samples));
        const z = -size / 2 + spacing * @as(f32, @floatFromInt(i / samples));
        h.* = @intFromFloat(@round((std.math.clamp(heightAt(x, stand - z), low, high) - low) / scale));
    }
    try dir.writeFile(io, .{ .sub_path = "height.r16", .data = std.mem.sliceAsBytes(heights) });

    const maps = try gpa.alloc([texels * texels]u8, 2);
    const step = @as(f32, size) / texels;
    for (&maps[0], &maps[1], 0..) |*crop, *soil, i| {
        const x = -size / 2 + step * @as(f32, @floatFromInt(i % texels));
        const z = -size / 2 + step * @as(f32, @floatFromInt(i / texels));
        crop.* = @intFromFloat(@round(255 * std.math.clamp(cropAt(x, stand - z), 0, 1)));
        soil.* = 255 - crop.*;
    }
    try dir.writeFile(io, .{ .sub_path = "crop.r8", .data = &maps[0] });
    try dir.writeFile(io, .{ .sub_path = "soil.r8", .data = &maps[1] });
    try dir.writeFile(io, .{ .sub_path = "stream.bin", .data = try format.writeStream(gpa, &.{}, &.{}) });
    try dir.createDirPath(io, "regions");
    var name: [64]u8 = undefined;
    try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "regions/{s}", .{try format.regionFileName(&name, 0, 0)}), .data = try format.writeRegion(gpa, .{
        .x = 0,
        .z = 0,
        .min = .{ -size / 2, low, -size / 2 },
        .max = .{ size / 2, high, size / 2 },
        .counts = &.{},
        .instances = &.{},
    }) });
    try dir.writeFile(io, .{ .sub_path = "index.bin", .data = try format.writeIndex(gpa, .{
        .seed = 1,
        .size = size,
        .samples = samples,
        .spacing = spacing,
        .scale = scale,
        .offset = low,
        .low = low,
        .high = high,
        .texels = texels,
        .map_spacing = step,
        .maps = .of(&.{ "crop", "soil" }),
        .region_side = 1,
        .region_size = size,
        .densest = 0,
        .kinds = .{ .count = 0, .bytes = &.{} },
        .kind_totals = &.{},
        .region_counts = &.{0},
    }) });
    return 0;
}

test "the crop stands beside the wheel tracks and not in them" {
    try std.testing.expect(cropAt(-1.58 - gauge, 43.7) < 0.3);
    try std.testing.expect(cropAt(-1.58, 43.7) > 0.9);
    try std.testing.expect(cropAt(-1.58 - 2, 43.7) > 0.9);
}
