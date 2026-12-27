//! Builds a mesh of several materials out of points, tubes, leaves, turned shapes and boulders, and writes it as glTF for
//! `MeshSource`. `MeshSource.materials` gives each of its materials textures by name.

const std = @import("std");
const space = @import("space.zig");
const splat = space.splat;
const dot = space.dot;
const cross = space.cross;
const length = space.length;
const unit = space.unit;

/// Metres; y is up.
pub const V = space.V;

/// What a vertex goes with when the mesh is bent as the game runs (src/render/bend.zig): up to four moves, and their shares of it.
pub const Follow = struct {
    at: [4]u16 = @splat(0),
    share: [4]f32 = .{ 1, 0, 0, 0 },

    pub fn whole(move: usize) Follow {
        return .{ .at = .{ @intCast(move), 0, 0, 0 } };
    }
    /// The middle of `them`; past four moves the least are left out.
    pub fn mean(them: []const Follow) Follow {
        var at: [16]u16 = undefined;
        var share: [16]f32 = undefined;
        var n: usize = 0;
        for (them) |f| for (f.at, f.share) |a, s| {
            if (s == 0) continue;
            const k = std.mem.indexOfScalar(u16, at[0..n], a) orelse new: {
                at[n] = a;
                share[n] = 0;
                n += 1;
                break :new n - 1;
            };
            share[k] += s;
        };
        var out: Follow = .{ .share = @splat(0) };
        var sum: f32 = 0;
        for (&out.at, &out.share, 0..) |*a, *s, k| if (k < n) {
            const most = std.mem.indexOfMax(f32, share[0..n]);
            a.* = at[most];
            s.* = share[most];
            sum += s.*;
            share[most] = -1;
        };
        for (&out.share) |*s| s.* /= sum;
        return out;
    }
};

test "halfway between vertices is halfway between what they go with" {
    const mid = Follow.mean(&.{ .whole(7), .whole(9) });
    const quarter = Follow.mean(&.{ mid, .whole(7) });
    try std.testing.expectEqual([2]u16{ 7, 9 }, quarter.at[0..2].*);
    try std.testing.expectEqual([4]f32{ 0.75, 0.25, 0, 0 }, quarter.share);
}

pub const Mesh = struct {
    gpa: std.mem.Allocator,
    positions: std.ArrayList([3]f32) = .empty,
    normals: std.ArrayList([3]f32) = .empty,
    uvs: std.ArrayList([2]f32) = .empty,
    parts: std.ArrayList(Part) = .empty,
    /// What the vertices made next go with: of all of them or of none.
    follow: ?Follow = null,
    follows: std.ArrayList(Follow) = .empty,

    const Part = struct { material: []const u8, triangles: std.ArrayList([3]u32) = .empty };

    /// Radians to corner `k` of `sides` round a thing. The last is the first again to the bit: a hair's breadth between
    /// them, and the bake takes the seam for two open edges, which draw apart with distance.
    pub fn around(k: usize, sides: usize) f32 {
        return std.math.tau * @as(f32, @floatFromInt(k % sides)) / @as(f32, @floatFromInt(sides));
    }

    pub fn vertex(m: *Mesh, p: V, n: V, uv: [2]f32) !u32 {
        try m.positions.append(m.gpa, p);
        try m.normals.append(m.gpa, unit(n));
        try m.uvs.append(m.gpa, uv);
        if (m.follow) |f| try m.follows.append(m.gpa, f);
        return @intCast(m.positions.items.len - 1);
    }

    pub fn triangle(m: *Mesh, material: []const u8, t: [3]u32) !void {
        for (m.parts.items) |*p| if (std.mem.eql(u8, p.material, material)) return p.triangles.append(m.gpa, t);
        try m.parts.append(m.gpa, .{ .material = material });
        try m.parts.items[m.parts.items.len - 1].triangles.append(m.gpa, t);
    }

    /// Two triangles of a grid whose rows are `across` + 1 vertices, the first at `first`.
    pub fn cell(m: *Mesh, material: []const u8, first: u32, across: u32, x: u32, y: u32) !void {
        const a = first + y * (across + 1) + x;
        try m.triangle(material, .{ a, a + 1, a + across + 2 });
        try m.triangle(material, .{ a, a + across + 2, a + across + 1 });
    }

    /// A tube along `points`, `radii` thick, of `sides` sides. The image runs along it, `scale` tiles a metre, once round.
    pub fn tube(m: *Mesh, material: []const u8, points: []const V, radii: []const f32, sides: u32, scale: f32) !void {
        const first: u32 = @intCast(m.positions.items.len);
        var along: f32 = 0;
        var side = unit(cross(points[1] - points[0], if (@abs(unit(points[1] - points[0])[1]) > 0.9) V{ 1, 0, 0 } else V{ 0, 1, 0 }));
        for (points, radii, 0..) |p, r, i| {
            const way = unit(points[@min(i + 1, points.len - 1)] - points[i -| 1]);
            if (i > 0) along += @sqrt(dot(p - points[i - 1], p - points[i - 1]));
            side = unit(side - way * splat(dot(side, way)));
            const up = cross(way, side);
            for (0..sides + 1) |k| {
                const u = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(sides));
                const n = side * splat(@cos(around(k, sides))) + up * splat(@sin(around(k, sides)));
                _ = try m.vertex(p + n * splat(r), n, .{ u, -along * scale });
            }
        }
        for (0..points.len - 1) |y| for (0..sides) |x| try m.cell(material, first, sides, @intCast(x), @intCast(y));
    }

    /// A leaf or a card: `size` wide and long from `at` along `way`, facing `face`, its tip bent down by `droop` and its
    /// sides up by `fold`, both shares of its length, with the part `uv` (left, top, right, bottom) of the image on it.
    pub fn leaf(m: *Mesh, material: []const u8, at: V, way: V, face: V, size: [2]f32, droop: f32, fold: f32, uv: [4]f32, rows: u32, columns: u32) !void {
        try m.shaped(material, at, way, face, size, droop, fold, uv, rows, columns, struct {
            fn whole(_: f32, _: f32) f32 {
                return 1;
            }
        }.whole);
    }

    /// The same, cut to `outline`: how much of its half width it has at 0 to 1 along it, on its side -1 or 1. Cut out
    /// of an image instead, it would be lit as a leaf deep in a tree's crown.
    pub fn shaped(m: *Mesh, material: []const u8, at: V, way: V, face: V, size: [2]f32, droop: f32, fold: f32, uv: [4]f32, rows: u32, columns: u32, outline: fn (f32, f32) f32) !void {
        const along = unit(way);
        const across = unit(cross(along, face));
        const out = cross(across, along);
        const first: u32 = @intCast(m.positions.items.len);
        for (0..rows + 1) |y| for (0..columns + 1) |x| {
            const v = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(rows));
            const share = 2 * @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(columns)) - 1;
            const u = share * outline(v, if (share < 0) -1 else 1);
            const p = at + across * splat(0.5 * u * size[0]) + along * splat(v * size[1]) + out * splat(size[1] * (fold * u * u * @sin(std.math.pi * v) - droop * v * v));
            const n = out - across * splat(2 * 2 * fold * u * @sin(std.math.pi * v) * size[1] / size[0]) + along * splat(2 * droop * v);
            _ = try m.vertex(p, n, .{ uv[0] + (uv[2] - uv[0]) * 0.5 * (u + 1), uv[3] + (uv[1] - uv[3]) * v });
        };
        for (0..rows) |y| for (0..columns) |x| try m.cell(material, first, columns, @intCast(x), @intCast(y));
    }

    /// Turned round the y axis: `profile` is its half outline, x out and y up, from the bottom.
    pub fn lathe(m: *Mesh, material: []const u8, profile: []const [2]f32, sides: u32, repeat: [2]f32) !void {
        const first: u32 = @intCast(m.positions.items.len);
        for (profile, 0..) |p, i| {
            const a = profile[i -| 1];
            const b = profile[@min(i + 1, profile.len - 1)];
            for (0..sides + 1) |k| {
                const u = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(sides));
                const c = @cos(around(k, sides));
                const s = -@sin(around(k, sides));
                const slope = [2]f32{ b[1] - a[1], a[0] - b[0] };
                _ = try m.vertex(.{ p[0] * c, p[1], p[0] * s }, .{ slope[0] * c, slope[1], slope[0] * s }, .{ u * repeat[0], -@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(profile.len - 1)) * repeat[1] });
            }
        }
        for (0..profile.len - 1) |y| for (0..sides) |x| try m.cell(material, first, sides, @intCast(x), @intCast(y));
    }

    /// A closed stone about the origin, `cells` by `cells` cells on each of a cube's six sides, over which the image, `tile`
    /// metres large, is laid as round a ball.
    pub fn boulder(m: *Mesh, material: []const u8, shape: Boulder, cells: u32, tile: [2]f32) !void {
        const r = 0.25 * std.math.pi * @reduce(.Add, shape.half) / 3;
        for (0..6) |f| {
            const axis = f / 2;
            const e = [3]V{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } };
            const face = e[axis] * splat(if (f % 2 == 0) 1 else -1);
            // across x down = face, so triangles wind counter-clockwise seen from outside.
            const across = if (f % 2 == 0) e[(axis + 1) % 3] else e[(axis + 2) % 3];
            const down = if (f % 2 == 0) e[(axis + 2) % 3] else e[(axis + 1) % 3];
            const first: u32 = @intCast(m.positions.items.len);
            for (0..cells + 1) |y| for (0..cells + 1) |x| {
                const n: f32 = @floatFromInt(cells);
                // By angle, so that the cells at the corners are about as large as those in the middle.
                const a = 2 * @as(f32, @floatFromInt(x)) / n - 1;
                const b = 2 * @as(f32, @floatFromInt(y)) / n - 1;
                const way = face + across * splat(turned(a)) + down * splat(turned(b));
                const h = splat(1e-3);
                const slope = cross(shape.at(way + across * h) - shape.at(way - across * h), shape.at(way + down * h) - shape.at(way - down * h));
                _ = try m.vertex(shape.at(way), slope, .{ a * r / tile[0], b * r / tile[1] });
            };
            for (0..cells) |y| for (0..cells) |x| try m.cell(material, first, cells, @intCast(x), @intCast(y));
        }
    }

    fn turned(a: f32) f32 {
        // The ends exactly, so that two sides meet without a gap.
        return if (@abs(a) == 1) a else @tan(0.25 * std.math.pi * a);
    }

    /// `sheets` names the materials seen from both sides.
    pub fn write(m: Mesh, io: std.Io, dir: std.Io.Dir, name: []const u8, sheets: []const []const u8) !void {
        const a = m.gpa;
        var lo: V = splat(std.math.inf(f32));
        var hi: V = splat(-std.math.inf(f32));
        for (m.positions.items) |p| {
            lo = @min(lo, @as(V, p));
            hi = @max(hi, @as(V, p));
        }
        const count = m.positions.items.len;
        var bytes: std.ArrayList(u8) = .empty;
        try bytes.appendSlice(a, std.mem.sliceAsBytes(m.positions.items));
        try bytes.appendSlice(a, std.mem.sliceAsBytes(m.normals.items));
        try bytes.appendSlice(a, std.mem.sliceAsBytes(m.uvs.items));
        var prims: std.ArrayList(u8) = .empty;
        var materials: std.ArrayList(u8) = .empty;
        var views: std.ArrayList(u8) = .empty;
        var accessors: std.ArrayList(u8) = .empty;
        var parts: usize = 0;
        for (m.parts.items) |p| parts += @intFromBool(p.triangles.items.len > 0);
        const bent = m.follows.items.len > 0;
        std.debug.assert(!bent or m.follows.items.len == count);
        const following = if (bent) try std.fmt.allocPrint(a, ", \"JOINTS_0\": {d}, \"WEIGHTS_0\": {d}", .{ 3 + parts, 4 + parts }) else "";
        var drawn: usize = 0;
        for (m.parts.items, 0..) |p, i| {
            const comma: []const u8 = if (i == 0) "" else ", ";
            const sheet = for (sheets) |s| {
                if (std.mem.eql(u8, s, p.material)) break true;
            } else false;
            try materials.print(a, "{s}{{\"name\": \"{s}\", \"doubleSided\": {}}}", .{ comma, p.material, sheet });
            // One that nothing is made of is only named.
            if (p.triangles.items.len == 0) continue;
            defer drawn += 1;
            try prims.print(a, "{s}{{\"attributes\": {{\"POSITION\": 0, \"NORMAL\": 1, \"TEXCOORD_0\": 2{s}}}, \"indices\": {d}, \"material\": {d}}}", .{ if (drawn == 0) "" else ", ", following, 3 + drawn, i });
            try views.print(a, ", {{\"buffer\": 0, \"byteOffset\": {d}, \"byteLength\": {d}}}", .{ bytes.items.len, p.triangles.items.len * 12 });
            try accessors.print(a, ", {{\"bufferView\": {d}, \"componentType\": 5125, \"count\": {d}, \"type\": \"SCALAR\"}}", .{ 3 + drawn, p.triangles.items.len * 3 });
            try bytes.appendSlice(a, std.mem.sliceAsBytes(p.triangles.items));
        }
        if (bent) for ([_][]const u8{ "\"componentType\": 5123", "\"componentType\": 5126" }, 0..) |kind, k| {
            const from = bytes.items.len;
            for (m.follows.items) |f| try bytes.appendSlice(a, if (k == 0) std.mem.asBytes(&f.at) else std.mem.asBytes(&f.share));
            try views.print(a, ", {{\"buffer\": 0, \"byteOffset\": {d}, \"byteLength\": {d}}}", .{ from, bytes.items.len - from });
            try accessors.print(a, ", {{\"bufferView\": {d}, {s}, \"count\": {d}, \"type\": \"VEC4\"}}", .{ 3 + parts + k, kind, count });
        };
        const json = try std.fmt.allocPrint(a,
            \\{{"asset": {{"version": "2.0"}}, "scene": 0, "scenes": [{{"nodes": [0]}}], "nodes": [{{"mesh": 0}}],
            \\ "meshes": [{{"primitives": [{s}]}}], "materials": [{s}],
            \\ "buffers": [{{"uri": "{s}.bin", "byteLength": {d}}}],
            \\ "bufferViews": [{{"buffer": 0, "byteOffset": 0, "byteLength": {d}}}, {{"buffer": 0, "byteOffset": {d}, "byteLength": {d}}}, {{"buffer": 0, "byteOffset": {d}, "byteLength": {d}}}{s}],
            \\ "accessors": [{{"bufferView": 0, "componentType": 5126, "count": {d}, "type": "VEC3", "min": [{d}, {d}, {d}], "max": [{d}, {d}, {d}]}},
            \\  {{"bufferView": 1, "componentType": 5126, "count": {d}, "type": "VEC3"}}, {{"bufferView": 2, "componentType": 5126, "count": {d}, "type": "VEC2"}}{s}]}}
        , .{ prims.items, materials.items, name, bytes.items.len, count * 12, count * 12, count * 12, count * 24, count * 8, views.items, count, lo[0], lo[1], lo[2], hi[0], hi[1], hi[2], count, count, accessors.items });
        try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "{s}.bin", .{name}), .data = bytes.items });
        try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "{s}.gltf", .{name}), .data = json });
    }
};

/// The shape of a stone: an egg cut to facets by planes, which meet at rounded edges, with dents all over.
pub const Boulder = struct {
    /// Half its extents before the cuts.
    half: V,
    /// The way out of each cut and its distance from the middle.
    cuts: [12]struct { V, f32 },
    /// Depth, how many in 2 pi metres, across which way and from where.
    dents: [16]struct { f32, f32, V, f32 },

    pub fn init(r: std.Random, half: V) Boulder {
        var s: Boulder = .{ .half = half, .cuts = undefined, .dents = undefined };
        const size = @reduce(.Add, half) / 3;
        for (&s.cuts, 0..) |*c, i| {
            // The first is a flat underside.
            const n = if (i == 0) V{ 0, -1, 0 } else unit(.{ r.float(f32) * 2 - 1, r.float(f32) * 1.4 - 0.4, r.float(f32) * 2 - 1 });
            c.* = .{ n, if (i == 0) 0.53 * half[1] else s.egg(n) * (0.6 + 0.25 * r.float(f32)) };
        }
        for (&s.dents, 0..) |*d, i| {
            const k: f32 = @floatFromInt(i);
            d.* = .{ 0.025 * size / (1 + 0.5 * k), (2.5 + 1.7 * k) / size, unit(.{ r.floatNorm(f32), r.floatNorm(f32), r.floatNorm(f32) }), std.math.tau * r.float(f32) };
        }
        return s;
    }

    fn egg(s: Boulder, way: V) f32 {
        return 1 / length(way / s.half);
    }

    /// The point of its surface that lies in the direction `way` from its middle.
    pub fn at(s: Boulder, way: V) V {
        const d = unit(way);
        const soft = 0.04 * @reduce(.Add, s.half) / 3;
        const egg_at = s.egg(d);
        var far: [12]f32 = undefined;
        for (s.cuts, &far) |c, *x| {
            const by = dot(d, c[0]);
            x.* = if (by > 0.02) c[1] / by else 1e3;
        }
        // A smooth minimum of the egg and the cuts.
        const least = @min(egg_at, @reduce(.Min, @as(@Vector(12, f32), far)));
        var sum = @exp((least - egg_at) / soft);
        for (far) |x| sum += @exp((least - x) / soft);
        var near = least - soft * @log(sum);
        for (s.dents) |x| near += x[0] * @sin(x[1] * near * dot(d, x[2]) + x[3]);
        return d * splat(near);
    }
};
