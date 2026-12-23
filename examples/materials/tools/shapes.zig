//! `shapes <output folder>`: writes what a material is shown on as glTF: a trunk, a ball and an upright panel, their
//! surfaces raised and sunk by the material's own height, and the trunk and the ball again without. The normals stay those of the
//! smooth shape, for the normal map has the relief's.

const std = @import("std");
const material = @import("material");
const recipe = @import("recipe");
const V = @Vector(3, f32);

/// Metres between vertices: the ridges of bark are in the shape, its flakes in the normal map alone.
const spacing = 0.006;
const side = 1024;

const Shape = struct {
    name: []const u8,
    /// Metres along the surface, across and up; whole tiles where it closes on itself.
    size: [2]f32,
    relief: bool = true,
    /// The point and the normal at `u` across and `v` up, both 0 to 1.
    at: *const fn (u: f32, v: f32) [2]V,
};

/// As near half a metre as lets whole tiles close round it.
const radius = @max(1, @round(std.math.tau * 0.5 / @as(f32, recipe.size[0]))) * @as(f32, recipe.size[0]) / std.math.tau;

const shapes = [_]Shape{
    .{ .name = "trunk", .size = .{ std.math.tau * radius, 3 }, .at = trunk },
    .{ .name = "smooth_trunk", .size = .{ std.math.tau * radius, 3 }, .relief = false, .at = trunk },
    .{ .name = "ball", .size = .{ std.math.tau * radius, std.math.pi * radius }, .at = ball },
    .{ .name = "smooth_ball", .size = .{ std.math.tau * radius, std.math.pi * radius }, .relief = false, .at = ball },
    .{ .name = "panel", .size = .{ 2, 2 }, .at = panel },
};

fn trunk(u: f32, v: f32) [2]V {
    const turn = std.math.tau * u;
    const n: V = .{ @sin(turn), 0, @cos(turn) };
    return .{ n * @as(V, @splat(radius)) + V{ 0, 3 * v, 0 }, n };
}

fn ball(u: f32, v: f32) [2]V {
    const turn = std.math.tau * u;
    const up = std.math.pi * (v - 0.5);
    const n: V = .{ @sin(turn) * @cos(up), @sin(up), @cos(turn) * @cos(up) };
    return .{ n * @as(V, @splat(radius)) + V{ 0, radius, 0 }, n };
}

fn panel(u: f32, v: f32) [2]V {
    return .{ .{ 2 * u - 1, 2 * v, 0 }, .{ 0, 0, 1 } };
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer dir.close(init.io);
    const m: material.Maker = .init(arena, side, recipe.size);
    // Steps finer than the triangles would stand out as single dark ones, turned from the sun.
    const height = try m.blur((try recipe.make(m)).height, spacing);
    var mean: f64 = 0;
    for (height) |h| mean += h / @as(f64, side * side);
    for (shapes) |s| try write(arena, init.io, dir, s, height, @floatCast(mean));
}

fn write(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, s: Shape, height: []const f32, mean: f32) !void {
    const across: u32 = @intFromFloat(@ceil(s.size[0] / spacing));
    const up: u32 = @intFromFloat(@ceil(s.size[1] / spacing));
    const count = (across + 1) * (up + 1);
    const positions = try gpa.alloc([3]f32, count);
    const normals = try gpa.alloc([3]f32, count);
    const uvs = try gpa.alloc([2]f32, count);
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for (0..up + 1) |y| for (0..across + 1) |x| {
        const i = y * (across + 1) + x;
        const u = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(across));
        const v = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(up));
        const point, const normal = s.at(u, v);
        // Down the image is down the shape.
        uvs[i] = .{ u * s.size[0] / recipe.size[0], -v * s.size[1] / recipe.size[1] };
        const p = if (s.relief) point + normal * @as(V, @splat(sample(height, uvs[i]) - mean)) else point;
        positions[i] = p;
        normals[i] = normal;
        lo = @min(lo, p);
        hi = @max(hi, p);
    };
    const triangles = try gpa.alloc([3]u32, across * up * 2);
    for (0..up) |y| for (0..across) |x| {
        const a: u32 = @intCast(y * (across + 1) + x);
        triangles[(y * across + x) * 2 ..][0..2].* = .{ .{ a, a + 1, a + across + 2 }, .{ a, a + across + 2, a + across + 1 } };
    };
    const parts = [_][]const u8{ std.mem.sliceAsBytes(positions), std.mem.sliceAsBytes(normals), std.mem.sliceAsBytes(uvs), std.mem.sliceAsBytes(triangles) };
    try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "{s}.bin", .{s.name}), .data = try std.mem.concat(gpa, u8, &parts) });
    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset": {{"version": "2.0"}}, "scene": 0, "scenes": [{{"nodes": [0]}}], "nodes": [{{"mesh": 0}}],
        \\ "meshes": [{{"primitives": [{{"attributes": {{"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}}, "indices": 3, "material": 0}}]}}],
        \\ "materials": [{{"name": "shown"}}],
        \\ "buffers": [{{"uri": "{s}.bin", "byteLength": {d}}}],
        \\ "bufferViews": [{{"buffer": 0, "byteOffset": 0, "byteLength": {d}}}, {{"buffer": 0, "byteOffset": {d}, "byteLength": {d}}},
        \\                 {{"buffer": 0, "byteOffset": {d}, "byteLength": {d}}}, {{"buffer": 0, "byteOffset": {d}, "byteLength": {d}}}],
        \\ "accessors": [{{"bufferView": 0, "componentType": 5126, "count": {d}, "type": "VEC3", "min": [{d}, {d}, {d}], "max": [{d}, {d}, {d}]}},
        \\               {{"bufferView": 1, "componentType": 5126, "count": {d}, "type": "VEC3"}},
        \\               {{"bufferView": 2, "componentType": 5126, "count": {d}, "type": "VEC2"}},
        \\               {{"bufferView": 3, "componentType": 5125, "count": {d}, "type": "SCALAR"}}]}}
    , .{
        s.name,            count * 32 + triangles.len * 12, count * 12, count * 12, count * 12, count * 24, count * 8, count * 32, triangles.len * 12,
        count,             lo[0],                           lo[1],      lo[2],      hi[0],      hi[1],      hi[2],     count,      count,
        triangles.len * 3,
    });
    try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "{s}.gltf", .{s.name}), .data = json });
}

fn sample(f: []const f32, uv: [2]f32) f32 {
    const x = @mod(uv[0], 1) * side - 0.5;
    const y = @mod(uv[1], 1) * side - 0.5;
    const tx = x - @floor(x);
    const ty = y - @floor(y);
    const x0: usize = @intFromFloat(@mod(@floor(x), side));
    const y0: usize = @intFromFloat(@mod(@floor(y), side));
    const x1 = (x0 + 1) % side;
    const y1 = (y0 + 1) % side;
    return (f[y0 * side + x0] * (1 - tx) + f[y0 * side + x1] * tx) * (1 - ty) + (f[y1 * side + x0] * (1 - tx) + f[y1 * side + x1] * tx) * ty;
}
