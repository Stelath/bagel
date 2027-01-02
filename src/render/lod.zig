const std = @import("std");
const math = @import("math");
const baked = @import("baked");
const cull = @import("cull.zig");
const Instance = @import("shared.zig").Instance;

pub const View = struct {
    planes: [6]math.Vec4,
    eye: math.Vec3,
    proj_px: f32,
    threshold_px: f32,
    relax: f32 = 0,
    near: f32,

    pub fn sees(v: View, min: math.Vec3, max: math.Vec3) bool {
        for (v.planes) |p| {
            const corner: math.Vec3 = .{ if (p[0] >= 0) max[0] else min[0], if (p[1] >= 0) max[1] else min[1], if (p[2] >= 0) max[2] else min[2] };
            if (math.dot(math.xyz(p), corner) + p[3] < 0) return false;
        }
        return true;
    }
};

pub const Far = struct {
    switch_px: f32 = 32,
    minimum_px: f32 = 0,
    landmark: bool = false,
    voxel_limit_px: f32 = 3,
    band: f32 = 15,
    handover: f32 = 0,
    handover_band: f32 = 100,
    throw: u32 = 0,
};

pub const FarClass = struct {
    clusters: bool = true,
    voxels: bool = false,
    level: u32 = 0,
    dither: u32 = 0,
};

pub fn farClass(view: View, mesh: baked.Mesh, far: Far, instance: Instance) FarClass {
    const centre = @as(math.Vec3, instance.position) + math.rotate(instance.rotation, mesh.bounds[0..3].*) * @as(math.Vec3, @splat(instance.scale));
    const d = math.length(centre - view.eye);
    if (far.minimum_px > 0 and 2 * mesh.bounds[3] * instance.scale * view.proj_px < d * far.minimum_px) return .{ .clusters = false };
    if (far.landmark) return .{};
    var f = switchClass(view, mesh, far, instance, d);
    if (far.handover > 0 and d > far.handover) {
        const h = @min(1 + @as(u32, @intFromFloat((d - far.handover) / far.handover_band * 15)), 16);
        if (h >= 16) f = .{ .clusters = false, .voxels = false, .level = f.level, .dither = f.dither };
        f.dither = @max(f.dither, h);
    }
    return f;
}

fn switchClass(view: View, mesh: baked.Mesh, far: Far, instance: Instance, d: f32) FarClass {
    var f: FarClass = .{};
    const levels = mesh.voxel_levels;
    if (levels.len == 0 or !(far.switch_px > 0)) return f;
    const l0 = levels[0];
    const size = l0.voxel_size * @as(f32, @floatFromInt(@max(l0.dims[0], l0.dims[1], l0.dims[2])));
    const into = d - size * instance.scale * view.proj_px / far.switch_px;
    if (into < 0) return f;
    f.voxels = true;
    if (far.band > 0 and into < far.band) f.dither = 1 + @as(u32, @intFromFloat(into / far.band * 15)) else f.clusters = false;
    var voxel_px = l0.voxel_size * instance.scale * view.proj_px / d;
    while (f.level + 1 < levels.len and voxel_px <= @max(1, far.voxel_limit_px * 0.5)) {
        voxel_px *= 2;
        f.level += 1;
    }
    return f;
}

pub fn relaxed(view: View, d: f32) f32 {
    return 1 + @min(d * view.relax, 3);
}

pub fn pixels(view: View, instance: Instance, sphere: [4]f32, err: f32) f32 {
    const centre = @as(math.Vec3, instance.position) + math.rotate(instance.rotation, sphere[0..3].*) * @as(math.Vec3, @splat(instance.scale));
    const d = @max(math.length(centre - view.eye) - sphere[3] * instance.scale, view.near);
    return err * instance.scale * view.proj_px / (d * relaxed(view, d));
}

/// WGSL lets implementations assume no infinities.
pub fn terminal(cluster: baked.Cluster) bool {
    return cluster.parent_error >= std.math.floatMax(f32);
}

pub fn drawn(view: View, instance: Instance, cluster: baked.Cluster) bool {
    return (terminal(cluster) or !(pixels(view, instance, cluster.parent_sphere, cluster.parent_error) <= view.threshold_px)) and
        !(pixels(view, instance, cluster.self_sphere, cluster.self_error) > view.threshold_px);
}

pub const Bounds = struct {
    sphere: [4]f32,
    cone: [4]f32,
};

pub fn clusterBounds(allocator: std.mem.Allocator, mesh: baked.Mesh) ![]Bounds {
    const bounds = try allocator.alloc(Bounds, mesh.clusters.len);
    for (mesh.clusters, bounds) |c, *b| {
        const indices = mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3];
        var lo: math.Vec3 = @splat(std.math.inf(f32));
        var hi: math.Vec3 = @splat(-std.math.inf(f32));
        for (indices) |i| {
            lo = @min(lo, @as(math.Vec3, mesh.vertices[i].position));
            hi = @max(hi, @as(math.Vec3, mesh.vertices[i].position));
        }
        const centre = (lo + hi) * @as(math.Vec3, @splat(0.5));
        var radius: f32 = 0;
        for (indices) |i| radius = @max(radius, math.length(@as(math.Vec3, mesh.vertices[i].position) - centre));
        b.sphere = .{ centre[0], centre[1], centre[2], radius * (1 + 1e-5) + 1e-6 };
        b.cone = .{ 0, 0, 1, 2 };
        if (mesh.materials[c.material()].two_sided != 0) continue;
        var sum: math.Vec3 = @splat(0);
        for (0..c.triangleCount()) |t| if (triangleNormal(mesh, indices[t * 3 ..][0..3].*)) |n| {
            sum += n;
        };
        if (math.length(sum) < 1e-6) continue;
        const axis = math.normalize(sum);
        var least: f32 = 1;
        for (0..c.triangleCount()) |t| if (triangleNormal(mesh, indices[t * 3 ..][0..3].*)) |n| {
            least = @min(least, math.dot(n, axis));
        };
        if (least <= 0.01) continue;
        b.cone = .{ axis[0], axis[1], axis[2], @min(1, @sqrt(1 - least * least) + 1e-3) };
    }
    return bounds;
}

pub const Walk = struct {
    clusters: []baked.Cluster,
    bounds: []Bounds,
    places: []baked.Place,
};

pub fn walkOf(allocator: std.mem.Allocator, mesh: baked.Mesh) !Walk {
    const Step = struct { cluster: baked.Cluster, bounds: Bounds, place: baked.Place };
    var steps: std.ArrayList(Step) = .empty;
    defer steps.deinit(allocator);
    {
        const own = try clusterBounds(allocator, mesh);
        defer allocator.free(own);
        for (mesh.clusters, own) |c, b| try steps.append(allocator, .{ .cluster = c, .bounds = b, .place = .{ .position = @splat(0), .scale = 0, .rotation = @splat(0), .part = 0 } });
    }
    var first: u32 = @intCast(mesh.indices.len);
    for (mesh.parts, 0..) |p, i| {
        const part = mesh.part(i);
        const bounds = try clusterBounds(allocator, part);
        defer allocator.free(bounds);
        for (mesh.places) |place| if (place.part == i) for (part.clusters, bounds) |c, b| {
            var cluster = c;
            cluster.self_sphere = sphereAt(place, c.self_sphere);
            cluster.parent_sphere = sphereAt(place, c.parent_sphere);
            cluster.self_error *= place.scale;
            if (!terminal(c)) cluster.parent_error *= place.scale;
            cluster.index_offset += first;
            try steps.append(allocator, .{ .cluster = cluster, .bounds = .{ .sphere = sphereAt(place, b.sphere), .cone = place.way(b.cone[0..3].*) ++ [1]f32{b.cone[3]} }, .place = place });
        };
        first += p.index_count;
    }
    std.mem.sort(Step, steps.items, {}, struct {
        fn before(_: void, a: Step, b: Step) bool {
            return a.cluster.parent_error > b.cluster.parent_error;
        }
    }.before);
    const clusters = try allocator.alloc(baked.Cluster, steps.items.len);
    errdefer allocator.free(clusters);
    const bounds = try allocator.alloc(Bounds, steps.items.len);
    errdefer allocator.free(bounds);
    const places = try allocator.alloc(baked.Place, if (mesh.places.len > 0) steps.items.len else 0);
    for (steps.items, clusters, bounds) |s, *c, *b| {
        c.* = s.cluster;
        b.* = s.bounds;
    }
    for (places, steps.items[0..places.len]) |*p, s| p.* = s.place;
    return .{ .clusters = clusters, .bounds = bounds, .places = places };
}

fn sphereAt(place: baked.Place, s: [4]f32) [4]f32 {
    return place.point(s[0..3].*) ++ [1]f32{s[3] * place.scale};
}

fn triangleNormal(mesh: baked.Mesh, t: [3]u32) ?math.Vec3 {
    const a: math.Vec3 = mesh.vertices[t[0]].position;
    const n = math.cross(@as(math.Vec3, mesh.vertices[t[1]].position) - a, @as(math.Vec3, mesh.vertices[t[2]].position) - a);
    const l = math.length(n);
    return if (l > 0) n / @as(math.Vec3, @splat(l)) else null;
}

pub fn kept(view: View, instance: Instance, b: Bounds) bool {
    const centre = @as(math.Vec3, instance.position) + math.rotate(instance.rotation, b.sphere[0..3].*) * @as(math.Vec3, @splat(instance.scale));
    const radius = b.sphere[3] * instance.scale;
    for (view.planes) |p| if (math.dot(math.xyz(p), centre) + p[3] < -radius) return false;
    if (b.cone[3] >= 1) return true;
    const d = centre - view.eye;
    return !(math.dot(math.rotate(instance.rotation, b.cone[0..3].*), d) > math.length(d) * b.cone[3] + radius * (1 + b.cone[3]));
}

pub fn countFar(view: View, mesh: baked.Mesh, far: Far, instances: []const Instance, levels: []u32) void {
    for (instances) |instance| {
        if (!cull.visible(view.planes, mesh.bounds, instance)) continue;
        const f = farClass(view, mesh, far, instance);
        if (f.voxels) levels[f.level] += 1;
    }
}

pub fn countPairs(view: View, mesh: baked.Mesh, far: Far, bounds: []const Bounds, instances: []const Instance) u32 {
    var pairs: u32 = 0;
    for (instances) |instance| {
        if (!cull.visible(view.planes, mesh.bounds, instance) or !farClass(view, mesh, far, instance).clusters) continue;
        const centre = @as(math.Vec3, instance.position) + math.rotate(instance.rotation, mesh.bounds[0..3].*) * @as(math.Vec3, @splat(instance.scale));
        const nearest = @max(math.length(centre - view.eye) - mesh.bounds[3] * instance.scale, view.near);
        for (mesh.clusters, bounds) |c, b| {
            if (!terminal(c) and c.parent_error * instance.scale * view.proj_px / (nearest * relaxed(view, nearest)) <= view.threshold_px) break;
            pairs += @intFromBool(drawn(view, instance, c) and kept(view, instance, b));
        }
    }
    return pairs;
}

const testing = std.testing;
const identity: Instance = .{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } };
const proj_px: f32 = 720.0 / (2.0 * @tan(std.math.pi / 6.0));

fn torus(gpa: std.mem.Allocator, n: u32) !struct { []baked.Vertex, []u32 } {
    const vertices = try gpa.alloc(baked.Vertex, n * n);
    const indices = try gpa.alloc(u32, n * n * 6);
    for (0..n) |i| for (0..n) |j| {
        const u = 2 * std.math.pi * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
        const v = 2 * std.math.pi * @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(n));
        const r = 1.5 + 0.15 * @sin(9 * u) * @cos(7 * v) + 0.05 * @sin(40 * v + 13 * u);
        vertices[i * n + j] = .{
            .position = .{ (4 + r * @cos(v)) * @cos(u), r * @sin(v), (4 + r * @cos(v)) * @sin(u) },
            .normal = .{ @cos(v) * @cos(u), @sin(v), @cos(v) * @sin(u) },
        };
    };
    for (0..n) |i| for (0..n) |j| {
        const a: u32 = @intCast(i * n + j);
        const b: u32 = @intCast((i + 1) % n * n + j);
        const c: u32 = @intCast((i + 1) % n * n + (j + 1) % n);
        const d: u32 = @intCast(i * n + (j + 1) % n);
        @memcpy(indices[(i * n + j) * 6 ..][0..6], &[_]u32{ a, b, c, a, c, d });
    };
    return .{ vertices, indices };
}

fn selection(gpa: std.mem.Allocator, mesh: baked.Mesh, context: anytype, comptime pick: fn (@TypeOf(context), baked.Cluster) bool) ![][3]u32 {
    var tris: std.ArrayList([3]u32) = .empty;
    for (mesh.clusters) |c| if (pick(context, c)) for (0..c.triangleCount()) |t| {
        try tris.append(gpa, mesh.indices[c.index_offset + t * 3 ..][0..3].*);
    };
    return canonical(try tris.toOwnedSlice(gpa));
}

fn canonical(tris: [][3]u32) [][3]u32 {
    for (tris) |*t| {
        const i = t.*;
        const k: usize = if (i[0] < i[1] and i[0] < i[2]) 0 else if (i[1] < i[2]) 1 else 2;
        t.* = .{ i[k], i[(k + 1) % 3], i[(k + 2) % 3] };
    }
    std.mem.sort([3]u32, tris, {}, lessTriangle);
    return tris;
}

fn lessTriangle(_: void, a: [3]u32, b: [3]u32) bool {
    return std.mem.order(u32, &a, &b) == .lt;
}

fn expectClosed(gpa: std.mem.Allocator, tris: []const [3]u32) !void {
    var faces: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    defer faces.deinit(gpa);
    for (tris) |t| {
        const e = try faces.getOrPutValue(gpa, t, 0);
        e.value_ptr.* += 1;
        try testing.expectEqual(@as(u32, 1), e.value_ptr.*);
    }
    var edges: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
    defer edges.deinit(gpa);
    for (tris) |t| {
        if (faces.contains(.{ t[0], t[2], t[1] })) continue;
        for (0..3) |k| {
            const a = t[k];
            const b = t[(k + 1) % 3];
            const e = try edges.getOrPutValue(gpa, .{ @min(a, b), @max(a, b) }, 0);
            e.value_ptr.* += 1;
        }
    }
    var it = edges.valueIterator();
    while (it.next()) |n| try testing.expectEqual(@as(u32, 2), n.*);
}

fn uniform(t: f32, c: baked.Cluster) bool {
    return c.parent_error > t and c.self_error <= t;
}

fn fromEye(view: View, c: baked.Cluster) bool {
    return drawn(view, identity, c);
}

fn distance(a: [4]f32, b: [4]f32) f32 {
    return math.length(@as(math.Vec3, a[0..3].*) - @as(math.Vec3, b[0..3].*));
}

test "baked hierarchy of a closed mesh" {
    const bake = @import("bake");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const vertices, const indices = try torus(gpa, 128);

    const result = try bake.bake(gpa, .{ .vertices = vertices, .indices = indices });
    try testing.expectEqualSlices(u8, result.blob, (try bake.bake(gpa, .{ .vertices = vertices, .indices = indices })).blob);
    const mesh = try baked.read(result.blob);
    try testing.expect(result.levels > 4);
    var max_error: f32 = 0;
    for (mesh.clusters) |c| {
        try testing.expect(c.triangleCount() <= baked.max_triangles);
        try testing.expect(c.parent_error >= c.self_error);
        try testing.expect(distance(c.self_sphere, c.parent_sphere) + c.self_sphere[3] <= c.parent_sphere[3] * 1.0001);
        for ([_][4]f32{ c.self_sphere, c.parent_sphere }) |s| try testing.expect(distance(s, mesh.bounds) + s[3] <= mesh.bounds[3]);
        if (c.parent_error < std.math.floatMax(f32)) max_error = @max(max_error, c.parent_error);
    }
    for (mesh.vertices) |v| try testing.expect(distance(v.position ++ [1]f32{0}, mesh.bounds) <= mesh.bounds[3]);

    const original = try gpa.alloc([3]u32, indices.len / 3);
    for (original, 0..) |*t, i| t.* = indices[i * 3 ..][0..3].*;
    const cut0 = try selection(gpa, mesh, @as(f32, 0), uniform);
    try testing.expectEqualSlices([3]u32, canonical(original), cut0);

    var last = cut0.len;
    for (0..9) |k| {
        const e = mesh.clusters[(mesh.clusters.len - 1) * (8 - k) / 8].parent_error;
        const t = if (e < max_error) e else 2 * max_error;
        for ([_]f32{ std.math.nextAfter(f32, t, 0), t }) |threshold| {
            const cut = try selection(gpa, mesh, threshold, uniform);
            try expectClosed(gpa, cut);
            try testing.expect(cut.len <= last);
            last = cut.len;
        }
    }
    try testing.expect(last < original.len);

    for ([_]math.Vec3{ .{ 15, 3, 0 }, .{ 40, 5, 10 }, .{ 300, 20, 0 } }) |eye| {
        const view: View = .{ .planes = undefined, .eye = eye, .proj_px = proj_px, .threshold_px = 1, .near = 0.1 };
        const cut = try selection(gpa, mesh, view, fromEye);
        try expectClosed(gpa, cut);
        try testing.expect(cut.len < original.len and cut.len >= last);
    }
}

test "early stop gives the same pairs as the full walk" {
    const bake = @import("bake");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const vertices, const indices = try torus(gpa, 64);
    const mesh = try baked.read((try bake.bake(gpa, .{ .vertices = vertices, .indices = indices })).blob);
    const bounds = try clusterBounds(gpa, mesh);

    var instances: std.ArrayList(Instance) = .empty;
    var rng: std.Random.DefaultPrng = .init(1);
    const random = rng.random();
    for (0..2000) |_| {
        const d = 2 * std.math.pow(f32, 1000, random.float(f32));
        const a = random.float(f32) * 2 * std.math.pi;
        try instances.append(gpa, .{
            .position = .{ d * @cos(a), random.float(f32) * 10 - 5, d * @sin(a) },
            .scale = 0.25 + random.float(f32) * 2,
            .rotation = math.axisAngle(math.normalize(.{ random.float(f32) - 0.5, 1, random.float(f32) - 0.5 }), random.float(f32) * 6),
        });
    }
    const eye: math.Vec3 = .{ 0, 2, 0 };
    const vp = math.mul(math.perspective(std.math.pi / 3.0, 16.0 / 9.0, 0.1), math.lookAt(eye, .{ 1, 1, 0.3 }, .{ 0, 1, 0 }));
    for ([_]f32{ 0.5, 1, 4, 30 }, [_]f32{ 0, 0.05, 0.05, 0 }) |threshold, relax| {
        const view: View = .{ .planes = math.frustumPlanes(vp), .eye = eye, .proj_px = proj_px, .threshold_px = threshold, .relax = relax, .near = 0.1 };
        var full: u32 = 0;
        var visible: u32 = 0;
        for (instances.items) |inst| if (cull.visible(view.planes, mesh.bounds, inst)) {
            visible += 1;
            for (mesh.clusters, bounds) |c, b| full += @intFromBool(drawn(view, inst, c) and kept(view, inst, b));
        };
        try testing.expect(visible > 100 and visible < instances.items.len);
        try testing.expect(full > visible);
        try testing.expectEqual(full, countPairs(view, mesh, .{}, bounds, instances.items));
    }
}

test "cluster spheres hold their vertices and cones reject only clusters facing away whole" {
    const bake = @import("bake");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const vertices, const indices = try torus(gpa, 64);
    const mesh = try baked.read((try bake.bake(gpa, .{ .vertices = vertices, .indices = indices })).blob);
    const bounds = try clusterBounds(gpa, mesh);
    const everything: [6]math.Vec4 = @splat(.{ 0, 0, 0, 1 });
    var rng: std.Random.DefaultPrng = .init(2);
    const random = rng.random();
    var rejected: usize = 0;
    var cones: usize = 0;
    for (mesh.clusters, bounds) |c, b| {
        const tris = mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3];
        for (tris) |i| try testing.expect(math.length(@as(math.Vec3, mesh.vertices[i].position) - @as(math.Vec3, b.sphere[0..3].*)) <= b.sphere[3]);
        cones += @intFromBool(b.cone[3] < 1);
        for (0..64) |_| {
            const dir = math.normalize(.{ random.float(f32) - 0.5, random.float(f32) - 0.5, random.float(f32) - 0.5 });
            const eye = dir * @as(math.Vec3, @splat(2 + random.float(f32) * 50));
            if (kept(.{ .planes = everything, .eye = eye, .proj_px = proj_px, .threshold_px = 1, .near = 0.1 }, identity, b)) continue;
            rejected += 1;
            for (0..c.triangleCount()) |t| if (triangleNormal(mesh, tris[t * 3 ..][0..3].*)) |n| {
                try testing.expect(math.dot(n, @as(math.Vec3, mesh.vertices[tris[t * 3]].position) - eye) > 0);
            };
        }
    }
    try testing.expect(cones > mesh.clusters.len / 4 and rejected > 0);
}

test "open leaves keep their area as they simplify" {
    const bake = @import("bake");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const n = 4000;
    const vertices = try gpa.alloc(baked.Vertex, n * 4);
    const indices = try gpa.alloc(u32, n * 6);
    var rng: std.Random.DefaultPrng = .init(3);
    const random = rng.random();
    for (0..n) |q| {
        const centre: math.Vec3 = .{ random.float(f32) * 4, random.float(f32) * 4, random.float(f32) * 4 };
        const normal = math.normalize(.{ random.float(f32) - 0.5, random.float(f32) - 0.5, random.float(f32) - 0.5 });
        const u = math.normalize(math.cross(normal, if (@abs(normal[1]) < 0.9) math.Vec3{ 0, 1, 0 } else .{ 1, 0, 0 }));
        const v = math.cross(normal, u);
        for ([_][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } }, 0..) |c, k| {
            vertices[q * 4 + k] = .{ .position = centre + (u * @as(math.Vec3, @splat(c[0] * 0.05))) + (v * @as(math.Vec3, @splat(c[1] * 0.05))), .normal = normal };
        }
        const b: u32 = @intCast(q * 4);
        @memcpy(indices[q * 6 ..][0..6], &[_]u32{ b, b + 1, b + 2, b, b + 2, b + 3 });
    }
    const leaf: baked.Material = .{ .two_sided = 1, .alpha_cutoff = 0.5 };
    const mesh = try baked.read((try bake.bake(gpa, .{ .vertices = vertices, .indices = indices, .materials = &.{leaf} })).blob);

    const original = try gpa.alloc([3]u32, n * 2);
    for (original, 0..) |*t, i| t.* = indices[i * 3 ..][0..3].*;
    try testing.expectEqualSlices([3]u32, canonical(original), try selection(gpa, mesh, @as(f32, 0), uniform));

    const full = area(mesh, try selection(gpa, mesh, @as(f32, 0), uniform));
    var k = mesh.clusters.len;
    while (k > 0) {
        k -= 1;
        const cut = try selection(gpa, mesh, mesh.clusters[k].parent_error, uniform);
        if (cut.len * 5 > original.len) continue;
        try testing.expect(area(mesh, cut) > 0.7 * full);
        break;
    } else return error.NeverCoarseEnough;
}

test "a mesh with parts is walked as if they were written out" {
    const bake = @import("bake");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const vertices, const indices = try torus(gpa, 32);
    const half = @sqrt(0.5);
    const parted: bake.Input = .{
        .vertices = vertices,
        .indices = indices,
        .parts = &.{.{ .triangles = @intCast(indices.len / 3) }},
        .places = &.{
            .{ .position = .{ 20, 1, 0 }, .scale = 2, .rotation = .{ 0, half, 0, half }, .part = 0 },
            .{ .position = .{ -9, 0, 3 }, .scale = 0.5, .rotation = .{ half, 0, 0, half }, .part = 0 },
        },
    };
    const mesh = try baked.read((try bake.bake(gpa, parted)).blob);
    const walk = try walkOf(gpa, mesh);
    try testing.expectEqual(2 * mesh.part_clusters.len, walk.clusters.len);
    try testing.expectEqual(walk.clusters.len, walk.places.len);
    const whole = try bake.unfolded(gpa, parted);
    var middle: [2][3]f64 = @splat(@splat(0));
    for (whole.indices) |i| for (&middle[0], whole.vertices[i].position) |*m, x| {
        m.* += x;
    };
    var last = std.math.floatMax(f32);
    for (walk.clusters, walk.bounds, walk.places) |c, b, place| {
        try testing.expect(c.parent_error <= last);
        last = c.parent_error;
        try testing.expect(distance(c.self_sphere, c.parent_sphere) + c.self_sphere[3] <= c.parent_sphere[3] * 1.0001);
        try testing.expect(distance(c.self_sphere, mesh.bounds) + c.self_sphere[3] <= mesh.bounds[3] * 1.0001);
        for (mesh.part_indices[c.index_offset..][0 .. 3 * c.triangleCount()]) |i| {
            const at = place.point(mesh.part_vertices[i].position);
            try testing.expect(distance(at ++ [1]f32{0}, b.sphere) <= b.sphere[3] * 1.0001);
            if (c.self_error == 0) for (&middle[1], at) |*m, x| {
                m.* += x;
            };
        }
    }
    for (middle[0], middle[1]) |a, b| try testing.expectApproxEqAbs(a / @as(f64, @floatFromInt(whole.indices.len)), b / @as(f64, @floatFromInt(whole.indices.len)), 1e-4);
}

fn area(mesh: baked.Mesh, tris: []const [3]u32) f32 {
    var sum: f32 = 0;
    for (tris) |t| {
        const a: math.Vec3 = mesh.vertices[t[0]].position;
        const b: math.Vec3 = mesh.vertices[t[1]].position;
        const c: math.Vec3 = mesh.vertices[t[2]].position;
        sum += math.length(math.cross(b - a, c - a)) / 2;
    }
    return sum;
}

test "minimum detail diameter is opt-in and respects projection and scale" {
    var mesh = std.mem.zeroes(baked.Mesh);
    mesh.bounds = .{ 0, 0, 0, 1 };
    var view: View = .{ .planes = undefined, .eye = .{ 0, 0, 500 }, .proj_px = 1000, .threshold_px = 1, .near = 0.1 };
    const detail: Far = .{ .minimum_px = 4 };
    try testing.expect(farClass(view, mesh, detail, identity).clusters);
    view.proj_px = 999;
    const small = farClass(view, mesh, detail, identity);
    try testing.expect(!small.clusters and !small.voxels);
    try testing.expect(farClass(view, mesh, .{}, identity).clusters);
    var large = identity;
    large.scale = 2;
    try testing.expect(farClass(view, mesh, detail, large).clusters);
}

test "voxel levels obey the view footprint independently of the mesh switch" {
    var mesh = std.mem.zeroes(baked.Mesh);
    var levels = std.mem.zeroes([3]baked.VoxelLevel);
    levels[0].voxel_size = 1;
    levels[0].dims = .{ 16, 16, 16 };
    mesh.voxel_levels = &levels;
    const view: View = .{ .planes = undefined, .eye = .{ 0, 0, 800 }, .proj_px = 1000, .threshold_px = 1, .near = 0.1 };
    const beyond = farClass(view, mesh, .{ .handover = 500, .landmark = true }, identity);
    try testing.expect(beyond.clusters and !beyond.voxels and beyond.dither == 0);
    try testing.expect(!farClass(view, mesh, .{ .handover = 500 }, identity).voxels);
    try testing.expectEqual(0, farClass(view, mesh, .{ .voxel_limit_px = 2 }, identity).level);
    try testing.expectEqual(1, farClass(view, mesh, .{ .voxel_limit_px = 2.5 }, identity).level);
    try testing.expect(farClass(view, mesh, .{ .voxel_limit_px = 3, .switch_px = 18 }, identity).clusters);
}
