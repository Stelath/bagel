//! Bricks as in Unreal's volumetric lightmaps, six faces as in Valve's ambient cube (McTaggart 2004, "Half-Life 2 / Valve
//! Source Shading").

const std = @import("std");

pub const V = @Vector(3, f32);
pub const unit = 1024;
pub const max_levels = 6;
pub const side = 5;
pub const brick_points = side * side * side;

pub const Instance = extern struct { position: [3]f32, scale: f32, rotation: [4]f32 };
pub const Lamp = extern struct { position: [3]f32, radius: f32, light: [3]f32, reach: f32, facing: [3]f32, spread: f32 };

pub const Lit = extern struct { sun: [3]f32, clouds: [2]f32, sky_light: f32 };

pub const sky_size = [2]u32{ 128, 64 };

pub fn skyWay(i: usize) V {
    const x = (@as(f32, @floatFromInt(i % sky_size[0])) + 0.5) / sky_size[0] * std.math.tau;
    const y = (@as(f32, @floatFromInt(i / sky_size[0])) + 0.5) / sky_size[1] * std.math.pi;
    return .{ @sin(y) * @cos(x), @cos(y), @sin(y) * @sin(x) };
}

pub const Scene = struct {
    lit: Lit,
    sun: [3]f32,
    leaf: [3]f32,
    sky: []align(1) const [3]f32,
    lamps: []align(1) const Lamp,
    meshes: []align(1) const u32,
    instances: []align(1) const Instance,
    names: []const u8,

    const magic = "BGLS0001".*;
    const Head = extern struct { magic: [8]u8, lit: Lit, sun: [3]f32, leaf: [3]f32, lamps: u32, instances: u32, names: u32 };

    pub fn write(s: Scene, w: *std.Io.Writer) !void {
        try w.writeAll(std.mem.asBytes(&Head{ .magic = magic, .lit = s.lit, .sun = s.sun, .leaf = s.leaf, .lamps = @intCast(s.lamps.len), .instances = @intCast(s.instances.len), .names = @intCast(s.names.len) }));
        try w.writeAll(std.mem.sliceAsBytes(s.sky));
        try w.writeAll(std.mem.sliceAsBytes(s.lamps));
        try w.writeAll(std.mem.sliceAsBytes(s.meshes));
        try w.writeAll(std.mem.sliceAsBytes(s.instances));
        try w.writeAll(s.names);
    }

    pub fn read(bytes: []const u8) error{InvalidScene}!Scene {
        if (bytes.len < @sizeOf(Head)) return error.InvalidScene;
        const h = std.mem.bytesToValue(Head, bytes[0..@sizeOf(Head)]);
        if (!std.mem.eql(u8, &h.magic, &magic)) return error.InvalidScene;
        var r: Reader = .{ .bytes = bytes[@sizeOf(Head)..] };
        return .{
            .lit = h.lit,
            .sun = h.sun,
            .leaf = h.leaf,
            .sky = r.take([3]f32, sky_size[0] * sky_size[1]) orelse return error.InvalidScene,
            .lamps = r.take(Lamp, h.lamps) orelse return error.InvalidScene,
            .meshes = r.take(u32, h.instances) orelse return error.InvalidScene,
            .instances = r.take(Instance, h.instances) orelse return error.InvalidScene,
            .names = r.take(u8, h.names) orelse return error.InvalidScene,
        };
    }
};

const Reader = struct {
    bytes: []const u8,

    fn take(r: *Reader, comptime T: type, n: u64) ?[]align(1) const T {
        if (n * @sizeOf(T) > r.bytes.len) return null;
        const size: usize = @intCast(n * @sizeOf(T));
        defer r.bytes = r.bytes[size..];
        return std.mem.bytesAsSlice(T, r.bytes[0..size]);
    }
};

pub const Level = extern struct {
    origin: [3]f32,
    spacing: f32,
    dims: [3]u32,
    first: u32,

    pub fn cell(l: Level) f32 {
        return l.spacing * (side - 1);
    }

    pub fn range(l: Level, lo: V, hi: V) ?struct { [3]u32, [3]u32 } {
        var from: [3]u32 = undefined;
        var to: [3]u32 = undefined;
        const a: [3]f32 = (lo - @as(V, l.origin)) / splat(l.cell());
        const b: [3]f32 = (hi - @as(V, l.origin)) / splat(l.cell());
        for (&from, &to, a, b, l.dims) |*x, *y, p, q, n| {
            const most: f32 = @floatFromInt(n);
            if (q < 0 or p >= most) return null;
            x.* = @intFromFloat(@max(p, 0));
            y.* = @min(n - 1, @as(u32, @intFromFloat(@min(q, most))));
        }
        return .{ from, to };
    }

    pub fn nearest(l: Level, p: V) V {
        const o: V = l.origin;
        const size = V{ @floatFromInt(l.dims[0]), @floatFromInt(l.dims[1]), @floatFromInt(l.dims[2]) } * splat(l.cell());
        return std.math.clamp(p, o, o + size * splat(0.9999));
    }

    pub fn inside(l: Level, p: V) f32 {
        var share: f32 = 1;
        inline for (0..3) |k| {
            const from = (p[k] - l.origin[k]) / l.cell();
            share = @min(share, from, @as(f32, @floatFromInt(l.dims[k])) - from);
        }
        return @max(share, 0);
    }
};

pub const Point = extern struct {
    faces: [6]u32 = @splat(solid),

    pub const solid = std.math.maxInt(u32);

    pub fn of(faces: [6]V) Point {
        var p: Point = undefined;
        for (&p.faces, faces) |*to, f| to.* = packed9995(f);
        return p;
    }
};

pub const Light = struct {
    lit: Lit,
    levels: []align(1) const Level,
    cells: []align(1) const u32,
    points: []align(1) const Point,

    const magic = "BGLL0002".*;
    const Head = extern struct { magic: [8]u8, lit: Lit, levels: u32, cells: u32, points: u32 };

    pub fn write(l: Light, w: *std.Io.Writer) !void {
        try w.writeAll(std.mem.asBytes(&Head{ .magic = magic, .lit = l.lit, .levels = @intCast(l.levels.len), .cells = @intCast(l.cells.len), .points = @intCast(l.points.len) }));
        try w.writeAll(std.mem.sliceAsBytes(l.levels));
        try w.writeAll(std.mem.sliceAsBytes(l.cells));
        try w.writeAll(std.mem.sliceAsBytes(l.points));
    }

    pub fn read(bytes: []const u8) error{InvalidLight}!Light {
        if (bytes.len < @sizeOf(Head)) return error.InvalidLight;
        const h = std.mem.bytesToValue(Head, bytes[0..@sizeOf(Head)]);
        if (!std.mem.eql(u8, &h.magic, &magic) or h.levels == 0 or h.levels > max_levels) return error.InvalidLight;
        var r: Reader = .{ .bytes = bytes[@sizeOf(Head)..] };
        const l: Light = .{
            .lit = h.lit,
            .levels = r.take(Level, h.levels) orelse return error.InvalidLight,
            .cells = r.take(u32, h.cells) orelse return error.InvalidLight,
            .points = r.take(Point, h.points) orelse return error.InvalidLight,
        };
        var cells: u64 = 0;
        for (l.levels) |v| {
            if (v.first != cells or !(v.spacing > 0) or @max(v.dims[0], v.dims[1], v.dims[2]) > 1024) return error.InvalidLight;
            cells += @as(u64, v.dims[0]) * v.dims[1] * v.dims[2];
        }
        if (cells != l.cells.len) return error.InvalidLight;
        for (l.cells) |c| if (@as(u64, c) * brick_points > l.points.len) return error.InvalidLight;
        return l;
    }

    pub fn on(l: Light, p: V, n: V) ?V {
        var sum: V = @splat(0);
        var left: f32 = 1;
        for (l.levels, 1..) |level, i| {
            var at = p + n * splat(@min(lift * level.spacing, most_lift));
            const last = i == l.levels.len;
            if (last) at = level.nearest(at);
            const share = if (last) left else level.inside(at) * left;
            if (share <= 0) continue;
            const found = l.brick(level, at, n) orelse continue;
            sum += found * splat(share);
            left -= share;
            if (left <= 0.001) break;
        }
        return if (left < 1) sum / splat(1 - left) else null;
    }

    fn brick(l: Light, level: Level, at: V, n: V) ?V {
        const q = (at - @as(V, level.origin)) / splat(level.spacing);
        var cell: [3]u32 = undefined;
        inline for (0..3) |k| cell[k] = @intFromFloat(@floor(q[k] / (side - 1)));
        const which = l.cells[level.first + (cell[2] * level.dims[1] + cell[1]) * level.dims[0] + cell[0]];
        if (which == 0) return null;
        const f = q - V{ @floatFromInt(cell[0] * 4), @floatFromInt(cell[1] * 4), @floatFromInt(cell[2] * 4) };
        const sides = [3]usize{ if (n[0] < 0) 1 else 0, if (n[1] < 0) 3 else 2, if (n[2] < 0) 5 else 4 };
        var sum: V = @splat(0);
        var total: f32 = 0;
        for (0..8) |k| {
            var i: usize = 0;
            var w: f32 = 1;
            var to: V = undefined;
            inline for (.{ 1, side, side * side }, 0..) |step, a| {
                const low = @min(@floor(f[a]), side - 2);
                const far = k >> a & 1;
                i += (@as(usize, @intFromFloat(low)) + far) * step;
                w *= if (far == 1) f[a] - low else 1 - (f[a] - low);
                to[a] = low + @as(f32, @floatFromInt(far)) - f[a];
            }
            const point = &l.points[(which - 1) * brick_points + i];
            if (point.faces[0] == Point.solid) continue;
            const over = dot(to, n) + lift;
            const before = std.math.clamp((over + 0.25) / 0.35, 0, 1);
            w = (w + 1e-4) * (0.01 + before * before * (3 - 2 * before)) / (0.3 + @max(over, 0));
            inline for (sides, 0..) |face, a| sum += splat(w * n[a] * n[a]) * unpacked9995(point.faces[face]);
            total += w;
        }
        return if (total == 0) null else sum / splat(total);
    }
};

pub const lift = 0.35;
pub const most_lift = 0.15;

pub fn packed9995(c: V) u32 {
    const most = 65408.0;
    const v = std.math.clamp(c, splat(0), splat(most));
    const m = @reduce(.Max, v);
    var e: i32 = if (m > 0) @max(-16, @as(i32, @intFromFloat(@floor(@log2(m))))) + 16 else 0;
    if (@round(m / std.math.ldexp(@as(f32, 1), e - 24)) >= 512) e += 1;
    const s = std.math.ldexp(@as(f32, 1), e - 24);
    var o: u32 = @as(u32, @intCast(e)) << 27;
    inline for (0..3) |k| o |= @as(u32, @intFromFloat(@round(v[k] / s))) << @intCast(9 * k);
    return o;
}

pub fn unpacked9995(x: u32) V {
    // Not `@exp2`, of which LLVM makes a call to C's `ldexpf`: the baker links no C library.
    const s = std.math.ldexp(@as(f32, 1), @as(i32, @intCast(x >> 27)) - 24);
    return V{ @floatFromInt(x & 511), @floatFromInt(x >> 9 & 511), @floatFromInt(x >> 18 & 511) } * splat(s);
}

fn splat(x: f32) V {
    return @splat(x);
}

fn dot(a: V, b: V) f32 {
    return @reduce(.Add, a * b);
}

test "a point keeps its light" {
    for ([_]V{ .{ 1, 2, 3 }, .{ 0, 0, 0 }, .{ 0.0011, 40, 300 }, .{ 0.02, 0.03, 0.01 }, .{ 511.9, 1, 0 } }) |c| {
        const back = unpacked9995(packed9995(c));
        inline for (0..3) |k| try std.testing.expectApproxEqAbs(c[k], back[k], @reduce(.Max, c) / 500);
    }
}
