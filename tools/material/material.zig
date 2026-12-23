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
const patterns = @import("pattern.zig");
const surface = @import("surface.zig");

pub const Field = fields.Field;
pub const Bend = fields.Bend;
pub const Noise = noises.Noise;
pub const Cells = noises.Cells;
pub const CellShape = noises.CellShape;
pub const TileShape = patterns.TileShape;
pub const Tiles = patterns.Tiles;
pub const Cloth = patterns.Cloth;
pub const Weave = patterns.Weave;
pub const Scatter = patterns.Scatter;
pub const Spot = patterns.Spot;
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

    /// Bricks, planks, slabs: tiles in rows, herringbone or hexagons.
    pub fn tiles(m: Maker, t: TileShape) !Tiles {
        return patterns.tiles(m.grid, t);
    }

    /// Threads over and under each other: linen, denim, baskets.
    pub fn weave(m: Maker, c: Cloth) !Weave {
        return patterns.weave(m.grid, c);
    }

    /// Leaves, pebbles, scratches: calls `context.draw(spot)` for each texel under each of the pieces it strews.
    pub fn scatter(m: Maker, s: Scatter, context: anytype) void {
        patterns.scatter(m.grid, s, context);
    }

    /// The share of the sky each texel sees, less in cracks than on crests, from what lies within `reach` metres.
    pub fn openness(m: Maker, height: Field, reach: f32) !Field {
        return fields.openness(m.grid, height, reach);
    }

    /// Metres to the nearest texel where `mask` is over a half.
    pub fn distance(m: Maker, mask: Field) !Field {
        return fields.distance(m.grid, mask);
    }

    /// `f` run down the tile as rust or water does, fading over `length` metres.
    pub fn drip(m: Maker, f: Field, length: f32) !Field {
        return fields.drip(m.grid, f, length);
    }

    /// The share of the tile lower than each texel, 0 to 1: `ranked` over 0.7 is three tenths of the tile, whatever `f` is.
    pub fn ranked(m: Maker, f: Field) !Field {
        return fields.ranked(m.grid, f);
    }

    /// `f` washed down the slopes of `height` over `length` metres.
    pub fn flow(m: Maker, f: Field, height: Field, length: f32) !Field {
        return fields.flow(m.grid, f, height, length);
    }

    /// One material over another: `top` where `mask` is 1, `under` where it is 0. Either may come from another file's `make`.
    pub fn layer(m: Maker, under: Surface, top: Surface, mask: Field) !Surface {
        const out: Surface = .{
            .height = try m.field(),
            .color = try m.colors(),
            .roughness = try m.field(),
            .metal = if (under.metal != null or top.metal != null) try m.field() else null,
            .opacity = under.opacity,
            .finish = if (under.finish != null or top.finish != null) try m.field() else null,
        };
        for (mask, 0..) |t0, i| {
            const t = std.math.clamp(t0, 0, 1);
            out.height[i] = lerp(under.height[i], top.height[i], t);
            out.color[i] = mix(under.color[i], top.color[i], t);
            out.roughness[i] = lerp(under.roughness[i], top.roughness[i], t);
            if (out.finish) |finish| finish[i] = lerp(if (under.finish) |f| f[i] else 0, if (top.finish) |f| f[i] else 0, t);
            if (out.metal) |metal| metal[i] = lerp(if (under.metal) |f| f[i] else 0, if (top.metal) |f| f[i] else 0, t);
        }
        return out;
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

pub const lerp = std.math.lerp;

/// `a` at 0, `b` at 1.
pub fn mix(a: Color, b: Color, t: f32) Color {
    return a + (b - a) * @as(Color, @splat(std.math.clamp(t, 0, 1)));
}

pub const Stop = struct { f32, Color };

/// The colour at `t` along `stops`, which go up in their first numbers.
pub fn ramp(t: f32, stops: []const Stop) Color {
    for (stops[1..], stops[0 .. stops.len - 1]) |b, a| if (t < b[0]) return mix(a[1], b[1], (t - a[0]) / (b[0] - a[0]));
    return stops[stops.len - 1][1];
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
    try expectTiles((try m.tiles(.{ .size = .{ 0.2, 0.15 }, .shift = 0.5, .seed = 4, .bend = by })).edge, 128);
    try expectTiles(try m.openness(n, 0.1), 128);
    try expectTiles((try m.tiles(.{ .size = .{ 0.2, 0.05 }, .lay = .herringbone, .seed = 4, .bend = by })).edge, 128);
    try expectTiles((try m.tiles(.{ .size = .{ 0.2, 0.17 }, .lay = .hexagons, .seed = 4 })).edge, 128);
    try expectTiles((try m.weave(.{ .size = .{ 0.1, 0.1 }, .over = 3, .seed = 4 })).height, 128);
    try expectTiles(try m.flow(n, n, 0.05), 128);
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

test "a brick is one brick all over, across the tile's edge too" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(128, .{ 1, 1 });
    const b = try m.tiles(.{ .size = .{ 0.25, 0.125 }, .shift = 0.5, .seed = 1 });
    // Every second row's first brick starts half a brick before the tile and ends it.
    for (0..8) |row| {
        const y = row * 16 + 8;
        try std.testing.expectEqual(row % 2 == 1, b.id[y * 128] == b.id[y * 128 + 127]);
        try std.testing.expect(b.id[y * 128 + 40] != b.id[(y + 16) % 128 * 128 + 40]);
    }
    try std.testing.expectApproxEqAbs(0.0625, std.mem.max(f32, b.edge), 0.005);
}

test "a herringbone's tiles all have the size asked for, a hexagon's middle is half a tile from its side" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(128, .{ 1, 1 });
    // Two by eight tiles to a square of 0.5: 32 tiles of 0.25 by 0.125 on the tile, each 512 texels.
    const b = try m.tiles(.{ .size = .{ 0.25, 0.125 }, .lay = .herringbone, .seed = 1 });
    var count: std.AutoHashMap(u32, usize) = .init(t.arena.allocator());
    var down: f32 = 0;
    for (b.id, b.down) |id, d| {
        const e = try count.getOrPutValue(@bitCast(id), 0);
        e.value_ptr.* += 1;
        down += d;
    }
    try std.testing.expectEqual(32, count.count());
    var sizes = count.valueIterator();
    while (sizes.next()) |n| try std.testing.expectEqual(512, n.*);
    try std.testing.expectEqual(128 * 64, down);
    const hex = try m.tiles(.{ .size = .{ 0.25, 0.25 * 0.866 }, .lay = .hexagons, .seed = 1 });
    try std.testing.expectApproxEqAbs(0.125, std.mem.max(f32, hex.edge), 0.006);
}

test "a rank covers the share asked for, and what flows ends up lower" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(64, .{ 1, 1 });
    const n = try m.noise(.{ .size = .{ 0.3, 0.3 }, .seed = 1 });
    var over: usize = 0;
    for (try m.ranked(n)) |v| over += @intFromBool(v >= 0.7);
    try std.testing.expectApproxEqAbs(0.3 * 4096.0, @as(f32, @floatFromInt(over)), 1);
    // A ridge along the top; what lies a little below it is carried down, not up.
    const hill = try m.field();
    const dirt = try m.field();
    for (hill, dirt, 0..) |*h, *d, k| {
        h.* = @cos(std.math.tau * @as(f32, @floatFromInt(k / 64)) / 64);
        d.* = @floatFromInt(@intFromBool(k / 64 == 4));
    }
    const washed = try m.flow(dirt, hill, 0.1);
    try std.testing.expect(washed[8 * 64 + 9] > 0.1);
    try std.testing.expectEqual(0, washed[2 * 64 + 9]);
}

test "distance is the shortest way in metres, round the tile's edge and on texels of any shape" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(32, .{ 1, 2 });
    const mask = try m.field();
    @memset(mask, 0);
    const marks = [_][2]usize{ .{ 1, 2 }, .{ 20, 30 }, .{ 9, 11 } };
    for (marks) |p| mask[p[1] * 32 + p[0]] = 1;
    const d = try m.distance(mask);
    for (d, 0..) |got, i| {
        var want: f32 = 9;
        for (marks) |p| for (0..9) |k| {
            const dx = @as(f32, @floatFromInt(i % 32)) - @as(f32, @floatFromInt(p[0])) + 32 * (@as(f32, @floatFromInt(k % 3)) - 1);
            const dy = @as(f32, @floatFromInt(i / 32)) - @as(f32, @floatFromInt(p[1])) + 32 * (@as(f32, @floatFromInt(k / 3)) - 1);
            want = @min(want, @sqrt(dx * dx / (32 * 32) + dy * dy / (16 * 16)));
        };
        try std.testing.expectApproxEqAbs(want, got, 1e-4);
    }
    @memset(mask, 0);
    try std.testing.expect(std.math.isInf((try m.distance(mask))[0]));
}

test "a pit sees less sky than the plain around it, and what drips fades on its way down and round" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(64, .{ 1, 1 });
    const f = try m.field();
    @memset(f, 0);
    f[60 * 64 + 5] = 1;
    const run = try m.drip(f, 0.25);
    try std.testing.expectApproxEqAbs(@exp(-0.5), run[4 * 64 + 5], 0.01);
    try std.testing.expectEqual(0, run[4 * 64 + 6]);
    for (28..36) |y| @memset(f[y * 64 + 28 ..][0..8], -0.1);
    f[60 * 64 + 5] = 0;
    const open = try m.openness(f, 0.2);
    try std.testing.expectEqual(1, open[10 * 64 + 10]);
    try std.testing.expect(open[32 * 64 + 32] < 0.6);
}

test "strewn pieces cover their share, those across the edge whole" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(256, .{ 2, 2 });
    var count: struct {
        texels: usize = 0,
        pub fn draw(c: *@This(), s: Spot) void {
            std.debug.assert(s.texel < 256 * 256);
            c.texels += 1;
        }
    } = .{};
    m.scatter(.{ .density = 50, .size = .{ 0.2, 0.1 }, .seed = 5 }, &count);
    // 200 pieces of 0.02 square metres, on texels of 1/128 metre.
    try std.testing.expectApproxEqRel(@as(f32, 200 * 0.02 * 128 * 128), @as(f32, @floatFromInt(count.texels)), 0.02);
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
