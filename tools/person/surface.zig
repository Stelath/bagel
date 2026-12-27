//! A surface of quads with an image laid over it: made finer, and painted texel by texel where it lies in space.

const std = @import("std");
const vec = @import("material").space;
const model = @import("model.zig");
const V = vec.V;
const Region = model.Region;
const Move = @import("pose.zig").Move;
const Follow = @import("material").Follow;

pub const Surface = struct {
    points: []V,
    regions: []Region,
    /// Where each point goes from standing, if they pose (pose.zig).
    moves: []Move = &.{},
    /// The points of the model's own net that each goes with as the game runs (rig.zig).
    follows: []Follow = &.{},
    normals: []V = &.{},
    /// Of the sky over each point, the share that nothing near it shuts out (folds.zig).
    open: []f32 = &.{},
    /// The area of hairs over a square metre of it (hair.zig).
    hairs: []f32 = &.{},
    quads: []const [4]u32,
    /// From the image's top left.
    uvs: []const [4][2]f32,

    /// Every quad cut into four and the whole rounded (Catmull and Clark 1978); open edges keep their line.
    pub fn finer(s: Surface, gpa: std.mem.Allocator) !Surface {
        const Edge = struct { faces: [2]u32, count: u32, index: u32 };
        var edges: std.AutoArrayHashMapUnmanaged([2]u32, Edge) = .empty;
        const n: u32 = @intCast(s.points.len);
        const f: u32 = @intCast(s.quads.len);
        for (s.quads, 0..) |q, i| for (0..4) |k| {
            const got = try edges.getOrPut(gpa, key(q[k], q[(k + 1) % 4]));
            if (!got.found_existing) got.value_ptr.* = .{ .faces = undefined, .count = 0, .index = @intCast(got.index) };
            const e = got.value_ptr;
            if (e.count < 2) e.faces[e.count] = @intCast(i);
            e.count += 1;
        };
        const m: u32 = @intCast(edges.count());
        const points = try gpa.alloc(V, n + f + m);
        // Round each old point: the means of the faces and of the edges' middles about it, and those along an open edge.
        const about = try gpa.alloc(struct { faces: V = @splat(0), edges: V = @splat(0), open: V = @splat(0), n: f32 = 0, ends: f32 = 0 }, n);
        @memset(about, .{});
        for (s.quads, n..) |q, to| {
            points[to] = (s.points[q[0]] + s.points[q[1]] + s.points[q[2]] + s.points[q[3]]) * vec.splat(0.25);
            for (q) |i| {
                about[i].faces += points[to];
                about[i].n += 1;
            }
        }
        for (edges.keys(), edges.values(), n + f..) |ends, e, to| {
            const middle = (s.points[ends[0]] + s.points[ends[1]]) * vec.splat(0.5);
            points[to] = if (e.count == 2) (middle + (points[n + e.faces[0]] + points[n + e.faces[1]]) * vec.splat(0.5)) * vec.splat(0.5) else middle;
            for (ends) |i| {
                about[i].edges += middle;
                if (e.count != 2) {
                    about[i].open += middle;
                    about[i].ends += 1;
                }
            }
        }
        for (s.points, about, 0..) |p, a, i| {
            points[i] = if (a.n == 0 or a.ends > 2) p else if (a.ends > 0) p * vec.splat(0.5) + a.open / vec.splat(2 * a.ends) else (a.faces / vec.splat(a.n) + a.edges * vec.splat(2 / a.n) + p * vec.splat(a.n - 3)) / vec.splat(a.n);
        }
        const quads = try gpa.alloc([4]u32, s.quads.len * 4);
        const uvs = try gpa.alloc([4][2]f32, s.quads.len * 4);
        for (s.quads, s.uvs, 0..) |q, uv, i| {
            const centre = middleOf(middleOf(uv[0], uv[1]), middleOf(uv[2], uv[3]));
            for (0..4) |k| {
                const next = n + f + edges.get(key(q[k], q[(k + 1) % 4])).?.index;
                const last = n + f + edges.get(key(q[k], q[(k + 3) % 4])).?.index;
                quads[i * 4 + k] = .{ q[k], next, n + @as(u32, @intCast(i)), last };
                uvs[i * 4 + k] = .{ uv[k], middleOf(uv[k], uv[(k + 1) % 4]), centre, middleOf(uv[k], uv[(k + 3) % 4]) };
            }
        }
        return .{ .points = points, .regions = try between(Region, gpa, s.regions, s.quads, edges.keys()), .moves = try between(Move, gpa, s.moves, s.quads, edges.keys()), .follows = try mean(gpa, s.follows, s.quads, edges.keys()), .quads = quads, .uvs = uvs };
    }

    /// As `finer`, but only where `wanted` has a quad, and the rest stays as it was, points included. What lies beside is cut so that
    /// no edge is left open: into a quad and a triangle, whose last two points are one.
    pub fn finerWhere(s: Surface, gpa: std.mem.Allocator, wanted: []bool) !Surface {
        // Of two of its sides cut a quad is best cut whole.
        var cuts: std.AutoHashMapUnmanaged([2]u32, void) = .empty;
        while (true) {
            for (s.quads, wanted) |q, w| if (w) for (0..4) |k| try cuts.put(gpa, key(q[k], q[(k + 1) % 4]), {});
            var more = false;
            for (s.quads, wanted) |q, *w| if (!w.*) {
                var n: u32 = 0;
                for (0..4) |k| n += @intFromBool(cuts.contains(key(q[k], q[(k + 1) % 4])));
                // A triangle is not cut again, and lies too far off to be asked for.
                if (n > 1) {
                    if (q[2] == q[3]) return error.TooNear;
                    w.* = true;
                    more = true;
                }
            };
            if (!more) break;
        }
        var part = s;
        var quads: std.ArrayList([4]u32) = .empty;
        var uvs: std.ArrayList([4][2]f32) = .empty;
        for (s.quads, s.uvs, wanted) |q, uv, w| if (w) {
            try quads.append(gpa, q);
            try uvs.append(gpa, uv);
        };
        part.quads = quads.items;
        part.uvs = uvs.items;
        var out = try part.finer(gpa);
        // Points at the seam stay in the smooth surface they were in.
        const held = try gpa.alloc(bool, s.points.len);
        @memset(held, false);
        for (s.quads, wanted) |q, w| if (!w) for (q) |i| {
            held[i] = true;
        };
        for (out.points[0..s.points.len], s.points, held) |*p, was, h| {
            if (h) p.* = was;
        }
        // `finer` gives the middle of a side that only one quad has, which is what lies along the seam.
        var middles: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
        for (part.quads, 0..) |q, i| for (0..4) |k| try middles.put(gpa, key(q[k], q[(k + 1) % 4]), out.quads[i * 4 + k][1]);
        quads = .empty;
        uvs = .empty;
        try quads.appendSlice(gpa, out.quads);
        try uvs.appendSlice(gpa, out.uvs);
        for (s.quads, s.uvs, wanted) |q, uv, w| if (!w) {
            const side: ?usize = for (0..4) |k| {
                if (q[k] != q[(k + 1) % 4] and middles.contains(key(q[k], q[(k + 1) % 4]))) break k;
            } else null;
            if (side) |k| {
                const m = middles.get(key(q[k], q[(k + 1) % 4])).?;
                const t = middleOf(uv[k], uv[(k + 1) % 4]);
                const a = [3]usize{ (k + 1) % 4, (k + 2) % 4, (k + 3) % 4 };
                try quads.appendSlice(gpa, &.{ .{ m, q[a[0]], q[a[1]], q[a[2]] }, .{ q[k], m, q[a[2]], q[a[2]] } });
                try uvs.appendSlice(gpa, &.{ .{ t, uv[a[0]], uv[a[1]], uv[a[2]] }, .{ uv[k], t, uv[a[2]], uv[a[2]] } });
            } else {
                try quads.append(gpa, q);
                try uvs.append(gpa, uv);
            }
        };
        out.quads = quads.items;
        out.uvs = uvs.items;
        return out;
    }

    fn mean(gpa: std.mem.Allocator, rows: []const Follow, quads: []const [4]u32, edges: []const [2]u32) ![]Follow {
        if (rows.len == 0) return &.{};
        const out = try gpa.alloc(Follow, rows.len + quads.len + edges.len);
        @memcpy(out[0..rows.len], rows);
        for (quads, out[rows.len..][0..quads.len]) |q, *to| to.* = .mean(&.{ rows[q[0]], rows[q[1]], rows[q[2]], rows[q[3]] });
        for (edges, out[rows.len + quads.len ..]) |e, *to| to.* = .mean(&.{ rows[e[0]], rows[e[1]] });
        return out;
    }

    /// What the points have, with that of the quads' middles and the edges' after it.
    fn between(comptime Row: type, gpa: std.mem.Allocator, rows: []const Row, quads: []const [4]u32, edges: []const [2]u32) ![]Row {
        if (rows.len == 0) return &.{};
        const out = try gpa.alloc(Row, rows.len + quads.len + edges.len);
        @memcpy(out[0..rows.len], rows);
        for (quads, out[rows.len..][0..quads.len]) |q, *to| for (to, 0..) |*r, c| {
            r.* = 0.25 * (rows[q[0]][c] + rows[q[1]][c] + rows[q[2]][c] + rows[q[3]][c]);
        };
        for (edges, out[rows.len + quads.len ..]) |e, *to| for (to, 0..) |*r, c| {
            r.* = 0.5 * (rows[e[0]][c] + rows[e[1]][c]);
        };
        return out;
    }

    pub fn findNormals(s: *Surface, gpa: std.mem.Allocator) !void {
        s.normals = try gpa.alloc(V, s.points.len);
        @memset(s.normals, @splat(0));
        for (s.quads) |q| {
            const n = vec.cross(s.points[q[2]] - s.points[q[0]], s.points[q[3]] - s.points[q[1]]);
            for (q) |i| s.normals[i] += n;
        }
        for (s.normals) |*n| n.* = vec.unit(n.*);
    }

    /// Where the points `which` lie now.
    pub fn placed(s: Surface, gpa: std.mem.Allocator, which: []const u32) ![]V {
        const out = try gpa.alloc(V, which.len);
        for (out, which) |*p, i| p.* = s.points[i];
        return out;
    }

    /// Which points lie on an open edge.
    pub fn rim(s: Surface, gpa: std.mem.Allocator) ![]bool {
        var ways: std.AutoHashMapUnmanaged([2]u32, void) = .empty;
        defer ways.deinit(gpa);
        for (s.quads) |q| for (0..4) |k| try ways.put(gpa, .{ q[k], q[(k + 1) % 4] }, {});
        const out = try gpa.alloc(bool, s.points.len);
        @memset(out, false);
        // The quad across an edge goes along it the other way.
        for (s.quads) |q| for (0..4) |k| if (!ways.contains(.{ q[(k + 1) % 4], q[k] })) {
            out[q[k]] = true;
            out[q[(k + 1) % 4]] = true;
        };
        return out;
    }

    /// Moves each point half the way to the middle of its neighbours, `rounds` times; those of an open edge stay.
    pub fn smoothed(s: *Surface, gpa: std.mem.Allocator, rounds: usize) !void {
        const fixed = try s.rim(gpa);
        const sums = try gpa.alloc(V, s.points.len);
        const counts = try gpa.alloc(f32, s.points.len);
        for (0..rounds) |_| {
            @memset(sums, @splat(0));
            @memset(counts, 0);
            for (s.quads) |q| for (0..4) |k| {
                sums[q[k]] += s.points[q[(k + 1) % 4]];
                counts[q[k]] += 1;
            };
            for (s.points, sums, counts, fixed) |*p, sum, n, stays| {
                if (n > 0 and !stays) p.* = (p.* + sum / vec.splat(n)) * vec.splat(0.5);
            }
        }
    }

    /// Lets the regions run into each other over `rounds` of neighbours.
    pub fn soften(s: Surface, gpa: std.mem.Allocator, rounds: usize) !void {
        const sums = try gpa.alloc(Region, s.points.len);
        const counts = try gpa.alloc(f32, s.points.len);
        for (0..rounds) |_| {
            @memcpy(sums, s.regions);
            @memset(counts, 1);
            for (s.quads) |q| for (0..4) |k| {
                for (&sums[q[k]], s.regions[q[(k + 1) % 4]]) |*to, v| to.* += v;
                counts[q[k]] += 1;
            };
            for (s.regions, sums, counts) |*r, sum, n| for (r, sum) |*to, v| {
                to.* = v / n;
            };
        }
    }

    /// Only the quads `keep` wants, by their first point's place; the points stay.
    pub fn only(s: Surface, gpa: std.mem.Allocator, context: anytype, keep: fn (@TypeOf(context), Surface, usize) bool) !Surface {
        var quads: std.ArrayList([4]u32) = .empty;
        var uvs: std.ArrayList([4][2]f32) = .empty;
        for (s.quads, s.uvs, 0..) |q, uv, i| if (keep(context, s, i)) {
            try quads.append(gpa, q);
            try uvs.append(gpa, uv);
        };
        var out = s;
        out.quads = quads.items;
        out.uvs = uvs.items;
        return out;
    }
};

fn key(a: u32, b: u32) [2]u32 {
    return .{ @min(a, b), @max(a, b) };
}
fn middleOf(a: [2]f32, b: [2]f32) [2]f32 {
    return .{ 0.5 * (a[0] + b[0]), 0.5 * (a[1] + b[1]) };
}

/// Where a texel lies.
pub const Place = struct { p: V, n: V, uv: [2]f32, region: Region, open: f32 = 1, hairs: f32 = 0 };
/// What it has there: `height` in metres over the mesh; `mask` is the red of the roughness image, and `shut` its blue.
pub const Texel = struct { color: V, height: f32, roughness: f32, mask: f32 = 1, shut: f32 = 0 };

/// RGBA images, as tools/material's `png` takes them.
pub const Images = struct { color: []u8, normal: []u8, roughness: []u8, mask: []u8, shut: []u8 };

pub fn blank(gpa: std.mem.Allocator, side: u32) !Images {
    var out: Images = undefined;
    inline for (comptime std.meta.fieldNames(Images)) |name| {
        @field(out, name) = try gpa.alloc(u8, @as(usize, side) * side * 4);
        @memset(@field(out, name), 255);
    }
    return out;
}

/// Asks `painter.at(Place)` for a Texel wherever one of `side` across the image falls on `s`, on every core.
pub fn paint(gpa: std.mem.Allocator, s: Surface, side: u32, painter: anytype) !Images {
    const n = @as(usize, side) * side;
    const Spot = struct { quad: u32 = none, a: f32 = 0, b: f32 = 0 };
    const spots = try gpa.alloc(Spot, n);
    @memset(spots, .{});
    const wide: f32 = @floatFromInt(side);
    for (s.uvs, 0..) |uv, i| for (0..2) |t| {
        const c = [3][2]f32{ uv[0], uv[t + 1], uv[t + 2] };
        const area = (c[1][0] - c[0][0]) * (c[2][1] - c[0][1]) - (c[2][0] - c[0][0]) * (c[1][1] - c[0][1]);
        if (area == 0) continue;
        const x0 = pixel(@min(c[0][0], c[1][0], c[2][0]) * wide - 1, side);
        const x1 = pixel(@max(c[0][0], c[1][0], c[2][0]) * wide + 1, side);
        const y0 = pixel(@min(c[0][1], c[1][1], c[2][1]) * wide - 1, side);
        const y1 = pixel(@max(c[0][1], c[1][1], c[2][1]) * wide + 1, side);
        for (y0..y1 + 1) |y| for (x0..x1 + 1) |x| {
            const u = (@as(f32, @floatFromInt(x)) + 0.5) / wide - c[0][0];
            const v = (@as(f32, @floatFromInt(y)) + 0.5) / wide - c[0][1];
            const a = (u * (c[2][1] - c[0][1]) - v * (c[2][0] - c[0][0])) / area;
            const b = (v * (c[1][0] - c[0][0]) - u * (c[1][1] - c[0][1])) / area;
            if (a >= -1e-4 and b >= -1e-4 and a + b <= 1 + 1e-4) spots[y * side + x] = .{ .quad = @intCast(i * 2 + t), .a = a, .b = b };
        };
    };
    const texels = try gpa.alloc(Texel, n);
    const Job = struct {
        fn run(rows: *std.atomic.Value(u32), surface: Surface, across: u32, at: []const Spot, to: []Texel, by: @TypeOf(painter)) void {
            while (true) {
                const y = rows.fetchAdd(16, .monotonic);
                if (y >= across) return;
                for (@as(usize, y) * across..@as(usize, @min(y + 16, across)) * across) |i| if (at[i].quad != none) {
                    const spot = at[i];
                    const q = surface.quads[spot.quad / 2];
                    const uv = surface.uvs[spot.quad / 2];
                    const k = [3]usize{ 0, spot.quad % 2 + 1, spot.quad % 2 + 2 };
                    const w = [3]f32{ 1 - spot.a - spot.b, spot.a, spot.b };
                    var place: Place = .{ .p = @splat(0), .n = @splat(0), .uv = @splat(0), .region = @splat(0) };
                    for (k, w) |c, by_| {
                        place.p += surface.points[q[c]] * vec.splat(by_);
                        place.n += surface.normals[q[c]] * vec.splat(by_);
                        for (&place.uv, uv[c]) |*o, v| o.* += v * by_;
                        for (&place.region, surface.regions[q[c]]) |*o, v| o.* += v * by_;
                    }
                    if (surface.open.len > 0) {
                        place.open = 0;
                        for (k, w) |c, by_| place.open += surface.open[q[c]] * by_;
                    }
                    if (surface.hairs.len > 0) for (k, w) |c, by_| {
                        place.hairs += surface.hairs[q[c]] * by_;
                    };
                    place.n = vec.unit(place.n);
                    to[i] = by.at(place);
                };
            }
        }
    };
    var rows: std.atomic.Value(u32) = .init(0);
    var threads: [16]std.Thread = undefined;
    const cores = @min(threads.len, std.Thread.getCpuCount() catch 4);
    for (threads[0..cores]) |*t| t.* = try .spawn(.{}, Job.run, .{ &rows, s, side, spots, texels, painter });
    for (threads[0..cores]) |t| t.join();

    // Metres a texel is wide and high, from its triangle.
    const out = try blank(gpa, side);
    for (0..side) |y| for (0..side) |x| {
        const i = y * side + x;
        if (spots[i].quad == none) continue;
        const t = texels[i];
        const q = s.quads[spots[i].quad / 2];
        const uv = s.uvs[spots[i].quad / 2];
        const k = [3]usize{ 0, spots[i].quad % 2 + 1, spots[i].quad % 2 + 2 };
        const e1 = s.points[q[k[1]]] - s.points[q[0]];
        const e2 = s.points[q[k[2]]] - s.points[q[0]];
        const du1 = uv[k[1]][0] - uv[0][0];
        const dv1 = uv[k[1]][1] - uv[0][1];
        const du2 = uv[k[2]][0] - uv[0][0];
        const dv2 = uv[k[2]][1] - uv[0][1];
        const det = du1 * dv2 - du2 * dv1;
        const along = vec.length((e1 * vec.splat(dv2) - e2 * vec.splat(dv1)) / vec.splat(det)) / wide;
        const down = vec.length((e2 * vec.splat(du1) - e1 * vec.splat(du2)) / vec.splat(det)) / wide;
        const right = slope(spots, texels, i, x, side, 1);
        const below = slope(spots, texels, i, y, side, side);
        const normal = vec.unit(.{ -right / @max(along, 1e-7), below / @max(down, 1e-7), 1 });
        inline for (0..3) |c| {
            out.color[i * 4 + c] = byte(srgb(t.color[c]));
            out.normal[i * 4 + c] = byte(normal[c] * 0.5 + 0.5);
            out.roughness[i * 4 + c] = byte(t.roughness);
            out.mask[i * 4 + c] = byte(t.mask);
            out.shut[i * 4 + c] = byte(t.shut);
        }
    };
    // The islands run over their edges, for the smaller levels of the images.
    const filled = try gpa.alloc(bool, n);
    for (filled, spots) |*f, spot| f.* = spot.quad != none;
    var step: usize = 1;
    while (step <= side / 8) : (step *= 2) {
        const before = try gpa.dupe(bool, filled);
        for (0..side) |y| for (0..side) |x| {
            const i = y * side + x;
            if (before[i]) continue;
            for ([_][2]i64{ .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 }, .{ 1, 1 }, .{ -1, -1 }, .{ 1, -1 }, .{ -1, 1 } }) |d| {
                const tx = @as(i64, @intCast(x)) + d[0] * @as(i64, @intCast(step));
                const ty = @as(i64, @intCast(y)) + d[1] * @as(i64, @intCast(step));
                if (tx < 0 or ty < 0 or tx >= side or ty >= side) continue;
                const j: usize = @intCast(ty * side + tx);
                if (!before[j]) continue;
                inline for (comptime std.meta.fieldNames(Images)) |name| @field(out, name)[i * 4 ..][0..4].* = @field(out, name)[j * 4 ..][0..4].*;
                filled[i] = true;
                break;
            }
        };
    }
    return out;
}

const none = std.math.maxInt(u32);

/// How the height rises from the texel before `i` to the one after, a step of `stride` apart, over one.
fn slope(spots: anytype, texels: []const Texel, i: usize, at: usize, side: u32, stride: usize) f32 {
    const ahead = at + 1 < side and spots[i + stride].quad != none;
    const behind = at > 0 and spots[i - stride].quad != none;
    const a = if (ahead) texels[i + stride].height else texels[i].height;
    const b = if (behind) texels[i - stride].height else texels[i].height;
    return (a - b) / @as(f32, if (ahead and behind) 2 else 1);
}

fn pixel(x: f32, side: u32) usize {
    return @intFromFloat(std.math.clamp(x, 0, @as(f32, @floatFromInt(side - 1))));
}
pub fn byte(x: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
}
pub fn srgb(linear: f32) f32 {
    return if (linear <= 0.0031308) linear * 12.92 else 1.055 * std.math.pow(f32, linear, 1.0 / 2.4) - 0.055;
}

test "a cube made finer closes, turns round and keeps its images" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var points: [8]V = undefined;
    for (&points, 0..) |*p, i| p.* = .{ if (i & 1 != 0) 1 else -1, if (i & 2 != 0) 1 else -1, if (i & 4 != 0) 1 else -1 };
    var regions: [8]Region = @splat(@splat(1));
    const quads = [_][4]u32{ .{ 0, 2, 3, 1 }, .{ 4, 5, 7, 6 }, .{ 0, 1, 5, 4 }, .{ 2, 6, 7, 3 }, .{ 0, 4, 6, 2 }, .{ 1, 3, 7, 5 } };
    const uvs: [6][4][2]f32 = @splat(.{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } });
    var s: Surface = .{ .points = &points, .regions = &regions, .quads = &quads, .uvs = &uvs };
    for (0..3) |_| s = try s.finer(a);
    try std.testing.expectEqual(6 * 64, s.quads.len);
    try std.testing.expectEqual(6 * 64 + 2, s.points.len);
    try s.findNormals(a);
    for (s.points, s.normals, s.regions) |p, n, r| {
        try std.testing.expect(vec.length(p) > 0.8 and vec.length(p) < 1.05 and vec.dot(vec.unit(p), n) > 0.95);
        try std.testing.expectApproxEqAbs(1, r[0], 1e-5);
    }
    // Finer in a corner alone it is still closed: every side is gone along both ways.
    const wanted = try a.alloc(bool, s.quads.len);
    for (wanted, s.quads) |*w, q| w.* = s.points[q[0]][0] > 0.5 and s.points[q[0]][1] > 0.5;
    const some = try s.finerWhere(a, wanted);
    try std.testing.expect(some.quads.len > s.quads.len);
    for (try some.rim(a)) |open| try std.testing.expect(!open);
    // A slope across the image tilts its normals the other way.
    const flat: Surface = .{ .points = &points, .regions = &regions, .normals = &points, .quads = quads[1..2], .uvs = uvs[0..1] };
    const Ramp = struct {
        fn at(_: @This(), place: Place) Texel {
            return .{ .color = @splat(1), .height = place.p[0], .roughness = 0.5 };
        }
    };
    const image = try paint(a, flat, 16, Ramp{});
    try std.testing.expect(@abs(@as(f32, @floatFromInt(image.normal[(8 * 16 + 8) * 4])) / 127.5 - 1 + @sqrt(0.5)) < 0.02);
}
