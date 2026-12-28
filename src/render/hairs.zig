//! What hairs shut out of each other's light, and of the skin's under them. Shadow maps are too coarse to tell one hair from the
//! next, so a mesh with hairs (`Finish.hair`) is looked at once, when it is loaded: how much hair lies about each vertex towards
//! 26 ways, kept as four numbers that give it for any way (as Kulikov 2025 does, who traces rays where this sums a grid).

const std = @import("std");
const baked = @import("baked");
const shared = @import("shared.zig");

const V = @Vector(3, f32);
/// Cells along the longest side of the hair's box.
const across = 96;
/// Hairs in the way past which it is dark, for pale ones.
const most = 12;

fn splat(x: f32) V {
    return @splat(x);
}
fn dot(a: V, b: V) f32 {
    return @reduce(.Add, a * b);
}

const Grid = struct {
    low: V,
    cell: f32,
    size: [3]usize,

    fn index(g: Grid, at: [3]usize) usize {
        return (at[2] * g.size[1] + at[1]) * g.size[0] + at[0];
    }

    /// The eight cells about `p` and the share of each.
    fn around(g: Grid, p: V) struct { [8]usize, [8]f32 } {
        var first: [3]usize = undefined;
        var part: [3]f32 = undefined;
        inline for (0..3) |k| {
            const x = std.math.clamp((p[k] - g.low[k]) / g.cell - 0.5, 0, @as(f32, @floatFromInt(g.size[k] - 2)) + 0.999);
            first[k] = @intFromFloat(x);
            part[k] = x - @floor(x);
        }
        var cells: [8]usize = undefined;
        var shares: [8]f32 = undefined;
        for (&cells, &shares, 0..) |*c, *s, i| {
            var at = first;
            s.* = 1;
            for (0..3) |k| {
                const up = i >> @intCast(k) & 1;
                at[k] += up;
                s.* *= if (up == 1) part[k] else 1 - part[k];
            }
            c.* = g.index(at);
        }
        return .{ cells, shares };
    }
};

/// Sets `joints` of the vertices of `out`, `m`'s own: hairs in the way of light from unit `w`, on average, are
/// `n[3] + dot(n[0..3], w)`, none where that is below 0, and `n` lies in its first half, packed; the other half is 0.
/// Does nothing without hairs.
pub fn shade(gpa: std.mem.Allocator, m: baked.Mesh, out: []shared.FoliageVertex) !void {
    var low: V = @splat(std.math.floatMax(f32));
    var high: V = -low;
    var any = false;
    var all = Triangles{ .m = m };
    while (all.next()) |t| for (t) |p| {
        low = @min(low, p);
        high = @max(high, p);
        any = true;
    };
    if (!any) return;
    const cell = @max(@reduce(.Max, high - low) / across, 1e-6);
    var g: Grid = .{ .low = low - splat(2 * cell), .cell = cell, .size = undefined };
    inline for (0..3) |k| g.size[k] = @as(usize, @intFromFloat((high[k] - low[k]) / cell)) + 5;
    const count = g.size[0] * g.size[1] * g.size[2];

    // How much of a ray hairs stop in a metre, by the shade a flat strip throws on average: half its area.
    const thick = try gpa.alloc(f32, count);
    defer gpa.free(thick);
    @memset(thick, 0);
    all = .{ .m = m };
    while (all.next()) |t| {
        const a = t[1] - t[0];
        const b = t[2] - t[0];
        const twice = @sqrt(@max(dot(a, a) * dot(b, b) - dot(a, b) * dot(a, b), 0));
        const cells, const shares = g.around((t[0] + t[1] + t[2]) * splat(1.0 / 3.0));
        for (cells, shares) |c, s| thick[c] += s * 0.25 * twice / (cell * cell * cell);
    }

    const found = try gpa.alloc([4]f32, count);
    defer gpa.free(found);
    @memset(found, @splat(0));
    const behind = try gpa.alloc(f32, count);
    defer gpa.free(behind);
    for (0..27) |k| {
        const way = [3]i32{ @as(i32, @intCast(k % 3)) - 1, @as(i32, @intCast(k / 3 % 3)) - 1, @as(i32, @intCast(k / 9)) - 1 };
        if (k == 13) continue;
        const long = @sqrt(@as(f32, @floatFromInt(way[0] * way[0] + way[1] * way[1] + way[2] * way[2])));
        const w = V{ @floatFromInt(way[0]), @floatFromInt(way[1]), @floatFromInt(way[2]) } / splat(long);
        // From the far side on, so that the next cell that way is done before this one.
        for (0..count) |n| {
            const i = [3]usize{ n % g.size[0], n / g.size[0] % g.size[1], n / g.size[0] / g.size[1] };
            var at: [3]usize = undefined;
            var next: [3]usize = undefined;
            var inside = true;
            for (0..3) |a| {
                at[a] = if (way[a] > 0) g.size[a] - 1 - i[a] else i[a];
                const to = @as(i64, @intCast(at[a])) + way[a];
                inside = inside and to >= 0 and to < g.size[a];
                next[a] = @intCast(@max(to, 0));
            }
            const here = g.index(at);
            const there = g.index(next);
            const sum = if (inside) behind[there] + 0.5 * (thick[here] + thick[there]) * long * cell else 0;
            behind[here] = sum;
            // An open way counts against the others, or the edge of the hair would come out half shaded.
            const v = @min(sum, most) - @exp(-4 * sum);
            found[here][3] += v / 26;
            inline for (0..3) |a| found[here][a] += 3 * v * w[a] / 26;
        }
    }
    for (m.vertices, out) |v, *o| {
        const cells, const shares = g.around(v.position);
        var n: [4]f32 = @splat(0);
        for (cells, shares) |c, s| for (&n, found[c]) |*p, f| {
            p.* += s * f;
        };
        const halves: [4]f16 = @as(@Vector(4, f16), @floatCast(@as(@Vector(4, f32), n)));
        o.joints = .{ .leaf = @bitCast(halves), .twig = 0, .bough = 0 };
    }
}

/// The hairs of a mesh at its finest.
const Triangles = struct {
    m: baked.Mesh,
    cluster: usize = 0,
    triangle: usize = 0,

    fn next(t: *Triangles) ?[3]V {
        while (t.cluster < t.m.clusters.len) {
            const c = t.m.clusters[t.cluster];
            if (c.self_error == 0 and t.triangle < c.triangleCount() and t.m.materials[c.material()].finish.hair > 0) {
                const corners = t.m.indices[c.index_offset + 3 * t.triangle ..][0..3];
                t.triangle += 1;
                return .{ t.m.vertices[corners[0]].position, t.m.vertices[corners[1]].position, t.m.vertices[corners[2]].position };
            }
            t.cluster += 1;
            t.triangle = 0;
        }
        return null;
    }
};

test "hair is open to the side it ends on and shut to the other, deeper in the more, and a mesh without any stays as it is" {
    const gpa = std.testing.allocator;
    // Upright strips strewn through a cube 0.1 m wide.
    const n = 20000;
    const vertices = try gpa.alloc(baked.Vertex, 3 * n + 2);
    defer gpa.free(vertices);
    const indices = try gpa.alloc(u32, 3 * n);
    defer gpa.free(indices);
    const clusters = try gpa.alloc(baked.Cluster, n / 100);
    defer gpa.free(clusters);
    var random: std.Random.DefaultPrng = .init(1);
    const luck = random.random();
    for (0..n) |i| {
        const p = V{ luck.float(f32), luck.float(f32), luck.float(f32) } * splat(0.1);
        for ([_]V{ .{ 0, 0, 0 }, .{ 0.0004, 0, 0 }, .{ 0, 0.004, 0 } }, 0..) |d, k| vertices[3 * i + k] = .{ .position = p + d, .normal = .{ 0, 1, 0 } };
        for (0..3) |k| indices[3 * i + k] = @intCast(3 * i + k);
    }
    vertices[3 * n] = .{ .position = .{ 0.05, 0.05, 0.099 }, .normal = .{ 0, 1, 0 } };
    vertices[3 * n + 1] = .{ .position = .{ 0.05, 0.05, 0.05 }, .normal = .{ 0, 1, 0 } };
    for (clusters, 0..) |*c, i| {
        c.* = std.mem.zeroes(baked.Cluster);
        c.index_offset = @intCast(300 * i);
        c.triangle_count_material = baked.Cluster.pack(100, 0);
    }
    var material: baked.Material = .{};
    var mesh = std.mem.zeroInit(baked.Mesh, .{ .bounds = .{ 0, 0, 0, 1 }, .vertices = vertices, .indices = indices, .clusters = clusters, .materials = (&material)[0..1] });
    const out = try gpa.alloc(shared.FoliageVertex, vertices.len);
    defer gpa.free(out);
    const before: baked.Joints = .{ .leaf = @splat(7), .twig = 7, .bough = 7 };
    for (out) |*o| o.joints = before;
    try shade(gpa, mesh, out);
    try std.testing.expectEqual(before, out[0].joints);
    material.finish.hair = 1;
    mesh.materials = (&material)[0..1];
    try shade(gpa, mesh, out);
    const edge: [4]f16 = @bitCast(out[3 * n].joints.leaf);
    const middle: [4]f16 = @bitCast(out[3 * n + 1].joints.leaf);
    try std.testing.expect(edge[3] + edge[2] < 0.3 and edge[3] - edge[2] > 0.6);
    try std.testing.expect(middle[3] > edge[3] and @abs(middle[2]) < 0.3 * @abs(edge[2]));
}
