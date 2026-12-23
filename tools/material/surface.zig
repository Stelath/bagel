//! What a material hands back, and the four images made of it: base colour, normal, roughness and height, as
//! `GroundSource` and `MeshSource.materials` in build.zig take them.

const std = @import("std");
const field = @import("field.zig");
const Field = field.Field;

/// Linear red, green and blue: the share of light given back, 0 to 1. Bark is about 0.1, snow 0.9.
pub const Color = @Vector(3, f32);

pub const Surface = struct {
    /// Metres. Only differences count.
    height: Field,
    color: []Color,
    /// 0 a mirror, 1 chalk.
    roughness: Field,
    /// 1 where the surface is bare metal, whose colour is then its reflection's; 0 for all else. Null for none.
    metal: ?Field = null,
    /// 1 where there is a surface, 0 where one sees through, for leaves and wire: cut out at a half. Null for no holes.
    opacity: ?Field = null,
    /// How much of its finish a texel has, 0 to 1, for one that sets `bagel.Finish.masked`: where paint is still glossy,
    /// where a crack glows. Null for all over.
    finish: ?Field = null,
};

pub const Images = struct {
    /// sRGB, opacity in its alpha.
    color: []u8,
    /// Tangent space, green up the image, as glTF's.
    normal: []u8,
    /// Grey, but for the finish in its red where there is one.
    roughness: []u8,
    /// Black at the lowest point, white at the highest, `relief` metres above it.
    height: []u8,
    metal: ?[]u8 = null,
    relief: f32,
};

/// Fails where the material holds a number that is none, which would otherwise be a black speck to hunt for.
pub fn images(g: field.Grid, s: Surface) !Images {
    const n = g.side * g.side;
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
    inline for (.{ "color", "normal", "roughness", "height" }) |name| @field(out, name) = try g.gpa.alloc(u8, n * 4);
    if (s.metal) |metal| {
        out.metal = try g.gpa.alloc(u8, n * 4);
        for (metal, 0..) |v, i| out.metal.?[i * 4 ..][0..4].* = .{ byte(v), byte(v), byte(v), 255 };
    }
    const texel = g.texel();
    for (0..g.side) |y| for (0..g.side) |x| {
        const i = y * g.side + x;
        const row = y * g.side;
        const right = s.height[row + (x + 1) % g.side] - s.height[row + (x + g.side - 1) % g.side];
        const up = s.height[(y + g.side - 1) % g.side * g.side + x] - s.height[(y + 1) % g.side * g.side + x];
        const slope = Color{ -right / (2 * texel[0]), -up / (2 * texel[1]), 1 };
        const normal = slope / @as(Color, @splat(@sqrt(@reduce(.Add, slope * slope))));
        inline for (0..3) |c| {
            out.color[i * 4 + c] = byte(srgb(s.color[i][c]));
            out.normal[i * 4 + c] = byte(normal[c] * 0.5 + 0.5);
            out.roughness[i * 4 + c] = byte(s.roughness[i]);
            out.height[i * 4 + c] = byte((s.height[i] - lo) / @max(hi - lo, 1e-9));
        }
        inline for (.{ "color", "normal", "roughness", "height" }) |name| @field(out, name)[i * 4 + 3] = 255;
        if (s.opacity) |o| out.color[i * 4 + 3] = byte(o[i]);
        if (s.finish) |f| out.roughness[i * 4] = byte(f[i]);
    };
    return out;
}

fn byte(x: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
}

fn srgb(linear: f32) f32 {
    return if (linear <= 0.0031308) linear * 12.92 else 1.055 * std.math.pow(f32, linear, 1.0 / 2.4) - 0.055;
}

/// A square RGBA image as a PNG file.
pub fn png(gpa: std.mem.Allocator, rgba: []const u8) ![]const u8 {
    const side = std.math.sqrt(rgba.len / 4);
    var file: std.Io.Writer.Allocating = .init(gpa);
    const w = &file.writer;
    try w.writeAll("\x89PNG\r\n\x1a\n");
    var header: [13]u8 = undefined;
    std.mem.writeInt(u32, header[0..4], @intCast(side), .big);
    std.mem.writeInt(u32, header[4..8], @intCast(side), .big);
    header[8..].* = .{ 8, 6, 0, 0, 0 };
    try chunk(w, "IHDR", &header);
    // Each row less the one above it, which packs smaller.
    var data: std.Io.Writer.Allocating = try .initCapacity(gpa, rgba.len / 2 + 1024);
    const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
    var pack: std.compress.flate.Compress = try .init(&data.writer, window, .zlib, .fastest);
    const row = try gpa.alloc(u8, side * 4 + 1);
    row[0] = 2;
    for (0..side) |y| {
        const line = rgba[y * side * 4 ..][0 .. side * 4];
        if (y == 0) @memcpy(row[1..], line) else for (row[1..], line, rgba[(y - 1) * side * 4 ..][0 .. side * 4]) |*r, a, b| {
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
