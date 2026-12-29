//! Textures from code. A material is a Zig file of the game's own that imports this as `material`, says how many metres
//! its tile covers and makes a surface:
//!
//!     pub const size = .{ 1, 1 };
//!     pub const finish: material.Finish = .{ .coat = 1 }; // only if it has one
//!     pub fn make(m: material.Maker) !material.Surface { ... }
//!
//! `bagel.makeMaterial` in a build.zig runs it on the build machine and gives the images to the bake, which cannot tell
//! them from downloaded ones. Nothing here is in the game that ships.

const std = @import("std");
const baked = @import("baked");
const fields = @import("field.zig");
const noises = @import("noise.zig");
const patterns = @import("pattern.zig");
const surfaces = @import("surface.zig");
const meshes = @import("mesh.zig");
const growths = @import("growth.zig");

pub const Maker = @import("maker.zig").Maker;
pub const Field = @import("maker.zig").Field;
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
pub const PatchShape = patterns.PatchShape;
pub const Patches = patterns.Patches;
pub const JointShape = @import("joint.zig").JointShape;
pub const Joints = @import("joint.zig").Joints;
pub const Crust = growths.Crust;
pub const Crumbs = growths.Crumbs;
pub const Moss = growths.Moss;
pub const Color = surfaces.Color;
pub const Surface = surfaces.Surface;
pub const Images = surfaces.Images;
pub const images = surfaces.images;
pub const png = surfaces.png;
pub const png16 = surfaces.png16;
/// Vectors, and noise in space for a mesh whose images are its own and do not tile.
pub const space = @import("space.zig");
/// A mesh from code to wear materials.
pub const Mesh = meshes.Mesh;
pub const Boulder = meshes.Boulder;
/// Parts of machines for it: turned bodies, plates, bolts.
pub const machine = @import("machine.zig");
pub const Pile = @import("pile.zig").Pile;
pub const Body = @import("pile.zig").Body;
pub const Fall = @import("pile.zig").Fall;
pub const Solid = @import("pile.zig").Solid;
pub const unrolled = @import("pile.zig").unrolled;
pub const Follow = meshes.Follow;
pub const rigged = @import("baked").rigged;
/// A clear coat, fuzz, light under the surface or of its own: what lies on a material besides its textures.
pub const Finish = baked.Finish;

/// Makes the material of `recipe`, `texels` a side, and writes it into `dir`: color.png, normal.png, roughness.png and
/// height.png, metal.png and finish.png where it has some, and material.json, a `baked.Made`.
pub fn write(arena: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, comptime recipe: type, texels: usize) !void {
    var about: baked.Made = .{ .size = recipe.size, .finish = if (@hasDecl(recipe, "finish")) recipe.finish else .{}, .lying = @hasDecl(recipe, "lying") and recipe.lying };
    if (!about.finish.valid()) return error.InvalidFinish;
    const m: Maker = .{ .gpa = arena, .side = texels, .size = recipe.size };
    const surface = try recipe.make(m);
    const made = try images(m, surface);
    about.relief = made.relief;
    about.shaped = surface.shaped;
    try dir.writeFile(io, .{ .sub_path = "height.png", .data = try png16(arena, made.height) });
    inline for (.{ "color", "normal", "roughness", "metal", "finish" }) |name| {
        if (@as(?[]u8, @field(made, name))) |image| try dir.writeFile(io, .{ .sub_path = name ++ ".png", .data = try png(arena, image) });
    }
    try dir.writeFile(io, .{ .sub_path = "material.json", .data = try std.json.Stringify.valueAlloc(arena, about, .{}) });
}

pub const smooth = space.smooth;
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
        return .{ .gpa = t.arena.allocator(), .side = side, .size = size };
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

test {
    _ = space;
    _ = @import("pile.zig");
    _ = machine;
}

test "every pattern repeats with the tile, whatever its shape and theirs" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(128, .{ 0.8, 1.6 });
    const n = try m.noise(.{ .size = .{ 0.1, 0.37 }, .seed = 3, .octaves = 3 });
    try expectTiles(n, 128);
    const by: Bend = .{ .x = try m.scale(n, 0.05), .y = try m.scale(n, -0.03) };
    try expectTiles(try m.bend(n, by), 128);
    try expectTiles(try m.blur(n, 0.03), 128);
    try expectTiles(try m.openness(n, 0.1), 128);
    // Pieces that go into the tile, and some that do not.
    for ([_][2]f32{ .{ 0.2, 0.2 }, .{ 0.17, 0.13 }, .{ 0.31, 0.09 } }) |size| {
        try expectTiles((try m.cells(.{ .size = size, .seed = 4, .bend = by })).inside, 128);
        for ([_]f32{ 0.5, 0.4, -0.3 }) |shift| try expectTiles((try m.tiles(.{ .size = size, .shift = shift, .seed = 4, .bend = by })).edge, 128);
        try expectTiles((try m.tiles(.{ .size = size, .lay = .herringbone, .seed = 4, .bend = by })).edge, 128);
        try expectTiles((try m.tiles(.{ .size = size, .lay = .hexagons, .seed = 4 })).edge, 128);
        const spread = try m.patches(.{ .density = 40, .size = size, .corners = 0.5, .seed = 4, .bend = by });
        for (spread.inside) |*v| v.* = @max(v.*, 0);
        try expectTiles(spread.inside, 128);
        try expectTiles((try m.weave(.{ .size = .{ 0.5 * size[0], 0.5 * size[1] }, .over = 3, .under = 2, .seed = 4 })).crest, 128);
    }
}

test "rock is one block between its joints, and an edge of the tile is none" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(256, .{ 2, 2 });
    const n = try m.noise(.{ .size = .{ 0.5, 0.5 }, .seed = 3 });
    const j = try m.joints(.{ .size = .{ 0.7, 0.5 }, .seed = 5, .lean = 0.5, .bend = .{ .x = try m.scale(n, 0.02), .y = try m.scale(n, -0.02) } });
    var blocks: std.AutoHashMap(u32, void) = .init(t.arena.allocator());
    for (0..256) |y| for (0..256) |x| {
        const i = y * 256 + x;
        try blocks.put(@bitCast(j.id[i]), {});
        for ([_]usize{ y * 256 + (x + 1) % 256, (y + 1) % 256 * 256 + x }) |next| {
            if (j.id[i] != j.id[next]) try std.testing.expect(@min(j.edge[i], j.edge[next]) < 2.0 / 256.0) else try std.testing.expect(@abs(j.out[i] - j.out[next]) < 0.02);
        }
    };
    try std.testing.expect(blocks.count() > 40 and blocks.count() < 200);
}

test "noise has mean 0 and spread 1, the same for a seed and another for another, and at any size of image" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(256, .{ 1, 1 });
    const n: Noise = .{ .size = .{ 0.1, 0.1 }, .seed = 1, .octaves = 4, .gain = 0.7 };
    const a = try m.noise(n);
    var sum: f64 = 0;
    var squares: f64 = 0;
    for (a) |v| {
        sum += v;
        squares += v * v;
    }
    try std.testing.expectApproxEqAbs(0, sum / 65536, 1e-3);
    try std.testing.expectApproxEqAbs(1, squares / 65536, 1e-3);
    try std.testing.expectEqualSlices(f32, a, try m.noise(n));
    var other = n;
    other.seed = 2;
    const b = try m.noise(other);
    try std.testing.expect(!std.mem.eql(f32, a, b));
    // Nowhere are all noises 0 at once.
    var both: usize = 0;
    for (a, b) |x, y| both += @intFromBool(@abs(x) < 0.02 and @abs(y) < 0.02);
    try std.testing.expect(both < 65536 / 500);
    // Four texels to one of a smaller image: what is left of them there is their mean.
    const small = try t.maker(32, .{ 1, 1 }).noise(n);
    var off: f32 = 0;
    for (small, 0..) |v, i| {
        var mean: f32 = 0;
        for (0..64) |k| mean += a[(i / 32 * 8 + k / 8) * 256 + i % 32 * 8 + k % 8] / 64;
        off += (v - mean) * (v - mean) / 1024;
    }
    try std.testing.expect(@sqrt(off) < 0.25);
    // Too fine to be seen at all.
    for (try t.maker(8, .{ 1, 1 }).noise(n)) |v| try std.testing.expectEqual(0, v);
}

test "a weave's threads arch over all they cover" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    // Over two and under two: along a thread across, one arch over two others.
    const m = t.maker(64, .{ 1, 1 });
    const w = try m.weave(.{ .size = .{ 0.25, 0.25 }, .over = 2, .under = 2, .seed = 1 });
    var x: usize = 0;
    while (!(w.down[8 * 64 + x] == 1 and w.down[8 * 64 + (x + 1) % 64] == 0)) x += 1;
    try std.testing.expect(w.crest[8 * 64 + (x + 16) % 64] > w.crest[8 * 64 + (x + 8) % 64]);
    try std.testing.expectApproxEqAbs(w.crest[8 * 64 + (x + 9) % 64], w.crest[8 * 64 + (x + 24) % 64], 0.02);
}

test "a layer keeps the metal, the holes and the finish of either" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(2, .{ 1, 1 });
    var parts: [2]Surface = undefined;
    for (&parts) |*p| {
        p.* = try m.surface();
        @memset(p.height, 0);
        @memset(p.roughness, 0.5);
        @memset(p.color, @splat(0.5));
    }
    parts[1].opacity = try m.field();
    parts[1].finish = try m.field();
    @memset(parts[1].opacity.?, 0);
    @memset(parts[1].finish.?, 0);
    var mask = [_]f32{ 0, 0.25, 1, 2 };
    const out = try m.layer(parts[0], parts[1], &mask);
    try std.testing.expectEqualSlices(f32, &.{ 1, 0.75, 0, 0 }, out.opacity.?);
    try std.testing.expectEqualSlices(f32, &.{ 1, 0.75, 0, 0 }, out.finish.?);
    try std.testing.expectEqual(null, out.metal);
}

test "a tube closes on itself to the bit" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    var mesh: Mesh = .{ .gpa = t.arena.allocator() };
    try mesh.tube("bark", &.{ .{ 0.3, 0, 0.1 }, .{ 0.4, 1, 0 }, .{ 0.2, 2, 0.3 } }, &.{ 0.3, 0.2, 0.1 }, 7, 1);
    for (0..3) |row| try std.testing.expectEqual(mesh.positions.items[row * 8], mesh.positions.items[row * 8 + 7]);
}

test "a boulder is closed, faces outwards and shows no seam" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var random: std.Random.DefaultPrng = .init(1);
    var m: Mesh = .{ .gpa = arena.allocator() };
    try m.boulder("rock", .init(random.random(), .{ 1.2, 0.85, 1 }), 12, .{ 1, 1 });
    // An edge between two triangles is walked once each way, the seams between its six sides too.
    var edges: std.AutoHashMapUnmanaged([2][3]i32, i32) = .empty;
    for (m.parts.items[0].triangles.items) |t| {
        const a: space.V = m.positions.items[t[0]];
        const b: space.V = m.positions.items[t[1]];
        const c: space.V = m.positions.items[t[2]];
        try std.testing.expect(space.dot(space.cross(b - a, c - a), a + b + c) > 0);
        for (0..3) |k| {
            var e: [2][3]i32 = undefined;
            for ([_]u32{ t[k], t[(k + 1) % 3] }, &e) |i, *q| for (q, m.positions.items[i]) |*x, y| {
                x.* = @intFromFloat(@round(y * 1e4));
            };
            const ahead = std.mem.lessThan(i32, &e[0], &e[1]);
            if (!ahead) std.mem.swap([3]i32, &e[0], &e[1]);
            const entry = try edges.getOrPutValue(arena.allocator(), e, 0);
            entry.value_ptr.* += if (ahead) 1 else -1;
        }
    }
    var it = edges.valueIterator();
    while (it.next()) |n| try std.testing.expectEqual(0, n.*);
    for (m.positions.items, m.uvs.items, 0..) |a, u, i| for (m.positions.items[0..i], m.uvs.items[0..i]) |b, v| {
        if (space.length(@as(space.V, a) - b) < 1e-5) for (u, v) |x, y| try std.testing.expectApproxEqAbs(x, y, 1e-3);
    };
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

test "a rank covers the share asked for" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(64, .{ 1, 1 });
    var over: usize = 0;
    for (try m.ranked(try m.noise(.{ .size = .{ 0.3, 0.3 }, .seed = 1 }))) |v| over += @intFromBool(v >= 0.7);
    try std.testing.expectApproxEqAbs(0.3 * 4096.0, @as(f32, @floatFromInt(over)), 1);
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

test "a patch covers its ellipse, a larger lies whole on a smaller, and none settles where it has no chance" {
    var t: Try = .{ .arena = .init(std.testing.allocator) };
    defer t.arena.deinit();
    const m = t.maker(256, .{ 1, 1 });
    // Two, of 0.75 and 0.25 of that size.
    const two = try m.patches(.{ .density = 2, .size = .{ 0.8, 0.6 }, .smallest = 0, .over = 1, .seed = 3 });
    const large = std.mem.max(f32, two.half);
    try std.testing.expectApproxEqAbs(0.225, large, 1e-5);
    var texels: f32 = 0;
    for (two.half) |v| texels += @floatFromInt(@intFromBool(v == large));
    try std.testing.expectApproxEqRel(std.math.pi * 0.3 * 0.225, texels / 65536, 0.01);
    const never = try m.field();
    @memset(never, 0);
    var fell: struct {
        pub fn draw(_: *@This(), _: Spot) void {
            unreachable;
        }
    } = .{};
    m.scatter(.{ .density = 50, .size = .{ 0.2, 0.2 }, .where = never, .seed = 3 }, &fell);
    try std.testing.expect(std.mem.max(f32, (try m.patches(.{ .density = 50, .size = .{ 0.2, 0.2 }, .where = never, .seed = 3 })).inside) < 0);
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
    const out = try images(m, .{ .height = h, .color = c, .roughness = r });
    const middle = out.normal[(32 * 64 + 32) * 4 ..][0..4].*;
    try std.testing.expectEqual([4]u8{ 128, 37, 218, 255 }, middle);
    try std.testing.expectEqual(188, out.color[0]);
    h[5] = std.math.nan(f32);
    try std.testing.expectError(error.NotANumber, images(m, .{ .height = h, .color = c, .roughness = r }));
}
