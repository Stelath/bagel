//! A JPEG decoder for the bake: 8-bit sequential Huffman-coded files (baseline and extended), grey or
//! three components (YCbCr, or RGB when the file says so), any whole-number chroma subsampling, restart
//! intervals, interleaved or one scan per component. Output is 8-bit RGBA. The inverse DCT is in floating
//! point and chroma is upsampled by replication, which is libjpeg's `-nosmooth`; see the test for how close.
//! Progressive, arithmetic-coded, lossless, hierarchical, 12-bit and four-component (CMYK) files are named
//! errors. Truncated or corrupt data is an error.

const std = @import("std");
const Image = @import("png.zig").Image;

pub const Error = error{
    NotJpeg,
    ProgressiveJpegUnsupported,
    ArithmeticJpegUnsupported,
    LosslessJpegUnsupported,
    HierarchicalJpegUnsupported,
    /// Samples of other than 8 bits, such as 12-bit JPEG.
    JpegPrecisionUnsupported,
    /// Neither one component (grey) nor three: CMYK and YCCK have four.
    JpegComponentsUnsupported,
    /// Sampling factors that do not divide the largest, such as 3x1 beside 2x1.
    JpegSamplingUnsupported,
    /// Wider or taller than `max_size`.
    JpegTooLarge,
    MalformedJpeg,
    OutOfMemory,
};

/// Largest width or height accepted, as for PNG.
pub const max_size = 16384;

/// Decodes `bytes`. The caller owns `pixels`.
pub fn decode(gpa: std.mem.Allocator, bytes: []const u8) Error!Image {
    if (!std.mem.startsWith(u8, bytes, "\xff\xd8")) return error.NotJpeg;
    var d: Decoder = .{ .bytes = bytes };
    defer if (d.frame) |f| for (f.components[0..f.count]) |c| gpa.free(c.plane);
    var pos: usize = 2;
    while (true) {
        // A marker, after any fill bytes.
        if (pos >= bytes.len or bytes[pos] != 0xff) return error.MalformedJpeg;
        while (pos < bytes.len and bytes[pos] == 0xff) pos += 1;
        if (pos >= bytes.len) return error.MalformedJpeg;
        const marker = bytes[pos];
        if (marker == 0xd9) break; // end of image
        if (pos + 3 > bytes.len) return error.MalformedJpeg;
        const len = std.mem.readInt(u16, bytes[pos + 1 ..][0..2], .big);
        if (len < 2 or pos + 1 + len > bytes.len) return error.MalformedJpeg;
        const segment = bytes[pos + 3 .. pos + 1 + len];
        pos += 1 + len;
        switch (marker) {
            0xc0, 0xc1 => try d.startFrame(gpa, segment),
            0xc2 => return error.ProgressiveJpegUnsupported,
            0xc3 => return error.LosslessJpegUnsupported,
            0xc5, 0xc6, 0xc7, 0xde => return error.HierarchicalJpegUnsupported,
            0xc9, 0xca, 0xcb, 0xcc, 0xcd, 0xce, 0xcf => return error.ArithmeticJpegUnsupported,
            0xc4 => try d.huffmanTables(segment),
            0xdb => try d.quantTables(segment),
            0xdd => {
                if (segment.len != 2) return error.MalformedJpeg;
                d.restart_interval = std.mem.readInt(u16, segment[0..2], .big);
            },
            0xda => pos = try d.scan(segment, pos),
            0xe0 => d.jfif = d.jfif or std.mem.startsWith(u8, segment, "JFIF\x00"),
            0xee => if (std.mem.startsWith(u8, segment, "Adobe") and segment.len >= 12) {
                d.adobe_transform = segment[11];
            },
            0xe1...0xed, 0xef, 0xfe => {}, // other application data and comments
            else => return error.MalformedJpeg,
        }
    }
    const f = d.frame orelse return error.MalformedJpeg;
    for (f.components[0..f.count]) |c| if (!c.decoded) return error.MalformedJpeg;
    return d.colour(gpa, f);
}

const Huffman = struct {
    /// Symbols in order of their codes.
    symbols: [256]u8 = undefined,
    /// For each code length: one past its largest code, and where its symbols start less its first code.
    end: [17]i32 = @splat(0),
    offset: [17]i32 = @splat(0),
    defined: bool = false,
};

const Component = struct {
    id: u8,
    h: u8,
    v: u8,
    quant: u8,
    /// Samples, padded to whole MCUs.
    plane: []u8 = &.{},
    stride: usize = 0,
    dc_table: u8 = 0,
    ac_table: u8 = 0,
    prediction: i32 = 0,
    decoded: bool = false,
};

const Frame = struct {
    width: u32,
    height: u32,
    components: [3]Component,
    count: u8,
    h_max: u8,
    v_max: u8,
    mcus_x: usize,
    mcus_y: usize,
};

const Decoder = struct {
    bytes: []const u8,
    frame: ?Frame = null,
    quant: [4]?[64]f32 = @splat(null),
    dc: [4]Huffman = @splat(.{}),
    ac: [4]Huffman = @splat(.{}),
    restart_interval: u16 = 0,
    jfif: bool = false,
    adobe_transform: ?u8 = null,

    fn startFrame(d: *Decoder, gpa: std.mem.Allocator, s: []const u8) Error!void {
        if (d.frame != null or s.len < 6) return error.MalformedJpeg;
        if (s[0] != 8) return error.JpegPrecisionUnsupported;
        const height = std.mem.readInt(u16, s[1..3], .big);
        const width = std.mem.readInt(u16, s[3..5], .big);
        // A height of 0 waits for a DNL marker, which nothing writes.
        if (width == 0 or height == 0) return error.MalformedJpeg;
        if (width > max_size or height > max_size) return error.JpegTooLarge;
        const n = s[5];
        if (n != 1 and n != 3) return error.JpegComponentsUnsupported;
        if (s.len != 6 + 3 * @as(usize, n)) return error.MalformedJpeg;
        var f: Frame = .{ .width = width, .height = height, .components = undefined, .count = n, .h_max = 1, .v_max = 1, .mcus_x = 0, .mcus_y = 0 };
        for (f.components[0..n], 0..) |*c, i| {
            const at = s[6 + 3 * i ..][0..3];
            // One component is always coded one block at a time, whatever factors it declares.
            c.* = .{ .id = at[0], .h = if (n == 1) 1 else at[1] >> 4, .v = if (n == 1) 1 else at[1] & 15, .quant = at[2] };
            if (c.h < 1 or c.h > 4 or c.v < 1 or c.v > 4 or c.quant > 3) return error.MalformedJpeg;
            for (f.components[0..i]) |o| if (o.id == c.id) return error.MalformedJpeg;
            f.h_max = @max(f.h_max, c.h);
            f.v_max = @max(f.v_max, c.v);
        }
        for (f.components[0..n]) |c| if (f.h_max % c.h != 0 or f.v_max % c.v != 0) return error.JpegSamplingUnsupported;
        f.mcus_x = std.math.divCeil(usize, width, 8 * @as(usize, f.h_max)) catch unreachable;
        f.mcus_y = std.math.divCeil(usize, height, 8 * @as(usize, f.v_max)) catch unreachable;
        d.frame = f;
        // Planes are allocated only once the frame is kept, so the deferred free in `decode` sees each once.
        for (d.frame.?.components[0..n]) |*c| {
            c.stride = f.mcus_x * c.h * 8;
            c.plane = try gpa.alloc(u8, c.stride * f.mcus_y * c.v * 8);
        }
    }

    fn huffmanTables(d: *Decoder, segment: []const u8) Error!void {
        var s = segment;
        while (s.len > 0) {
            if (s.len < 17) return error.MalformedJpeg;
            const class = s[0] >> 4;
            const id = s[0] & 15;
            if (class > 1 or id > 3) return error.MalformedJpeg;
            var total: usize = 0;
            for (s[1..17]) |c| total += c;
            if (total > 256 or s.len < 17 + total) return error.MalformedJpeg;
            const t = if (class == 0) &d.dc[id] else &d.ac[id];
            t.* = .{ .defined = true };
            @memcpy(t.symbols[0..total], s[17..][0..total]);
            var code: i32 = 0;
            var k: i32 = 0;
            for (1..17) |len| {
                const count: i32 = s[len];
                t.offset[len] = k - code;
                code += count;
                k += count;
                t.end[len] = code;
                if (code > @as(i32, 1) << @intCast(len)) return error.MalformedJpeg;
                code <<= 1;
            }
            s = s[17 + total ..];
        }
    }

    fn quantTables(d: *Decoder, segment: []const u8) Error!void {
        var s = segment;
        while (s.len > 0) {
            const wide = s[0] >> 4;
            const id = s[0] & 15;
            if (wide > 1 or id > 3) return error.MalformedJpeg;
            const size: usize = if (wide == 1) 2 else 1;
            if (s.len < 1 + 64 * size) return error.MalformedJpeg;
            var q: [64]f32 = undefined;
            for (0..64) |k| q[zigzag[k]] = @floatFromInt(if (wide == 1) std.mem.readInt(u16, s[1 + 2 * k ..][0..2], .big) else s[1 + k]);
            d.quant[id] = q;
            s = s[1 + 64 * size ..];
        }
    }

    /// Decodes the scan whose header is `s` and whose coded data starts at `start`; returns where it ends.
    fn scan(d: *Decoder, s: []const u8, start: usize) Error!usize {
        const f = if (d.frame) |*f| f else return error.MalformedJpeg;
        if (s.len < 1) return error.MalformedJpeg;
        const n = s[0];
        if (n < 1 or n > f.count or s.len != 4 + 2 * @as(usize, n)) return error.MalformedJpeg;
        // Spectral selection 0 to 63 and no successive approximation: sequential.
        if (s[1 + 2 * n] != 0 or s[2 + 2 * n] != 63 or s[3 + 2 * n] != 0) return error.MalformedJpeg;
        var members: [3]*Component = undefined;
        var blocks: usize = 0;
        for (members[0..n], 0..) |*m, i| {
            const id = s[1 + 2 * i];
            const tables = s[2 + 2 * i];
            m.* = for (f.components[0..f.count]) |*c| {
                if (c.id == id) break c;
            } else return error.MalformedJpeg;
            for (members[0..i]) |o| if (o == m.*) return error.MalformedJpeg;
            m.*.dc_table = tables >> 4;
            m.*.ac_table = tables & 15;
            if (m.*.dc_table > 3 or m.*.ac_table > 3 or !d.dc[m.*.dc_table].defined or !d.ac[m.*.ac_table].defined) return error.MalformedJpeg;
            if (d.quant[m.*.quant] == null) return error.MalformedJpeg;
            m.*.prediction = 0;
            m.*.decoded = true;
            blocks += @as(usize, m.*.h) * m.*.v;
        }
        if (blocks > 10) return error.MalformedJpeg;

        // One component alone is coded block by block over its own size; several, MCU by MCU.
        const single = members[0];
        const across = if (n == 1) std.math.divCeil(usize, std.math.divCeil(usize, f.width * single.h, f.h_max) catch unreachable, 8) catch unreachable else f.mcus_x;
        const down = if (n == 1) std.math.divCeil(usize, std.math.divCeil(usize, f.height * single.v, f.v_max) catch unreachable, 8) catch unreachable else f.mcus_y;
        var bits: Bits = .{ .data = d.bytes, .pos = start };
        for (0..across * down) |unit| {
            if (d.restart_interval != 0 and unit > 0 and unit % d.restart_interval == 0) {
                const expected: u8 = @intCast(0xd0 + (unit / d.restart_interval - 1) % 8);
                bits.count = 0; // the rest of the byte is padding
                if (bits.pos + 2 > d.bytes.len or d.bytes[bits.pos] != 0xff or d.bytes[bits.pos + 1] != expected) return error.MalformedJpeg;
                bits.pos += 2;
                for (members[0..n]) |m| m.prediction = 0;
            }
            const x = unit % across;
            const y = unit / across;
            if (n == 1) {
                try d.block(&bits, single, x, y);
                continue;
            }
            for (members[0..n]) |m| for (0..m.v) |by| for (0..m.h) |bx| {
                try d.block(&bits, m, x * m.h + bx, y * m.v + by);
            };
        }
        return bits.pos;
    }

    /// Decodes one block of `c` into its plane at block column `bx`, row `by`.
    fn block(d: *Decoder, bits: *Bits, c: *Component, bx: usize, by: usize) Error!void {
        const q = &d.quant[c.quant].?;
        var coefficients: [64]f32 = @splat(0);
        const dc_size = try bits.decode(&d.dc[c.dc_table]);
        if (dc_size > 11) return error.MalformedJpeg;
        c.prediction +%= try bits.extend(dc_size);
        coefficients[0] = @as(f32, @floatFromInt(c.prediction)) * q[0];
        var k: usize = 1;
        while (k < 64) {
            const rs = try bits.decode(&d.ac[c.ac_table]);
            const run = rs >> 4;
            const size = rs & 15;
            if (size == 0) {
                if (run != 15) break; // end of block
                k += 16;
                continue;
            }
            k += run;
            if (k > 63 or size > 10) return error.MalformedJpeg;
            coefficients[zigzag[k]] = @as(f32, @floatFromInt(try bits.extend(size))) * q[zigzag[k]];
            k += 1;
        }
        inverseDct(&coefficients, c.plane[by * 8 * c.stride + bx * 8 ..], c.stride);
    }

    fn colour(d: *Decoder, gpa: std.mem.Allocator, f: Frame) Error!Image {
        const pixels = try gpa.alloc(u8, @as(usize, f.width) * f.height * 4);
        const cs = f.components[0..f.count];
        // JFIF is always YCbCr; otherwise Adobe's marker says, and failing that the component ids may spell RGB.
        const rgb = f.count == 3 and !d.jfif and if (d.adobe_transform) |t| t == 0 else (cs[0].id == 'R' and cs[1].id == 'G' and cs[2].id == 'B');
        for (0..f.height) |y| for (0..f.width) |x| {
            var s: [3]f32 = undefined;
            for (cs, s[0..cs.len]) |c, *v| v.* = @floatFromInt(c.plane[y / (f.v_max / c.v) * c.stride + x / (f.h_max / c.h)]);
            const out = pixels[(y * f.width + x) * 4 ..][0..4];
            if (f.count == 1) {
                out.* = .{ @intFromFloat(s[0]), @intFromFloat(s[0]), @intFromFloat(s[0]), 255 };
            } else if (rgb) {
                out.* = .{ @intFromFloat(s[0]), @intFromFloat(s[1]), @intFromFloat(s[2]), 255 };
            } else {
                const cb = s[1] - 128;
                const cr = s[2] - 128;
                out.* = .{ clamp(s[0] + 1.402 * cr), clamp(s[0] - 0.344136 * cb - 0.714136 * cr), clamp(s[0] + 1.772 * cb), 255 };
            }
        };
        return .{ .width = f.width, .height = f.height, .pixels = pixels };
    }
};

/// The entropy-coded bits of a scan, with stuffed zero bytes removed. Running into a marker is truncation.
const Bits = struct {
    data: []const u8,
    pos: usize,
    byte: u8 = 0,
    count: u4 = 0,

    fn bit(b: *Bits) Error!u1 {
        if (b.count == 0) {
            if (b.pos >= b.data.len) return error.MalformedJpeg;
            b.byte = b.data[b.pos];
            if (b.byte == 0xff) {
                if (b.pos + 1 >= b.data.len or b.data[b.pos + 1] != 0) return error.MalformedJpeg;
                b.pos += 1;
            }
            b.pos += 1;
            b.count = 8;
        }
        b.count -= 1;
        return @intCast(b.byte >> @intCast(b.count) & 1);
    }

    fn decode(b: *Bits, t: *const Huffman) Error!u8 {
        var code: i32 = 0;
        for (1..17) |len| {
            code = code << 1 | @as(i32, try b.bit());
            if (code < t.end[len]) return t.symbols[@intCast(t.offset[len] + code)];
        }
        return error.MalformedJpeg;
    }

    /// The next `size` bits as JPEG's signed magnitude.
    fn extend(b: *Bits, size: u8) Error!i32 {
        var v: i32 = 0;
        for (0..size) |_| v = v << 1 | @as(i32, try b.bit());
        if (size > 0 and v < @as(i32, 1) << @intCast(size - 1)) v -= (@as(i32, 1) << @intCast(size)) - 1;
        return v;
    }
};

fn clamp(v: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(v, 0, 255)));
}

/// Natural (row-major) index of each zigzag position.
const zigzag = [64]u8{
    0,  1,  8,  16, 9,  2,  3,  10, 17, 24, 32, 25, 18, 11, 4,  5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6,  7,  14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
};

/// cos_table[x][u] = C(u) / 2 * cos((2x + 1) u pi / 16), C(0) = 1 / sqrt(2), else 1.
const cos_table = blk: {
    @setEvalBranchQuota(100_000);
    var t: [8][8]f32 = undefined;
    for (0..8) |x| for (0..8) |u| {
        const c: f64 = if (u == 0) 1.0 / @sqrt(2.0) else 1;
        t[x][u] = @floatCast(c / 2 * @cos(@as(f64, @floatFromInt((2 * x + 1) * u)) * std.math.pi / 16));
    };
    break :blk t;
};

/// Writes the 8x8 samples of `coefficients` (natural order, dequantised) to `out`, rows `stride` apart.
fn inverseDct(coefficients: *const [64]f32, out: []u8, stride: usize) void {
    var rows: [64]f32 = undefined;
    for (0..8) |v| {
        const row = coefficients[v * 8 ..][0..8];
        for (0..8) |x| {
            var sum: f32 = 0;
            for (0..8) |u| sum += row[u] * cos_table[x][u];
            rows[v * 8 + x] = sum;
        }
    }
    for (0..8) |y| for (0..8) |x| {
        var sum: f32 = 0;
        for (0..8) |v| sum += rows[v * 8 + x] * cos_table[y][v];
        out[y * stride + x] = clamp(sum + 128);
    };
}

const testing = std.testing;

/// The pixels of a binary PGM or PPM file, as RGBA.
fn readPnm(gpa: std.mem.Allocator, bytes: []const u8) !Image {
    var fields: [4]u32 = undefined;
    var rest = bytes;
    for (&fields) |*f| {
        while (std.ascii.isWhitespace(rest[0])) rest = rest[1..];
        const end = std.mem.indexOfAny(u8, rest, " \t\r\n").?;
        f.* = if (f == &fields[0]) rest[1] - '0' else try std.fmt.parseInt(u32, rest[0..end], 10);
        rest = rest[end..];
    }
    rest = rest[1..];
    const n: usize = if (fields[0] == 5) 1 else 3;
    const pixels = try gpa.alloc(u8, @as(usize, fields[1]) * fields[2] * 4);
    for (0..@as(usize, fields[1]) * fields[2]) |i| {
        for (0..3) |c| pixels[i * 4 + c] = rest[i * n + if (n == 1) 0 else c];
        pixels[i * 4 + 3] = 255;
    }
    return .{ .width = fields[1], .height = fields[2], .pixels = pixels };
}

test "decodes within three levels of libjpeg" {
    const gpa = testing.allocator;
    // Against `djpeg -nosmooth`, which upsamples as this decoder does. What is left is libjpeg's integer
    // inverse DCT, a level off now and then, which colour conversion scales by up to 1.8 in red and blue.
    // Measured: 1 level at most for grey, 3 at most for colour, on 2 to 4% of samples.
    const cases = .{
        .{ "grey", 13, 11 }, .{ "444", 17, 9 },          .{ "420", 21, 19 },
        .{ "422", 19, 13 },  .{ "420_restart", 35, 21 }, .{ "420_scans", 23, 17 },
    };
    inline for (cases) |c| {
        const image = try decode(gpa, @embedFile("testdata/jpeg_" ++ c[0] ++ ".jpg"));
        defer gpa.free(image.pixels);
        const want = try readPnm(gpa, @embedFile("testdata/jpeg_" ++ c[0] ++ ".pnm"));
        defer gpa.free(want.pixels);
        try testing.expectEqual(@as(u32, c[1]), image.width);
        try testing.expectEqual(@as(u32, c[2]), image.height);
        var worst: u8 = 0;
        var off: usize = 0;
        for (image.pixels, want.pixels) |a, b| {
            worst = @max(worst, @max(a, b) - @min(a, b));
            off += @intFromBool(a != b);
        }
        try testing.expect(worst <= 3 and off * 20 < image.pixels.len / 4 * 3);
    }
}

test "refuses what it does not decode, and corrupt or truncated files" {
    const gpa = testing.allocator;
    try testing.expectError(error.ProgressiveJpegUnsupported, decode(gpa, @embedFile("testdata/jpeg_progressive.jpg")));
    try testing.expectError(error.ArithmeticJpegUnsupported, decode(gpa, @embedFile("testdata/jpeg_arithmetic.jpg")));
    try testing.expectError(error.JpegPrecisionUnsupported, decode(gpa, @embedFile("testdata/jpeg_12bit.jpg")));
    try testing.expectError(error.LosslessJpegUnsupported, decode(gpa, @embedFile("testdata/jpeg_lossless.jpg")));
    // A four-component (CMYK) frame header.
    try testing.expectError(error.JpegComponentsUnsupported, decode(gpa, "\xff\xd8\xff\xc0\x00\x14\x08\x00\x10\x00\x10\x04\x01\x11\x00\x02\x11\x00\x03\x11\x00\x04\x11\x00"));
    try testing.expectError(error.NotJpeg, decode(gpa, "\x89PNG"));

    const good = @embedFile("testdata/jpeg_420_restart.jpg");
    for (0..good.len) |len| if (decode(gpa, good[0..len])) |image| {
        gpa.free(image.pixels);
        return error.TestUnexpectedResult;
    } else |_| {};
    // Every byte flipped in turn: an error or an image, never a crash or a read out of bounds.
    const bad = try gpa.dupe(u8, good);
    defer gpa.free(bad);
    for (0..bad.len) |i| for ([_]u8{ 0x01, 0x80, 0xff }) |x| {
        @memcpy(bad, good);
        bad[i] ^= x;
        if (decode(gpa, bad)) |image| gpa.free(image.pixels) else |_| {}
    };
}
