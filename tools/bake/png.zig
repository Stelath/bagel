//! A PNG decoder for the bake: every colour type and bit depth, all five filters, palette and colour-key
//! transparency, every chunk's CRC checked. Output is 8-bit RGBA. Interlaced images are rejected.

const std = @import("std");

pub const Image = struct {
    width: u32,
    height: u32,
    /// 8-bit RGBA, rows top to bottom, no padding.
    pixels: []u8,
};

pub const Error = error{
    NotPng,
    /// A chunk's CRC does not match its contents.
    BadCrc,
    /// Adam7 interlacing; save the image without it.
    InterlacedPngUnsupported,
    /// A critical chunk this decoder does not know.
    UnsupportedPngChunk,
    /// Wider or taller than `max_size`.
    PngTooLarge,
    MalformedPng,
    OutOfMemory,
};

/// Largest width or height accepted, the most a GPU texture is sure to allow.
pub const max_size = 16384;

const signature = "\x89PNG\r\n\x1a\n";

/// Decodes `bytes`. The caller owns `pixels`.
pub fn decode(gpa: std.mem.Allocator, bytes: []const u8) Error!Image {
    if (!std.mem.startsWith(u8, bytes, signature)) return error.NotPng;
    var rest = bytes[signature.len..];
    var header: ?Header = null;
    var palette: [256][4]u8 = @splat(.{ 0, 0, 0, 255 });
    var palette_len: usize = 0;
    // A colour-key transparency: samples equal to it get alpha 0. In the image's bit depth.
    var key: ?[3]u16 = null;
    var compressed: std.ArrayList(u8) = .empty;
    defer compressed.deinit(gpa);

    while (true) {
        if (rest.len < 12) return error.MalformedPng;
        const len = std.mem.readInt(u32, rest[0..4], .big);
        if (len > rest.len - 12) return error.MalformedPng;
        const kind = rest[4..8];
        const data = rest[8..][0..len];
        if (std.hash.Crc32.hash(rest[4 .. 8 + len]) != std.mem.readInt(u32, rest[8 + len ..][0..4], .big)) return error.BadCrc;
        rest = rest[12 + len ..];

        if (header == null and !std.mem.eql(u8, kind, "IHDR")) return error.MalformedPng;
        if (std.mem.eql(u8, kind, "IHDR")) {
            if (header != null) return error.MalformedPng;
            header = try Header.parse(data);
        } else if (std.mem.eql(u8, kind, "PLTE")) {
            if (data.len % 3 != 0 or data.len == 0 or data.len / 3 > 256) return error.MalformedPng;
            palette_len = data.len / 3;
            for (0..palette_len) |i| palette[i] = .{ data[i * 3], data[i * 3 + 1], data[i * 3 + 2], 255 };
        } else if (std.mem.eql(u8, kind, "tRNS")) {
            switch (header.?.color) {
                .palette => {
                    if (data.len > palette_len) return error.MalformedPng;
                    for (data, 0..) |a, i| palette[i][3] = a;
                },
                .grey => {
                    if (data.len != 2) return error.MalformedPng;
                    key = @splat(std.mem.readInt(u16, data[0..2], .big));
                },
                .rgb => {
                    if (data.len != 6) return error.MalformedPng;
                    key = .{ std.mem.readInt(u16, data[0..2], .big), std.mem.readInt(u16, data[2..4], .big), std.mem.readInt(u16, data[4..6], .big) };
                },
                .grey_alpha, .rgba => return error.MalformedPng,
            }
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            try compressed.appendSlice(gpa, data);
        } else if (std.mem.eql(u8, kind, "IEND")) {
            break;
        } else if (kind[0] & 0x20 == 0) {
            return error.UnsupportedPngChunk; // a lower-case first letter marks a chunk safe to ignore
        }
    }
    const h = header.?;
    if (h.color == .palette and palette_len == 0) return error.MalformedPng;

    const stride = h.rowBytes();
    const raw = try gpa.alloc(u8, (stride + 1) * h.height);
    defer gpa.free(raw);
    try inflate(compressed.items, raw);

    const pixels = try gpa.alloc(u8, @as(usize, h.width) * h.height * 4);
    errdefer gpa.free(pixels);
    const bpp = @max(1, h.color.channels() * h.depth / 8);
    var prior: []const u8 = &.{};
    for (0..h.height) |y| {
        const row = raw[y * (stride + 1) ..][0 .. stride + 1];
        try unfilter(row[0], row[1..], prior, bpp);
        prior = row[1..];
        for (0..h.width) |x| pixels[(y * h.width + x) * 4 ..][0..4].* = try h.pixel(row[1..], x, palette[0..palette_len], key);
    }
    return .{ .width = h.width, .height = h.height, .pixels = pixels };
}

const Color = enum(u8) {
    grey = 0,
    rgb = 2,
    palette = 3,
    grey_alpha = 4,
    rgba = 6,

    fn channels(c: Color) usize {
        return switch (c) {
            .grey, .palette => 1,
            .grey_alpha => 2,
            .rgb => 3,
            .rgba => 4,
        };
    }
};

const Header = struct {
    width: u32,
    height: u32,
    depth: u8,
    color: Color,

    fn parse(data: []const u8) Error!Header {
        if (data.len != 13) return error.MalformedPng;
        const width = std.mem.readInt(u32, data[0..4], .big);
        const height = std.mem.readInt(u32, data[4..8], .big);
        if (width == 0 or height == 0) return error.MalformedPng;
        if (width > max_size or height > max_size) return error.PngTooLarge;
        const depth = data[8];
        const color = std.enums.fromInt(Color, data[9]) orelse return error.MalformedPng;
        const allowed: []const u8 = switch (color) {
            .grey => &.{ 1, 2, 4, 8, 16 },
            .palette => &.{ 1, 2, 4, 8 },
            .rgb, .grey_alpha, .rgba => &.{ 8, 16 },
        };
        if (std.mem.findScalar(u8, allowed, depth) == null) return error.MalformedPng;
        if (data[10] != 0 or data[11] != 0) return error.MalformedPng; // compression and filter method
        if (data[12] == 1) return error.InterlacedPngUnsupported;
        if (data[12] != 0) return error.MalformedPng;
        return .{ .width = width, .height = height, .depth = depth, .color = color };
    }

    fn rowBytes(h: Header) usize {
        return (@as(usize, h.width) * h.color.channels() * h.depth + 7) / 8;
    }

    /// Sample `i` of an unfiltered row, in the image's bit depth.
    fn sample(h: Header, row: []const u8, i: usize) u16 {
        return switch (h.depth) {
            16 => std.mem.readInt(u16, row[i * 2 ..][0..2], .big),
            8 => row[i],
            else => {
                const bit = i * h.depth;
                const shift: u3 = @intCast(8 - h.depth - bit % 8);
                return (row[bit / 8] >> shift) & ((@as(u8, 1) << @intCast(h.depth)) - 1);
            },
        };
    }

    fn pixel(h: Header, row: []const u8, x: usize, palette: []const [4]u8, key: ?[3]u16) Error![4]u8 {
        const n = h.color.channels();
        var s: [4]u16 = undefined;
        for (0..n) |c| s[c] = h.sample(row, x * n + c);
        if (h.color == .palette) {
            if (s[0] >= palette.len) return error.MalformedPng;
            return palette[s[0]];
        }
        const keyed = if (key) |k| std.mem.eql(u16, s[0..n], k[0..n]) else false;
        return switch (h.color) {
            .grey => .{ h.to8(s[0]), h.to8(s[0]), h.to8(s[0]), if (keyed) 0 else 255 },
            .grey_alpha => .{ h.to8(s[0]), h.to8(s[0]), h.to8(s[0]), h.to8(s[1]) },
            .rgb => .{ h.to8(s[0]), h.to8(s[1]), h.to8(s[2]), if (keyed) 0 else 255 },
            .rgba => .{ h.to8(s[0]), h.to8(s[1]), h.to8(s[2]), h.to8(s[3]) },
            .palette => unreachable,
        };
    }

    /// A sample scaled to 8 bits, rounded to nearest.
    fn to8(h: Header, v: u16) u8 {
        const max = (@as(u32, 1) << @intCast(h.depth)) - 1;
        return @intCast((@as(u32, v) * 255 + max / 2) / max);
    }
};

/// Decompresses a zlib stream into exactly `out`, checking its Adler-32.
fn inflate(compressed: []const u8, out: []u8) Error!void {
    var in: std.Io.Reader = .fixed(compressed);
    var decompress: std.compress.flate.Decompress = .init(&in, .zlib, &.{});
    var w: std.Io.Writer = .fixed(out);
    const n = decompress.reader.streamRemaining(&w) catch return error.MalformedPng;
    if (n != out.len) return error.MalformedPng;
    // std's decompressor reads the stream's Adler-32 but leaves checking it to the caller.
    if (std.hash.Adler32.hash(out) != decompress.container_metadata.zlib.adler) return error.MalformedPng;
}

/// Reverses PNG filter `filter` on `row` in place; `prior` is the row above, unfiltered, or empty for the first.
fn unfilter(filter: u8, row: []u8, prior: []const u8, bpp: usize) Error!void {
    for (row, 0..) |*x, i| {
        const a: u8 = if (i >= bpp) row[i - bpp] else 0;
        const b: u8 = if (prior.len > 0) prior[i] else 0;
        const c: u8 = if (prior.len > 0 and i >= bpp) prior[i - bpp] else 0;
        x.* +%= switch (filter) {
            0 => 0,
            1 => a,
            2 => b,
            3 => @intCast((@as(u16, a) + b) / 2),
            4 => paeth(a, b, c),
            else => return error.MalformedPng,
        };
    }
}

fn paeth(a: u8, b: u8, c: u8) u8 {
    const p = @as(i16, a) + b - c;
    const pa = @abs(p - a);
    const pb = @abs(p - b);
    const pc = @abs(p - c);
    if (pa <= pb and pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

// The fixtures are written by testdata/make.py; these formulas mirror its own.
fn v8(x: usize, y: usize, c: usize) u8 {
    return @intCast((x * 53 + y * 31 + c * 71 + 7) % 256);
}

fn v16(x: usize, y: usize, c: usize) u8 {
    const v: u32 = @intCast((x * 13001 + y * 7919 + c * 20011 + 123) % 65536);
    return @intCast((v * 255 + 32767) / 65535);
}

fn expectDecodes(bytes: []const u8, comptime color: Color, comptime depth: u8) !void {
    const image = try decode(std.testing.allocator, bytes);
    defer std.testing.allocator.free(image.pixels);
    try std.testing.expectEqual(@as(u32, 5), image.width);
    try std.testing.expectEqual(@as(u32, 5), image.height);
    for (0..5) |y| for (0..5) |x| {
        const s = if (depth == 8) v8 else v16;
        const want: [4]u8 = switch (color) {
            .grey => .{ s(x, y, 0), s(x, y, 0), s(x, y, 0), 255 },
            .grey_alpha => .{ s(x, y, 0), s(x, y, 0), s(x, y, 0), s(x, y, 1) },
            .rgb => .{ s(x, y, 0), s(x, y, 1), s(x, y, 2), 255 },
            .rgba => .{ s(x, y, 0), s(x, y, 1), s(x, y, 2), s(x, y, 3) },
            .palette => blk: {
                const i: u8 = @intCast((x + 2 * y) % 16);
                break :blk .{ i * 16, 255 - i * 16, i * 7, if (i < 8) i * 17 else 255 };
            },
        };
        try std.testing.expectEqual(want, image.pixels[(y * 5 + x) * 4 ..][0..4].*);
    };
}

test "every colour type and bit depth, each row with its own filter" {
    try expectDecodes(@embedFile("testdata/grey8.png"), .grey, 8);
    try expectDecodes(@embedFile("testdata/grey16.png"), .grey, 16);
    try expectDecodes(@embedFile("testdata/grey_alpha8.png"), .grey_alpha, 8);
    try expectDecodes(@embedFile("testdata/grey_alpha16.png"), .grey_alpha, 16);
    try expectDecodes(@embedFile("testdata/rgb8.png"), .rgb, 8);
    try expectDecodes(@embedFile("testdata/rgb16.png"), .rgb, 16);
    try expectDecodes(@embedFile("testdata/rgba8.png"), .rgba, 8);
    try expectDecodes(@embedFile("testdata/rgba16.png"), .rgba, 16);
    // Palette with transparency for its first eight entries; the 4-bit rows end mid-byte.
    try expectDecodes(@embedFile("testdata/palette4.png"), .palette, 8);
    try expectDecodes(@embedFile("testdata/palette8.png"), .palette, 8);
    // Written by macOS, with sRGB and eXIf chunks to skip.
    try expectDecodes(@embedFile("testdata/sips_rgba8.png"), .rgba, 8);
}

test "rejects interlaced, corrupt and truncated files" {
    const gpa = std.testing.allocator;
    try std.testing.expectError(error.InterlacedPngUnsupported, decode(gpa, @embedFile("testdata/interlaced.png")));
    const good = @embedFile("testdata/rgb8.png");
    const bad = try gpa.dupe(u8, good);
    defer gpa.free(bad);
    // A pixel byte inside IDAT, then a byte of IHDR's CRC.
    for ([_]usize{ good.len - 20, 8 + 8 + 13 }) |offset| {
        @memcpy(bad, good);
        bad[offset] ^= 1;
        try std.testing.expectError(error.BadCrc, decode(gpa, bad));
    }
    for (0..good.len) |len| if (decode(gpa, good[0..len])) |image| {
        gpa.free(image.pixels);
        return error.TestUnexpectedResult;
    } else |_| {};
    @memcpy(bad, good);
    bad[0] = 0;
    try std.testing.expectError(error.NotPng, decode(gpa, bad));
}
