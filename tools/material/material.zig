//! Textures from code. A material is a Zig file of the game's own that imports this as `material`, says how many metres
//! its tile covers and makes a surface:
//!
//!     pub const size = .{ 1, 1 };
//!     pub fn make(m: material.Maker) !material.Surface { ... }
//!
//! `bagel.makeMaterial` in a build.zig runs it on the build machine and gives the images to the bake, which cannot tell
//! them from downloaded ones. Nothing here is in the game that ships.

const std = @import("std");
const noises = @import("noise.zig");
const fields = @import("field.zig");
const surface = @import("surface.zig");

pub const Field = fields.Field;
pub const Bend = fields.Bend;
pub const Noise = noises.Noise;
pub const Cells = noises.Cells;
pub const CellShape = noises.CellShape;
pub const Color = surface.Color;
pub const Surface = surface.Surface;
pub const Images = surface.Images;
pub const images = surface.images;
pub const png = surface.png;

/// What a material's `make` is given. Every size is in metres, and everything repeats with the tile.
pub const Maker = struct {
    grid: fields.Grid,

    /// `gpa` is an arena: nothing made is freed before it is.
    pub fn init(gpa: std.mem.Allocator, side: usize, size: [2]f32) Maker {
        return .{ .grid = .{ .gpa = gpa, .side = side, .size = size } };
    }

    /// A field to fill.
    pub fn field(m: Maker) !Field {
        return m.grid.field();
    }

    /// A colour for each texel to fill.
    pub fn colors(m: Maker) ![]Color {
        return m.grid.gpa.alloc(Color, m.grid.side * m.grid.side);
    }

    /// Smooth random bumps of mean 0 and standard deviation 1.
    pub fn noise(m: Maker, n: Noise) !Field {
        return noises.noise(m.grid, n);
    }

    /// Irregular pieces: plates, scales, stones, cracked mud.
    pub fn cells(m: Maker, c: CellShape) !Cells {
        return noises.cells(m.grid, c);
    }

    /// `f` averaged over about `reach` metres.
    pub fn blur(m: Maker, f: Field, reach: f32) !Field {
        return fields.blur(m.grid, f, reach);
    }

    /// `f` pushed about by `by`.
    pub fn bend(m: Maker, f: Field, by: Bend) !Field {
        return fields.bend(m.grid, f, by);
    }

    /// A field times a number, such as a noise as so many metres of height or of bend.
    pub fn scale(m: Maker, f: Field, by: f32) !Field {
        const out = try m.field();
        for (out, f) |*o, v| o.* = v * by;
        return out;
    }
};

/// 0 up to `from`, 1 past `to`, a smooth step between.
pub fn smooth(from: f32, to: f32, x: f32) f32 {
    const t = std.math.clamp((x - from) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}

/// `a` at 0, `b` at 1.
pub fn mix(a: Color, b: Color, t: f32) Color {
    return a + (b - a) * @as(Color, @splat(std.math.clamp(t, 0, 1)));
}

/// `c` brighter or darker.
pub fn shade(c: Color, by: f32) Color {
    return c * @as(Color, @splat(@max(by, 0)));
}

const Try = struct {
    arena: std.heap.ArenaAllocator,
    fn maker(t: *Try, side: usize, size: [2]f32) Maker {
        return .init(t.arena.allocator(), side, size);
    }
};

/// The largest step between neighbours across the tile's edge, next to the largest inside.
fn expectTiles(f: Field, side: usize) !void {
    var inside: f32 = 0;
    var edge: f32 = 0;
    for (0..side) |a| for (0..side) |b| {
        const next = (b + 1) % side;
        const step = @max(@abs(f[a * side + b] - f[a * side + next]), @abs(f[b * side + a] - f[next * side + a]));
        if (next == 0) edge = @max(edge, step) else inside = @max(inside, step);
    };
    try std.testing.expect(edge <= inside * 1.05);
}

test "every pattern repeats with the tile, whatever its shape" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(128, .{ 0.8, 1.6 });
    const n = try m.noise(.{ .size = .{ 0.1, 0.37 }, .seed = 3, .octaves = 3 });
    try expectTiles(n, 128);
    const by: Bend = .{ .x = try m.scale(n, 0.05), .y = try m.scale(n, -0.03) };
    try expectTiles(try m.bend(n, by), 128);
    try expectTiles(try m.blur(n, 0.03), 128);
    try expectTiles((try m.cells(.{ .size = .{ 0.2, 0.3 }, .seed = 4, .bend = by })).edge, 128);
}

test "noise has mean 0 and spread 1, the same for a seed and another for another" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(64, .{ 1, 1 });
    const a = try m.noise(.{ .size = .{ 0.1, 0.1 }, .seed = 1, .octaves = 4 });
    var sum: f64 = 0;
    var squares: f64 = 0;
    for (a) |v| {
        sum += v;
        squares += v * v;
    }
    try std.testing.expectApproxEqAbs(0, sum / 4096, 1e-3);
    try std.testing.expectApproxEqAbs(1, squares / 4096, 1e-3);
    try std.testing.expectEqualSlices(f32, a, try m.noise(.{ .size = .{ 0.1, 0.1 }, .seed = 1, .octaves = 4 }));
    try std.testing.expect(!std.mem.eql(f32, a, try m.noise(.{ .size = .{ 0.1, 0.1 }, .seed = 2, .octaves = 4 })));
}

test "a slope's normal leans down it by its true angle, on a tile of any shape" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(64, .{ 1, 2 });
    const h = try m.field();
    const c = try m.colors();
    const r = try m.field();
    @memset(c, @splat(0.5));
    @memset(r, 0.5);
    // Climbs one metre a metre up the image, but for the jump where the tile meets itself.
    for (h, 0..) |*v, i| v.* = -@as(f32, @floatFromInt(i / 64)) * 2.0 / 64.0;
    const out = try images(m.grid, .{ .height = h, .color = c, .roughness = r });
    const middle = out.normal[(32 * 64 + 32) * 4 ..][0..4].*;
    try std.testing.expectEqual([4]u8{ 128, 37, 218, 255 }, middle);
    try std.testing.expectEqual(188, out.color[0]);
    h[5] = std.math.nan(f32);
    try std.testing.expectError(error.NotANumber, images(m.grid, .{ .height = h, .color = c, .roughness = r }));
}
