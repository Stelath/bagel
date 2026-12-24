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
    /// Whether it closes on itself, and whether its ends come to a point: relief must leave neither open.
    round: bool = true,
    pointed: bool = false,
    /// The point and the normal at `u` across and `v` up, both 0 to 1.
    at: *const fn (u: f32, v: f32) [2]V,
};

/// As near half a metre as lets whole tiles close round it.
const radius = @max(1, @round(std.math.tau * 0.5 / @as(f32, recipe.size[0]))) * @as(f32, recipe.size[0]) / std.math.tau;

const shapes = [_]Shape{
    .{ .name = "trunk", .size = .{ std.math.tau * radius, 3 }, .at = trunk },
    .{ .name = "smooth_trunk", .size = .{ std.math.tau * radius, 3 }, .relief = false, .at = trunk },
    .{ .name = "ball", .size = .{ std.math.tau * radius, std.math.pi * radius }, .pointed = true, .at = ball },
    .{ .name = "smooth_ball", .size = .{ std.math.tau * radius, std.math.pi * radius }, .relief = false, .at = ball },
    .{ .name = "panel", .size = .{ 2, 2 }, .round = false, .at = panel },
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
    const m: material.Maker = .{ .gpa = arena, .side = side, .size = recipe.size };
    // Steps finer than the triangles would stand out as single dark ones, turned from the sun.
    const height = try m.blur((try recipe.make(m)).height, spacing);
    var mean: f64 = 0;
    for (height) |h| mean += h / @as(f64, side * side);
    for (shapes) |s| try write(arena, init.io, dir, s, m, height, @floatCast(mean));
}

fn write(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, s: Shape, m: material.Maker, height: material.Field, mean: f32) !void {
    const across: u32 = @intFromFloat(@ceil(s.size[0] / spacing));
    const up: u32 = @intFromFloat(@ceil(s.size[1] / spacing));
    var mesh: material.Mesh = .{ .gpa = gpa };
    for (0..up + 1) |y| for (0..across + 1) |x| {
        const u = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(across));
        const v = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(up));
        const at = if (s.round) material.Mesh.around(x, across) / std.math.tau else u;
        const point, const normal = s.at(at, v);
        // Down the image is down the shape.
        const uv = [2]f32{ u * s.size[0] / recipe.size[0], -v * s.size[1] / recipe.size[1] };
        const high = if (!s.relief) 0 else (m.sample(height, .{ at * s.size[0] / recipe.size[0], uv[1] }) - mean) * if (s.pointed) material.smooth(0, 0.03, @min(v, 1 - v)) else 1;
        _ = try mesh.vertex(point + normal * @as(V, @splat(high)), normal, uv);
    };
    for (0..up) |y| for (0..across) |x| try mesh.cell("shown", 0, across, @intCast(x), @intCast(y));
    try mesh.write(io, dir, s.name, &.{});
}
