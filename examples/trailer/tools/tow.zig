const std = @import("std");
const material = @import("material");
const machine = material.machine;
const space = material.space;
const V = space.V;
const splat = space.splat;
const smooth = space.smooth;
const Mesh = material.Mesh;

const red = "tube_red";
const snowed = "tube_red_snowed";
const webbing = "black_webbing";

const middle: V = .{ 0, 0.118, -0.55 };
const half = [2]f32{ 0.345, 0.485 };
const thick = 0.115;
const straps = [_]f32{ 0.5 * std.math.pi, 0.30, std.math.pi - 0.30, -0.75, std.math.pi + 0.75 };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer dir.close(init.io);
    var ring: Mesh = .{ .gpa = arena };
    try tube(&ring);
    try ring.write(init.io, dir, "tube", &.{});
    var grip: Mesh = .{ .gpa = arena };
    try bar(&grip);
    try grip.write(init.io, dir, "bar", &.{});
}

fn skin(a: f32, u: f32, out: f32) V {
    const way: V = .{ @cos(a), 0, -@sin(a) };
    const inside = @exp(-(u - std.math.pi) * (u - std.math.pi));
    var high: f32 = thick + out;
    for ([_]f32{ 23, 37, 51, 64, 83, 97 }, [_]f32{ 0.4, 2.1, 5.3, 1.2, 3.9, 0.9 }, [_]f32{ 1.1, 0.7, 1.0, 0.8, 0.9, 0.6 }) |turns, from, by| high += 0.0016 * by * (0.25 + 1.6 * inside) * @cos(turns * a + from + 0.8 * @sin(2 * u));
    for (straps) |s| {
        const off = (a - s) * 0.45;
        high -= 0.010 * @exp(-off * off / 0.0016);
    }
    high -= 0.006 * @exp(-(u - 2.2) * (u - 2.2) / 0.0036);
    const nose = std.math.pow(f32, @max(@sin(a), 0), 3);
    return middle + way * (V{ half[0], 0, half[1] } + splat(@cos(u) * high)) + V{ 0, @sin(u) * high * 0.96 + 0.07 * nose, 0 };
}

fn cover(m: *Mesh, name: []const u8, along: [2]f32, around: [2]f32, out: f32, cells: [2]u32, tile: f32) !void {
    const first: u32 = @intCast(m.positions.items.len);
    for (0..cells[1] + 1) |y| for (0..cells[0] + 1) |x| {
        const a = std.math.lerp(along[0], along[1], @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(cells[0])));
        const u = std.math.lerp(around[0], around[1], @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(cells[1])));
        const e = 0.002;
        const n = space.cross(skin(a + e, u, out) - skin(a - e, u, out), skin(a, u + 0.02, out) - skin(a, u - 0.02, out));
        _ = try m.vertex(skin(a, u, out), n, .{ 0.42 * a / tile, thick * u / tile });
    };
    for (0..cells[1]) |y| for (0..cells[0]) |x| try m.cell(name, first, cells[0], @intCast(x), @intCast(y));
}

fn cord(m: *Mesh, points: []const V, r: f32) !void {
    var line: [48]V = undefined;
    machine.curve(points, &line);
    const radii: [line.len]f32 = @splat(r);
    try m.tube(webbing, &line, &radii, 10, 10);
}

fn tube(m: *Mesh) !void {
    const front = [2]f32{ 0.95, std.math.pi - 0.95 };
    try cover(m, snowed, front, .{ 0, std.math.tau }, 0, .{ 180, 56 }, 0.6);
    try cover(m, red, .{ front[1], front[0] + std.math.tau }, .{ 0, std.math.tau }, 0, .{ 460, 56 }, 0.6);
    for (straps) |s| try cover(m, webbing, .{ s - 0.045, s + 0.045 }, .{ -0.5, 3.0 }, 0.0025, .{ 8, 40 }, 0.1);
    var seam: [181]V = undefined;
    for (&seam, 0..) |*p, i| p.* = skin(std.math.degreesToRadians(@as(f32, @floatFromInt(2 * i))), -0.15, 0.002);
    const round: [seam.len]f32 = @splat(0.0042);
    try m.tube(webbing, &seam, &round, 10, 10);
    for ([_]f32{ 0.62, std.math.pi - 0.62 }) |a| {
        for ([_]f32{ -0.17, 0.17 }) |by| try cover(m, "slate_panel", .{ a + by - 0.055, a + by + 0.055 }, .{ 0.25, 0.95 }, 0.0030, .{ 8, 14 }, 0.4);
        try cord(m, &.{ skin(a - 0.17, 0.75, 0.004), skin(a - 0.17, 0.40, 0.010), skin(a - 0.10, 0.20, 0.045), skin(a, 0.15, 0.055), skin(a + 0.10, 0.20, 0.045), skin(a + 0.17, 0.40, 0.010), skin(a + 0.17, 0.75, 0.004) }, 0.0065);
    }
    const first: u32 = @intCast(m.positions.items.len);
    for (0..13) |y| for (0..73) |x| {
        const q = 0.02 + 0.98 * @as(f32, @floatFromInt(y)) / 12;
        const t = Mesh.around(x, 72);
        const p: V = .{ half[0] * q * @cos(t), -0.033 + 0.05 * q * q * q * q, half[1] * q * @sin(t) };
        _ = try m.vertex(middle + p, .{ -0.2 * q * q * q * @cos(t), 1, -0.2 * q * q * q * @sin(t) }, .{ p[0] / 0.1, p[2] / 0.1 });
    };
    for (0..12) |y| for (0..72) |x| try m.cell(webbing, first, 72, @intCast(x), @intCast(y));
}

fn bar(m: *Mesh) !void {
    const left: V = .{ -0.13, 0.036, -0.015 };
    const right: V = .{ 0.13, -0.036, 0.015 };
    const way = space.unit(right - left);
    const ahead: V = .{ 0, -0.06, -1 };
    const ring = ahead * splat(0.075) + V{ 0.01, -0.01, 0 };
    var line: [41]V = undefined;
    var radii: [line.len]f32 = undefined;
    for (&line, &radii, 0..) |*p, *r, i| {
        const x = 0.255 * (@as(f32, @floatFromInt(i)) / 20 - 1);
        p.* = way * splat(x) + ahead * splat(0.035 * smooth(0.22, 0.255, @abs(x)) - 0.10 * x * x);
        r.* = 0.0135 + 0.003 * smooth(0.185, 0.205, @abs(x)) - 0.007 * smooth(0.235, 0.255, @abs(x));
    }
    try m.tube("bar_carbon", &line, &radii, 24, 2.5);
    for ([_]f32{ -1, 1 }) |side| try cord(m, &.{ way * splat(side * 0.253) + ahead * splat(0.032), way * splat(side * 0.12) + ahead * splat(0.058), ring }, 0.0026);
    const far = ring + ahead * splat(0.35);
    for ([_]V{ ring, ring + ahead * splat(0.07), far }, [_]f32{ 0.010, 0.012, 0.011 }) |at, size| {
        var knot: [40]V = undefined;
        for (&knot, 0..) |*p, i| {
            const q = Mesh.around(i, 39);
            p.* = at + V{ size * @cos(q) * (1 + 0.3 * @cos(3 * q)), size * @sin(q), 0.7 * size * @sin(3 * q) };
        }
        const same: [knot.len]f32 = @splat(0.0028);
        try m.tube(webbing, &knot, &same, 8, 10);
    }
    for ([_]f32{ -1, 1 }) |side| try cord(m, &.{ ring + V{ 0.004 * side, 0, 0 }, ring + ahead * splat(0.10) + V{ 0.007 * side, 0, 0 }, ring + ahead * splat(0.20) }, 0.0026);
    try cord(m, &.{ ring + ahead * splat(0.18), far }, 0.0062);
    try cord(m, &.{ ring, ring + V{ 0.03, -0.05, 0.02 }, ring + V{ 0.045, -0.12, 0.05 } }, 0.0024);
}
