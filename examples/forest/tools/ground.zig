//! The stand-in ground sets, generated on the build machine: for each layer of the game's ground, four tiling
//! 512x512 PNGs (base colour, normal, roughness, height) that bagel's ground bake reads as it reads scanned
//! surfaces. Each layer's mean colour is the flat colour the ground had before it had textures, so the hills
//! look as they did from afar. Usage: ground <output folder>; writes `<layer>_<map>.png`.

const std = @import("std");

const side = 512;

/// One layer: its look in linear colour, the metres a tile covers, how deep its relief is.
pub const Layer = struct {
    name: []const u8,
    metres: f32,
    /// The mean linear base colour, and the colours its noise runs between around it.
    mean: [3]f32,
    dark: [3]f32,
    light: [3]f32,
    roughness: f32,
    /// Metres from the lowest to the highest point of the relief, for the normal map.
    relief: f32,
    pattern: Pattern,
};

const Pattern = enum { leaves, blades, moss, slabs, pebbles };

pub const layers = [_]Layer{
    .{ .name = "litter", .metres = 2.5, .mean = .{ 0.070, 0.055, 0.032 }, .dark = .{ 0.035, 0.028, 0.018 }, .light = .{ 0.13, 0.08, 0.04 }, .roughness = 0.9, .relief = 0.03, .pattern = .leaves },
    .{ .name = "meadow", .metres = 2, .mean = .{ 0.105, 0.130, 0.042 }, .dark = .{ 0.05, 0.08, 0.02 }, .light = .{ 0.18, 0.18, 0.07 }, .roughness = 0.85, .relief = 0.02, .pattern = .blades },
    .{ .name = "moss", .metres = 1, .mean = .{ 0.042, 0.080, 0.020 }, .dark = .{ 0.02, 0.045, 0.012 }, .light = .{ 0.08, 0.13, 0.03 }, .roughness = 0.95, .relief = 0.015, .pattern = .moss },
    .{ .name = "rock", .metres = 2, .mean = .{ 0.200, 0.190, 0.170 }, .dark = .{ 0.11, 0.105, 0.095 }, .light = .{ 0.29, 0.28, 0.25 }, .roughness = 0.8, .relief = 0.12, .pattern = .slabs },
    .{ .name = "pebbles", .metres = 2, .mean = .{ 0.150, 0.140, 0.120 }, .dark = .{ 0.07, 0.065, 0.055 }, .light = .{ 0.26, 0.24, 0.21 }, .roughness = 0.6, .relief = 0.05, .pattern = .pebbles },
};

pub const maps = [_][]const u8{ "color", "normal", "roughness", "height" };

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var args = try init.minimal.args.iterateAllocator(gpa);
    _ = args.skip();
    const out = args.next() orelse return error.Usage;
    var dir = try std.Io.Dir.cwd().createDirPathOpen(io, out, .{});
    defer dir.close(io);
    for (layers) |l| {
        const images = try generate(gpa, l);
        defer for (images) |image| gpa.free(image);
        for (images, maps) |image, map| {
            const file = try png(gpa, image);
            defer gpa.free(file);
            var name: [64]u8 = undefined;
            try dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&name, "{s}_{s}.png", .{ l.name, map }), .data = file });
        }
    }
}

/// The layer's four images, RGBA, `side` square, in `maps` order.
pub fn generate(gpa: std.mem.Allocator, l: Layer) ![4][]u8 {
    const height = try gpa.alloc(f32, side * side);
    defer gpa.free(height);
    const tone = try gpa.alloc(f32, side * side);
    defer gpa.free(tone);
    var lo: f32 = std.math.inf(f32);
    var hi: f32 = -std.math.inf(f32);
    for (0..side) |y| for (0..side) |x| {
        const u = (@as(f32, @floatFromInt(x)) + 0.5) / side;
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / side;
        const ht = pattern(l.pattern, u, v);
        height[y * side + x] = ht[0];
        tone[y * side + x] = ht[1];
        lo = @min(lo, ht[0]);
        hi = @max(hi, ht[0]);
    };
    var images: [4][]u8 = undefined;
    for (&images) |*image| image.* = try gpa.alloc(u8, side * side * 4);
    // Colour in linear, scaled per channel to the layer's mean.
    const colour = try gpa.alloc([3]f32, side * side);
    defer gpa.free(colour);
    var sum: [3]f64 = @splat(0);
    for (colour, tone) |*c, t| for (c, l.dark, l.light, &sum) |*ch, d, li, *s| {
        ch.* = d + (li - d) * std.math.clamp(t, 0, 1);
        s.* += ch.*;
    };
    const texel = l.metres / side;
    for (0..side) |y| for (0..side) |x| {
        const i = y * side + x;
        const h = (height[i] - lo) / (hi - lo);
        for (0..3) |c| images[0][i * 4 + c] = srgb(colour[i][c] * l.mean[c] / @as(f32, @floatCast(sum[c] / (side * side))));
        images[0][i * 4 + 3] = 255;
        // Central differences in metres, wrapping; up the image is minus a row, as the glTF normal map's green.
        const right = (height[y * side + (x + 1) % side] - lo) / (hi - lo);
        const left = (height[y * side + (x + side - 1) % side] - lo) / (hi - lo);
        const down = (height[((y + 1) % side) * side + x] - lo) / (hi - lo);
        const up = (height[((y + side - 1) % side) * side + x] - lo) / (hi - lo);
        const dx = (right - left) * l.relief / (2 * texel);
        const dup = (up - down) * l.relief / (2 * texel);
        const len = @sqrt(dx * dx + dup * dup + 1);
        images[1][i * 4 ..][0..4].* = .{ unorm(-dx / len * 0.5 + 0.5), unorm(-dup / len * 0.5 + 0.5), unorm(1 / len * 0.5 + 0.5), 255 };
        const r = unorm(std.math.clamp(l.roughness + 0.08 * (0.5 - tone[i]), 0, 1));
        images[2][i * 4 ..][0..4].* = .{ r, r, r, 255 };
        const hb = unorm(h);
        images[3][i * 4 ..][0..4].* = .{ hb, hb, hb, 255 };
    };
    return images;
}

/// Height and tone (0 dark to 1 light) of `p` at (u, v) in the tile, 0 to 1, repeating.
fn pattern(p: Pattern, u: f32, v: f32) [2]f32 {
    return switch (p) {
        .leaves => leaves: {
            // Overlapping leaves: cells whose nearest feature point is a leaf, each with its own tone.
            const c = cells(u, v, 22, 1);
            const n = fbm(u, v, 8, 1, 4, 11);
            break :leaves .{ smooth(0, 0.5, c.f2 - c.f1) * 0.7 + 0.3 * n, 0.6 * c.id + 0.4 * n };
        },
        .blades => blades: {
            // Grass: fine streaks stretched along one direction, over soft clumps.
            const s = fbm(u, v, 64, 8, 3, 21);
            const n = fbm(u, v, 6, 1, 4, 22);
            break :blades .{ 0.6 * s + 0.4 * n, 0.5 * s + 0.5 * n };
        },
        .moss => moss: {
            const c = cells(u, v, 40, 31);
            const n = fbm(u, v, 8, 1, 5, 32);
            break :moss .{ 0.5 * (1 - c.f1 * 1.6) + 0.5 * n, 0.3 * c.id + 0.7 * n };
        },
        .slabs => slabs: {
            // Slabs of rock between cracks, rough on top.
            const c = cells(u, v, 6, 41);
            const n = fbm(u, v, 16, 1, 5, 42);
            const crack = smooth(0, 0.08, c.f2 - c.f1);
            break :slabs .{ crack * (0.6 + 0.2 * c.id) + 0.25 * n, 0.25 + 0.35 * crack * c.id + 0.4 * n };
        },
        .pebbles => pebbles: {
            // Rounded stones packed together, each a dome of its own tone.
            const c = cells(u, v, 14, 51);
            const n = fbm(u, v, 32, 1, 3, 52);
            const dome = @sqrt(@max(0, 1 - std.math.pow(f32, c.f1 / @max(c.f2, 1e-4) * 1.25, 2)));
            break :pebbles .{ dome + 0.05 * n, 0.15 + 0.7 * c.id * smooth(0, 0.3, dome) + 0.15 * n };
        },
    };
}

pub fn smooth(e0: f32, e1: f32, x: f32) f32 {
    const t = std.math.clamp((x - e0) / (e1 - e0), 0, 1);
    return t * t * (3 - 2 * t);
}

fn hash(x: u32, y: u32, seed: u32) u32 {
    var h = x *% 0x8da6b343 ^ y *% 0xd8163841 ^ seed *% 0xcb1ab31f;
    h ^= h >> 15;
    h *%= 0x2c1b3c6d;
    h ^= h >> 12;
    h *%= 0x297a2d39;
    return h ^ (h >> 15);
}

fn unit(h: u32) f32 {
    return @as(f32, @floatFromInt(h >> 8)) / (1 << 24);
}

/// Value noise of `period` cells across the tile and `period / stretch` down it, 0 to 1.
fn value(u: f32, v: f32, period: u32, stretch: u32, seed: u32) f32 {
    const x = u * @as(f32, @floatFromInt(period));
    const y = v * @as(f32, @floatFromInt(period / stretch));
    const fx = @floor(x);
    const fy = @floor(y);
    const tx = x - fx;
    const ty = y - fy;
    const sx = tx * tx * (3 - 2 * tx);
    const sy = ty * ty * (3 - 2 * ty);
    const ix: u32 = @intCast(@mod(@as(i64, @intFromFloat(fx)), period));
    const iy: u32 = @intCast(@mod(@as(i64, @intFromFloat(fy)), period / stretch));
    const jx = (ix + 1) % period;
    const jy = (iy + 1) % (period / stretch);
    const a = unit(hash(ix, iy, seed));
    const b = unit(hash(jx, iy, seed));
    const c = unit(hash(ix, jy, seed));
    const d = unit(hash(jx, jy, seed));
    return (a + (b - a) * sx) * (1 - sy) + (c + (d - c) * sx) * sy;
}

pub fn fbm(u: f32, v: f32, period: u32, stretch: u32, octaves: u32, seed: u32) f32 {
    var sum: f32 = 0;
    var amp: f32 = 1;
    var norm: f32 = 0;
    var p = period;
    for (0..octaves) |o| {
        sum += amp * value(u, v, p, stretch, seed +% @as(u32, @intCast(o)));
        norm += amp;
        amp *= 0.5;
        p *= 2;
    }
    return sum / norm;
}

/// Worley noise of `period` cells across the tile: the nearest and second nearest feature points, in cells, and
/// the nearest's own value, 0 to 1.
fn cells(u: f32, v: f32, period: u32, seed: u32) struct { f1: f32, f2: f32, id: f32 } {
    const fp: f32 = @floatFromInt(period);
    const x = u * fp;
    const y = v * fp;
    const cx: i64 = @intFromFloat(@floor(x));
    const cy: i64 = @intFromFloat(@floor(y));
    var f1: f32 = 9;
    var f2: f32 = 9;
    var id: f32 = 0;
    var dy: i64 = -1;
    while (dy <= 1) : (dy += 1) {
        var dx: i64 = -1;
        while (dx <= 1) : (dx += 1) {
            const gx: u32 = @intCast(@mod(cx + dx, period));
            const gy: u32 = @intCast(@mod(cy + dy, period));
            const h = hash(gx, gy, seed);
            const px = @as(f32, @floatFromInt(cx + dx)) + unit(h);
            const py = @as(f32, @floatFromInt(cy + dy)) + unit(hash(gx, gy, seed +% 1));
            const d = @sqrt((px - x) * (px - x) + (py - y) * (py - y));
            if (d < f1) {
                f2 = f1;
                f1 = d;
                id = unit(hash(gx, gy, seed +% 2));
            } else if (d < f2) f2 = d;
        }
    }
    return .{ .f1 = f1, .f2 = f2, .id = id };
}

pub fn unorm(x: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
}

pub fn srgb(l0: f32) u8 {
    const l = std.math.clamp(l0, 0, 1);
    return unorm(if (l <= 0.0031308) l * 12.92 else 1.055 * std.math.pow(f32, l, 1.0 / 2.4) - 0.055);
}

/// An RGBA PNG of a square `rgba`, its image data in stored (uncompressed) deflate blocks.
pub fn png(gpa: std.mem.Allocator, rgba: []const u8) ![]u8 {
    const width: u32 = @intCast(std.math.sqrt(rgba.len / 4));
    var raw: std.ArrayList(u8) = .empty;
    defer raw.deinit(gpa);
    for (0..width) |y| {
        try raw.append(gpa, 0);
        try raw.appendSlice(gpa, rgba[y * width * 4 ..][0 .. width * 4]);
    }
    var z: std.ArrayList(u8) = .empty;
    defer z.deinit(gpa);
    try z.appendSlice(gpa, &.{ 0x78, 0x01 });
    var rest = raw.items;
    while (true) {
        const n: u16 = @intCast(@min(rest.len, 65535));
        try z.append(gpa, @intFromBool(n == rest.len));
        try z.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(u16, n)));
        try z.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(u16, ~n)));
        try z.appendSlice(gpa, rest[0..n]);
        rest = rest[n..];
        if (rest.len == 0) break;
    }
    try z.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Adler32.hash(raw.items))));
    var file: std.ArrayList(u8) = .empty;
    errdefer file.deinit(gpa);
    try file.appendSlice(gpa, "\x89PNG\r\n\x1a\n");
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], width, .big);
    std.mem.writeInt(u32, ihdr[4..8], width, .big);
    ihdr[8..].* = .{ 8, 6, 0, 0, 0 };
    for ([_]struct { []const u8, []const u8 }{ .{ "IHDR", &ihdr }, .{ "IDAT", z.items }, .{ "IEND", "" } }) |c| {
        try file.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, @intCast(c[1].len))));
        const start = file.items.len;
        try file.appendSlice(gpa, c[0]);
        try file.appendSlice(gpa, c[1]);
        try file.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Crc32.hash(file.items[start..]))));
    }
    return file.toOwnedSlice(gpa);
}

fn linear(c: u8) f32 {
    const v = @as(f32, @floatFromInt(c)) / 255;
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

test "each layer tiles, keeps its mean colour and spans its whole height range" {
    const gpa = std.testing.allocator;
    for (layers) |l| {
        const images = try generate(gpa, l);
        defer for (images) |image| gpa.free(image);
        var mean: [3]f64 = @splat(0);
        for (0..side * side) |i| for (&mean, 0..) |*m, c| {
            m.* += linear(images[0][i * 4 + c]);
        };
        for (mean, l.mean) |m, want| try std.testing.expectApproxEqAbs(want, @as(f32, @floatCast(m / (side * side))), 0.004);
        // Across the tile's edge the height steps no more than it does between any two neighbours inside.
        var inside: u16 = 0;
        var edge: u16 = 0;
        var lo: u8 = 255;
        var hi: u8 = 0;
        const h = images[3];
        for (0..side) |y| {
            for (0..side - 1) |x| inside = @max(inside, @abs(@as(i16, h[(y * side + x) * 4]) - h[(y * side + x + 1) * 4]));
            if (y + 1 < side) for (0..side) |x| {
                inside = @max(inside, @abs(@as(i16, h[(y * side + x) * 4]) - h[((y + 1) * side + x) * 4]));
            };
            edge = @max(edge, @abs(@as(i16, h[(y * side + side - 1) * 4]) - h[y * side * 4]));
            edge = @max(edge, @abs(@as(i16, h[((side - 1) * side + y) * 4]) - h[y * 4]));
            for (0..side) |x| {
                lo = @min(lo, h[(y * side + x) * 4]);
                hi = @max(hi, h[(y * side + x) * 4]);
            }
        }
        try std.testing.expect(edge <= inside);
        try std.testing.expectEqual(@as(u8, 0), lo);
        try std.testing.expectEqual(@as(u8, 255), hi);
    }
}
