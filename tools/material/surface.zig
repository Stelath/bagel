const std = @import("std");
const Maker = @import("maker.zig").Maker;
const Field = @import("maker.zig").Field;
const lerp = std.math.lerp;
const space = @import("space.zig");

pub const Color = @Vector(3, f32);

pub const Surface = struct {
    height: Field,
    color: []Color,
    roughness: Field,
    metal: ?Field = null,
    opacity: ?Field = null,
    finish: ?Field = null,
    shaped: f32 = 0,
};

pub fn layer(m: Maker, under: Surface, top: Surface, mask: Field) !Surface {
    var out = try m.surface();
    for (mask, out.height, out.color, out.roughness, 0..) |t0, *h, *c, *r, i| {
        const t = std.math.clamp(t0, 0, 1);
        h.* = lerp(under.height[i], top.height[i], t);
        c.* = lerp(under.color[i], top.color[i], @as(Color, @splat(t)));
        r.* = lerp(under.roughness[i], top.roughness[i], t);
    }
    inline for (.{ "metal", "opacity", "finish" }, .{ 0, 1, 1 }) |name, unsaid| {
        const a: ?Field = @field(under, name);
        const b: ?Field = @field(top, name);
        if (a != null or b != null) {
            const f = try m.field();
            for (f, mask, 0..) |*v, t, i| v.* = lerp(if (a) |x| x[i] else unsaid, if (b) |x| x[i] else unsaid, std.math.clamp(t, 0, 1));
            @field(out, name) = f;
        }
    }
    return out;
}

pub const Images = struct {
    color: []u8,
    /// Green up the image, as glTF's.
    normal: []u8,
    roughness: []u8,
    height: []u8,
    metal: ?[]u8 = null,
    finish: ?[]u8 = null,
    relief: f32,
};

pub fn images(m: Maker, s: Surface) !Images {
    const n = m.side * m.side;
    if (s.height.len != n or s.color.len != n or s.roughness.len != n) return error.WrongFieldSize;
    for ([_]?Field{ s.metal, s.opacity, s.finish }) |extra| if (extra) |f| {
        if (f.len != n) return error.WrongFieldSize;
        for (f) |v| if (!std.math.isFinite(v)) return error.NotANumber;
    };
    var lo: f32 = std.math.inf(f32);
    var hi: f32 = -std.math.inf(f32);
    for (s.height, s.color, s.roughness) |h, c, r| {
        if (!std.math.isFinite(h + r + @reduce(.Add, c))) return error.NotANumber;
        lo = @min(lo, h);
        hi = @max(hi, h);
    }
    var out: Images = .{ .color = undefined, .normal = undefined, .roughness = undefined, .height = undefined, .relief = hi - lo };
    inline for (.{ "color", "normal", "roughness" }) |name| @field(out, name) = try m.gpa.alloc(u8, n * 4);
    out.height = try m.gpa.alloc(u8, n * 2);
    inline for (.{ "metal", "finish" }) |name| if (@field(s, name)) |f| {
        const grey = try m.gpa.alloc(u8, n * 4);
        for (f, 0..) |v, i| grey[i * 4 ..][0..4].* = .{ byte(v), byte(v), byte(v), 255 };
        @field(out, name) = grey;
    };
    const texel = m.texel();
    const fine = try m.field();
    @memcpy(fine, s.height);
    if (s.shaped > 0) for (fine, try m.blur(s.height, s.shaped)) |*f, wide| {
        f.* -= wide;
    };
    for (0..m.side) |y| for (0..m.side) |x| {
        const i = y * m.side + x;
        const row = y * m.side;
        const h = fine[i];
        const right = slopeOf(h - fine[row + (x + m.side - 1) % m.side], fine[row + (x + 1) % m.side] - h, texel[0]);
        const up = slopeOf(h - fine[(y + 1) % m.side * m.side + x], fine[(y + m.side - 1) % m.side * m.side + x] - h, texel[1]);
        const slope = Color{ -right, -up, 1 };
        const normal = slope / @as(Color, @splat(@sqrt(@reduce(.Add, slope * slope))));
        inline for (0..3) |c| {
            out.color[i * 4 + c] = byte(srgb(s.color[i][c]));
            out.normal[i * 4 + c] = byte(normal[c] * 0.5 + 0.5);
            out.roughness[i * 4 + c] = byte(s.roughness[i]);
        }
        std.mem.writeInt(u16, out.height[i * 2 ..][0..2], @intFromFloat(@round((s.height[i] - lo) / @max(hi - lo, 1e-9) * 65535)), .big);
        inline for (.{ "color", "normal", "roughness" }) |name| @field(out, name)[i * 4 + 3] = 255;
        if (s.opacity) |o| out.color[i * 4 + 3] = byte(o[i]);
    };
    return out;
}

fn slopeOf(before: f32, after: f32, texel: f32) f32 {
    const a = before / texel;
    const b = after / texel;
    const less = if (@abs(a) < @abs(b)) a else b;
    const edge = space.smooth(1.5, 4, @abs(a - b)) * space.smooth(0.5, 0.25, @abs(less) / @max(@abs(a - b + less), 1e-6));
    return lerp(0.5 * (a + b), less, edge);
}

fn byte(x: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
}

fn srgb(linear: f32) f32 {
    return if (linear <= 0.0031308) linear * 12.92 else 1.055 * std.math.pow(f32, linear, 1.0 / 2.4) - 0.055;
}

pub fn png(gpa: std.mem.Allocator, rgba: []const u8) ![]const u8 {
    return write(gpa, rgba, 4, .{ 8, 6 });
}

pub fn png16(gpa: std.mem.Allocator, grey: []const u8) ![]const u8 {
    return write(gpa, grey, 2, .{ 16, 0 });
}

/// PNG's own: bits to a sample, and which samples there are.
fn write(gpa: std.mem.Allocator, image: []const u8, bytes: usize, kind: [2]u8) ![]const u8 {
    const side = std.math.sqrt(image.len / bytes);
    var file: std.Io.Writer.Allocating = .init(gpa);
    const w = &file.writer;
    try w.writeAll("\x89PNG\r\n\x1a\n");
    var header: [13]u8 = undefined;
    std.mem.writeInt(u32, header[0..4], @intCast(side), .big);
    std.mem.writeInt(u32, header[4..8], @intCast(side), .big);
    header[8..].* = .{ kind[0], kind[1], 0, 0, 0 };
    try chunk(w, "IHDR", &header);
    var data: std.Io.Writer.Allocating = try .initCapacity(gpa, image.len / 2 + 1024);
    const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
    var pack: std.compress.flate.Compress = try .init(&data.writer, window, .zlib, .fastest);
    const row = try gpa.alloc(u8, side * bytes + 1);
    row[0] = 2;
    for (0..side) |y| {
        const line = image[y * side * bytes ..][0 .. side * bytes];
        if (y == 0) @memcpy(row[1..], line) else for (row[1..], line, image[(y - 1) * side * bytes ..][0 .. side * bytes]) |*r, a, b| {
            r.* = a -% b;
        }
        try pack.writer.writeAll(row);
    }
    try pack.finish();
    try chunk(w, "IDAT", data.written());
    try chunk(w, "IEND", "");
    return file.written();
}

fn chunk(w: *std.Io.Writer, name: *const [4]u8, data: []const u8) !void {
    try w.writeInt(u32, @intCast(data.len), .big);
    try w.writeAll(name);
    try w.writeAll(data);
    var crc: std.hash.Crc32 = .init();
    crc.update(name);
    crc.update(data);
    try w.writeInt(u32, crc.final(), .big);
}
