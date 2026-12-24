//! `bake-ground [--normal gl|dx] [--max-texture-size N] [--mean R,G,B] [--material material.json] <metres> <base colour> <normal> <roughness> <height> <output> [depfile]`:
//! bakes one ground set, the textures of one layer of a world's terrain, into the baked mesh format
//! (src/render/baked.zig) through the mesh bake, so it shares its encoders, mip chains and limits. The set is a mesh
//! of one tile: a square `metres` a side on y = 0 with texture coordinates 0 to 1, whose one material is the set:
//! base colour (sRGB BC7) with the height in its alpha, normal map (BC5), and roughness in the green of its
//! metallic-roughness texture (linear BC7), metallic 0. The four images are PNG or JPEG, square and the same
//! size; the normal map's green points up the image (glTF's convention) unless --normal dx, the roughness and height are greyscale
//! (their red is read), higher height is higher ground. `--mean` scales the base colour, each channel in linear,
//! so that its mean is that linear colour, the colour the layer's far ground takes.

const std = @import("std");
const baked = @import("baked");
const bake = @import("bake.zig");
const png = @import("png.zig");
const jpeg = @import("jpeg.zig");

const usage = "usage: bake-ground [--normal gl|dx] [--max-texture-size N] [--mean R,G,B] [--material material.json] <metres> <base colour> <normal> <roughness> <height> <output> [depfile]\n";

/// One set as the bake takes it: the tile and its three textures.
pub const Set = struct {
    vertices: [4]baked.Vertex,
    textures: [3]bake.Texture,

    /// From decoded base colour, normal, roughness and height images, whose pixels it takes over: height goes
    /// into the base colour's alpha, roughness into the green of the metallic-roughness texture; the base colour
    /// scaled to `mean` on average, if given.
    pub fn init(images: [4]png.Image, metres: f32, mean: ?[3]f32) !Set {
        const side = images[0].width;
        for (images) |i| if (i.width != side or i.height != side) return error.GroundImagesNotSquareOfOneSize;
        if (!std.math.isPowerOfTwo(side)) return error.GroundImagesNotPowerOfTwo;
        if (!(metres > 0 and std.math.isFinite(metres))) return error.GroundSizeInvalid;
        const base = images[0].pixels;
        if (mean) |want| {
            var linear: [256]f32 = undefined;
            for (&linear, 0..) |*l, c| l.* = toLinear(@floatFromInt(c));
            var sum: [3]f64 = @splat(0);
            for (0..base.len / 4) |p| for (&sum, 0..) |*a, c| {
                a.* += linear[base[p * 4 + c]];
            };
            var factor: [3]f32 = undefined;
            for (&factor, want, sum) |*f, w, a| {
                if (!(w >= 0 and w <= 1)) return error.GroundMeanInvalid;
                f.* = w / @max(@as(f32, @floatCast(a / @as(f64, @floatFromInt(base.len / 4)))), 1e-6);
            }
            for (0..base.len / 4) |p| for (0..3) |c| {
                base[p * 4 + c] = toSrgb(linear[base[p * 4 + c]] * factor[c]);
            };
        }
        const normal = images[1].pixels;
        const roughness = images[2].pixels;
        for (0..base.len / 4) |p| {
            base[p * 4 + 3] = images[3].pixels[p * 4];
            normal[p * 4 + 3] = 255;
            roughness[p * 4 + 1] = roughness[p * 4];
            roughness[p * 4 + 2] = 0;
        }
        var s: Set = .{ .vertices = undefined, .textures = .{
            .{ .image = images[0], .srgb = true },
            .{ .image = images[1], .srgb = false },
            .{ .image = images[2], .srgb = false },
        } };
        // v grows with z, as the terrain shader's view from above reads the set.
        for (&s.vertices, [4][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |*v, c|
            v.* = .{ .position = .{ c[0] * metres, 0, c[1] * metres }, .normal = .{ 0, 1, 0 }, .u = c[0], .v = c[1] };
        return s;
    }

    pub fn input(s: *const Set, max_texture_size: u32) bake.Input {
        return .{
            .vertices = &s.vertices,
            // Counter-clockwise seen from above.
            .indices = &.{ 0, 2, 1, 1, 2, 3 },
            .materials = &.{.{ .base_color_texture = 0, .normal_texture = 1, .metallic_roughness_texture = 2, .metallic_factor = 0 }},
            .textures = &s.textures,
            .max_texture_size = max_texture_size,
            .keep_alpha = true,
        };
    }
};

fn toLinear(c: f32) f32 {
    const v = c / 255;
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

fn toSrgb(linear: f32) u8 {
    const l = std.math.clamp(linear, 0, 1);
    return @intFromFloat(@round(255 * if (l <= 0.0031308) l * 12.92 else 1.055 * std.math.pow(f32, l, 1.0 / 2.4) - 0.055));
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    var args = (try init.minimal.args.toSlice(arena))[1..];
    var max_texture_size: u32 = bake.default_max_texture_size;
    var mean: ?[3]f32 = null;
    var directx = false;
    var made: ?[]const u8 = null;
    while (args.len >= 2 and std.mem.startsWith(u8, args[0], "--")) : (args = args[2..]) {
        if (std.mem.eql(u8, args[0], "--max-texture-size")) {
            max_texture_size = std.fmt.parseInt(u32, args[1], 10) catch 0;
            if (max_texture_size == 0) {
                std.debug.print("bake-ground: --max-texture-size {s}: not a whole number above 0\n", .{args[1]});
                return 2;
            }
        } else if (std.mem.eql(u8, args[0], "--normal")) {
            directx = std.mem.eql(u8, args[1], "dx");
            if (!directx and !std.mem.eql(u8, args[1], "gl")) {
                std.debug.print(usage, .{});
                return 2;
            }
        } else if (std.mem.eql(u8, args[0], "--mean")) {
            var parts = std.mem.splitScalar(u8, args[1], ',');
            var m: [3]f32 = undefined;
            for (&m) |*v| v.* = std.fmt.parseFloat(f32, parts.next() orelse "") catch std.math.nan(f32);
            mean = m;
        } else if (std.mem.eql(u8, args[0], "--material")) {
            made = args[1];
        } else break;
    }
    if (args.len != 6 and args.len != 7) {
        std.debug.print(usage, .{});
        return 2;
    }
    const io = init.io;
    // A material made from code knows its own size.
    const metres = if (made) |path| madeSize(io, arena, path) catch |err| {
        std.debug.print("bake-ground: {s}: {t}\n", .{ path, err });
        return 1;
    } else std.fmt.parseFloat(f32, args[0]) catch std.math.nan(f32);
    const gpa = init.gpa;
    const start = std.Io.Timestamp.now(io, .awake);
    const cwd = std.Io.Dir.cwd();
    var images: [4]png.Image = undefined;
    for (&images, args[1..5]) |*image, path| {
        const bytes = cwd.readFileAlloc(io, path, arena, .unlimited) catch |err| {
            std.debug.print("bake-ground: cannot read {s}: {t}\n", .{ path, err });
            return 1;
        };
        image.* = (if (std.mem.startsWith(u8, bytes, "\xff\xd8")) jpeg.decode(arena, bytes) else png.decode(arena, bytes)) catch |err| {
            std.debug.print("bake-ground: {s}: {t}\n", .{ path, err });
            return 1;
        };
    }
    if (directx) flipNormalY(images[1].pixels);
    const set = Set.init(images, metres, mean) catch |err| {
        std.debug.print("bake-ground: {d} metres, images {d}x{d}, {d}x{d}, {d}x{d}, {d}x{d}: {t}\n", .{ metres, images[0].width, images[0].height, images[1].width, images[1].height, images[2].width, images[2].height, images[3].width, images[3].height, err });
        return 1;
    };
    var in = set.input(max_texture_size);
    in.io = io;
    const result = try bake.bake(gpa, in);
    defer result.deinit(gpa);
    try cwd.writeFile(io, .{ .sub_path = args[5], .data = result.blob });
    if (args.len == 7) {
        var depfile: std.Io.Writer.Allocating = .init(arena);
        try depfile.writer.print("{s}:", .{escape(arena, args[5])});
        for (args[1..5]) |f| try depfile.writer.print(" {s}", .{escape(arena, f)});
        try depfile.writer.writeByte('\n');
        try cwd.writeFile(io, .{ .sub_path = args[6], .data = depfile.written() });
    }
    const m = try baked.readDetailed(result.blob);
    const seconds = @as(f64, @floatFromInt(start.untilNow(io, .awake).toNanoseconds())) / 1e9;
    // To stdout, which a build keeps quiet; stderr output makes zig build report the step as a failed command.
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const w = &stdout.interface;
    try w.print("bake-ground {s}: {d} m, {d} bytes, {d:.2} s\n", .{ std.fs.path.basename(args[1]), metres, result.blob.len, seconds });
    for (m.textures, result.texture_psnr, [_][]const u8{ "base colour", "normal", "roughness" }) |t, p, name| {
        try w.print("  {s}: {d}x{d} {t}, PSNR {d:.1} dB", .{ name, t.width, t.height, t.format, p.colour });
        if (p.alpha) |a| try w.print(", height {d:.1} dB", .{a});
        try w.writeByte('\n');
    }
    try w.flush();
    return 0;
}

fn madeSize(io: std.Io, arena: std.mem.Allocator, path: []const u8) !f32 {
    const json = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
    const size = (try std.json.parseFromSliceLeaky(baked.Made, arena, json, .{})).size;
    return if (size[0] == size[1]) size[0] else error.GroundTileNotSquare;
}

/// `path` as a make rule writes it: spaces escaped.
fn escape(arena: std.mem.Allocator, path: []const u8) []const u8 {
    return std.mem.replaceOwned(u8, arena, path, " ", "\\ ") catch path;
}

test "a ground set keeps its height in the base colour's alpha and its size in the tile" {
    const testing = std.testing;
    const side = 16;
    var images: [4]png.Image = undefined;
    for (&images, 0..) |*image, k| {
        image.* = .{ .width = side, .height = side, .pixels = try testing.allocator.alloc(u8, side * side * 4) };
        for (0..side * side) |p| {
            const x: u8 = @intCast(p % side);
            const y: u8 = @intCast(p / side);
            image.pixels[p * 4 ..][0..4].* = switch (k) {
                0 => .{ 90, 70, 40, 255 },
                1 => .{ 128, 128, 255, 0 },
                2 => .{ 200, 200, 200, 255 },
                else => .{ x * 16, x * 16, x * 16, y },
            };
        }
    }
    defer for (images) |i| testing.allocator.free(i.pixels);
    const set: Set = try .init(images, 2.5, null);
    const result = try bake.bake(testing.allocator, set.input(4096));
    defer result.deinit(testing.allocator);
    const m = try baked.readDetailed(result.blob);
    try testing.expectEqual(@as(usize, 3), m.textures.len);
    try testing.expectEqual(baked.Format.bc7_srgb, m.textures[m.materials[0].base_color_texture].format);
    try testing.expectEqual(@as(f32, 0), m.materials[0].metallic_factor);
    var decoded: [side * side * 4]u8 = undefined;
    baked.decodeLevel(.bc7_srgb, m.textureLevel(0, 0), side, side, &decoded);
    // The height ramp survives in alpha within BC7's error; colour is untouched by it.
    for (0..side * side) |p| {
        try testing.expect(@abs(@as(i32, decoded[p * 4 + 3]) - @as(i32, @intCast(p % side * 16))) <= 8);
        try testing.expect(@abs(@as(i32, decoded[p * 4]) - 90) <= 4);
    }
    baked.decodeLevel(.bc7_unorm, m.textureLevel(2, 0), side, side, &decoded);
    try testing.expect(@abs(@as(i32, decoded[1]) - 200) <= 2);
    var extent: f32 = 0;
    for (m.vertices) |v| extent = @max(extent, v.position[0]);
    try testing.expectEqual(@as(f32, 2.5), extent);
    try testing.expectError(error.GroundSizeInvalid, Set.init(images, 0, null));
}

test "--mean scales the base colour to that mean in linear" {
    const testing = std.testing;
    const side = 4;
    var images: [4]png.Image = undefined;
    for (&images) |*image| image.* = .{ .width = side, .height = side, .pixels = try testing.allocator.alloc(u8, side * side * 4) };
    defer for (images) |i| testing.allocator.free(i.pixels);
    for (0..side * side) |p| {
        const v: u8 = if (p % 2 == 0) 60 else 120;
        images[0].pixels[p * 4 ..][0..4].* = .{ v, v / 2, v / 3, 255 };
        for (images[1..]) |i| i.pixels[p * 4 ..][0..4].* = .{ 128, 128, 255, 255 };
    }
    const want = [3]f32{ 0.1, 0.05, 0.02 };
    _ = try Set.init(images, 1, want);
    for (want, 0..) |w, c| {
        var sum: f32 = 0;
        for (0..side * side) |p| sum += toLinear(@floatFromInt(images[0].pixels[p * 4 + c]));
        try testing.expectApproxEqAbs(w, sum / (side * side), 0.003);
    }
    try testing.expectError(error.GroundMeanInvalid, Set.init(images, 1, .{ -1, 0, 0 }));
}

fn flipNormalY(rgba: []u8) void {
    var i: usize = 1;
    while (i < rgba.len) : (i += 4) rgba[i] = 255 - rgba[i];
}

test "DirectX ground normals invert just green" {
    var pixels = [_]u8{ 12, 0, 100, 35, 255, 223, 191, 255 };
    flipNormalY(&pixels);
    try std.testing.expectEqualSlices(u8, &.{ 12, 255, 100, 35, 255, 32, 191, 255 }, &pixels);
}
