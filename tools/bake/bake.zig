//! Turns a triangle mesh with materials into the baked format (src/render/baked.zig): one cluster
//! hierarchy per material, built by meshoptimizer's clodBuild, merged and sorted for the selection walk,
//! and every texture with its mip chain.

const std = @import("std");
const baked = @import("baked");
const meshopt = @import("meshopt.zig");
const png = @import("png.zig");

pub const Texture = struct {
    image: png.Image,
    /// Colour data, filtered in linear light and marked sRGB; otherwise filtered as stored and marked linear.
    srgb: bool,
};

pub const Input = struct {
    /// Counter-clockwise seen from outside, unit normals.
    vertices: []const baked.Vertex,
    indices: []const u32,
    /// Material of each triangle, indexing `materials`; empty when every triangle uses material 0.
    triangle_materials: []const u32 = &.{},
    /// Texture indices refer to `textures`.
    materials: []const baked.Material = &.{.{}},
    textures: []const Texture = &.{},
};

pub const Result = struct {
    blob: []u8,
    /// Levels of simplification in the deepest material's hierarchy, the original geometry included.
    levels: u32,
};

/// Whether a material's simplified clusters grow their open borders to keep their area, which thin open
/// surfaces such as leaves need and other meshes must not get: two-sided and alpha-tested.
pub fn dilates(m: baked.Material) bool {
    return m.two_sided == 1 and m.alpha_cutoff > 0;
}

/// Bakes `input` into a blob that `baked.read` accepts. Deterministic: the same input gives the same bytes.
/// The caller owns `blob`.
pub fn bake(gpa: std.mem.Allocator, input: Input) !Result {
    const vertices = input.vertices;
    const indices = input.indices;
    const triangles = indices.len / 3;
    if (indices.len == 0 or indices.len % 3 != 0 or vertices.len >= std.math.maxInt(u32)) return error.InvalidMesh;
    for (indices) |i| if (i >= vertices.len) return error.InvalidMesh;
    for (vertices) |v| for (v.position ++ v.normal ++ [2]f32{ v.u, v.v }) |x| if (!std.math.isFinite(x)) return error.InvalidMesh;
    if (input.triangle_materials.len != 0 and input.triangle_materials.len != triangles) return error.InvalidMesh;
    if (input.materials.len == 0 or input.materials.len > 1 << 24) return error.InvalidMesh;
    for (input.triangle_materials) |m| if (m >= input.materials.len) return error.InvalidMesh;
    for (input.materials) |m| for ([_]u32{ m.base_color_texture, m.normal_texture, m.metallic_roughness_texture }) |t| {
        if (t != baked.no_texture and t >= input.textures.len) return error.InvalidMesh;
    };
    for (input.textures) |t| {
        const i = t.image;
        if (i.width == 0 or i.height == 0 or i.width > baked.max_texture_size or i.height > baked.max_texture_size) return error.InvalidTexture;
        if (i.pixels.len != @as(usize, i.width) * i.height * 4) return error.InvalidTexture;
    }

    var config = meshopt.clodDefaultConfig(baked.max_triangles);
    // Leaves share no vertices: 64 quads need 256 vertices, twice the default, to fill a cluster.
    config.max_vertices = meshopt.max_vertices_limit;
    // Dilation moves positions in place as it goes, so clodBuild gets a copy, fresh for each material.
    const work = try gpa.alloc(baked.Vertex, vertices.len);
    defer gpa.free(work);
    const locks = try seamLocks(gpa, input);
    defer gpa.free(locks);

    var out: Output = .{ .gpa = gpa, .original = vertices, .work = work };
    defer out.deinit();
    try out.vertices.appendSlice(gpa, vertices);
    var subset: std.ArrayList(u32) = .empty;
    defer subset.deinit(gpa);
    for (input.materials, 0..) |material, m| {
        subset.clearRetainingCapacity();
        for (0..triangles) |t| if (materialOf(input, t) == m) try subset.appendSlice(gpa, indices[t * 3 ..][0..3]);
        if (subset.items.len == 0) continue;
        @memcpy(work, vertices);
        config.simplify_dilate_borders = dilates(material);
        // Normals as simplification attributes, with the weight meshoptimizer's README and demo use. Texture
        // coordinates, where there are any, join them: [u, normal, v] are consecutive floats in a vertex.
        const uv = uvWeight(vertices, subset.items);
        const weights = [5]f32{ uv, 0.5, 0.5, 0.5, uv };
        out.material = @intCast(m);
        meshopt.clodBuild(config, .{
            .indices = subset.items.ptr,
            .index_count = subset.items.len,
            .vertex_count = vertices.len,
            .vertex_positions = &work[0].position,
            .vertex_positions_stride = @sizeOf(baked.Vertex),
            .vertex_attributes = if (uv > 0) @ptrCast(&work[0].u) else &work[0].normal,
            .vertex_attributes_stride = @sizeOf(baked.Vertex),
            .vertex_lock = locks.ptr,
            .attribute_weights = if (uv > 0) &weights else weights[1..4],
            .attribute_count = if (uv > 0) 5 else 3,
            // Keeps UV seams: by default clodBuild simplifies across attribute discontinuities.
            .attribute_protect_mask = if (uv > 0) 0b10001 else 0,
        }, &out, Output.callback);
        if (out.failed) return error.OutOfMemory;
    }

    const clusters = try gpa.alloc(baked.Cluster, out.clusters.items.len);
    defer gpa.free(clusters);
    for (out.clusters.items, clusters) |p, *c| {
        const parent = out.groups.items[p.group].simplified;
        const self = if (p.refined >= 0) out.groups.items[@intCast(p.refined)].simplified else p.bounds;
        c.* = .{
            .self_sphere = sphere(self),
            .parent_sphere = sphere(parent),
            .self_error = if (p.refined >= 0) self.@"error" else 0,
            .parent_error = parent.@"error",
            .index_offset = p.index_offset, // into `out.indices` until the indices are reordered below
            .triangle_count_material = baked.Cluster.pack(p.triangle_count, p.material),
        };
    }
    // Stable, so equal errors keep clodBuild's order and the bytes stay deterministic.
    std.mem.sort(baked.Cluster, clusters, {}, struct {
        fn greater(_: void, a: baked.Cluster, b: baked.Cluster) bool {
            return a.parent_error > b.parent_error;
        }
    }.greater);
    const sorted_indices = try gpa.alloc(u32, out.indices.items.len);
    defer gpa.free(sorted_indices);
    var next: u32 = 0;
    for (clusters) |*c| {
        const n = c.triangleCount() * 3;
        @memcpy(sorted_indices[next..][0..n], out.indices.items[c.index_offset..][0..n]);
        c.index_offset = next;
        next += n;
    }

    var textures: std.ArrayList(baked.Texture) = .empty;
    defer textures.deinit(gpa);
    var texels: std.ArrayList(u8) = .empty;
    defer texels.deinit(gpa);
    for (input.textures) |t| {
        const i = t.image;
        try textures.append(gpa, .{ .width = i.width, .height = i.height, .mip_count = baked.mipCount(i.width, i.height), .format = if (t.srgb) .rgba8_srgb else .rgba8_unorm, .offset = texels.items.len });
        try mipChain(gpa, &texels, t);
    }

    var levels: u32 = 0;
    for (out.groups.items) |g| levels = @max(levels, @as(u32, @intCast(g.depth)) + 1);
    return .{ .blob = try baked.write(gpa, .{
        .bounds = bounds(out.vertices.items, clusters),
        .vertices = out.vertices.items,
        .indices = sorted_indices,
        .clusters = clusters,
        .materials = input.materials,
        .textures = textures.items,
        .texture_data = texels.items,
    }), .levels = levels };
}

fn materialOf(input: Input, triangle: usize) u32 {
    return if (input.triangle_materials.len == 0) 0 else input.triangle_materials[triangle];
}

/// Locks every vertex whose position triangles of two materials share, so each material's hierarchy keeps
/// the seam where it is and no crack opens between them.
fn seamLocks(gpa: std.mem.Allocator, input: Input) ![]u8 {
    const many = std.math.maxInt(u32);
    var owner: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    defer owner.deinit(gpa);
    for (input.indices, 0..) |i, k| {
        const m = materialOf(input, k / 3);
        const e = try owner.getOrPut(gpa, @bitCast(input.vertices[i].position));
        if (!e.found_existing) e.value_ptr.* = m else if (e.value_ptr.* != m) e.value_ptr.* = many;
    }
    const locks = try gpa.alloc(u8, input.vertices.len);
    for (input.vertices, locks) |v, *l| l.* = if (owner.get(@bitCast(v.position)) == many) meshopt.vertex_lock else 0;
    return locks;
}

/// The texture coordinate weight meshoptimizer's README suggests, 1 / sqrt(mean texture area of a
/// triangle), so a triangle's worth of texture counts as much as its size in position; 0 without texture coordinates.
fn uvWeight(vertices: []const baked.Vertex, indices: []const u32) f32 {
    var area: f64 = 0;
    for (0..indices.len / 3) |t| {
        const a = vertices[indices[t * 3]];
        const b = vertices[indices[t * 3 + 1]];
        const c = vertices[indices[t * 3 + 2]];
        area += @abs((b.u - a.u) * (c.v - a.v) - (c.u - a.u) * (b.v - a.v)) / 2;
    }
    if (!(area > 0)) return 0;
    return @floatCast(1 / @sqrt(area / @as(f64, @floatFromInt(indices.len / 3))));
}

/// Appends every level of `t`, each a 2x2 box filter of the one before (the last row or column of an odd size dropped).
fn mipChain(gpa: std.mem.Allocator, texels: *std.ArrayList(u8), t: Texture) !void {
    var w = t.image.width;
    var h = t.image.height;
    var start = texels.items.len;
    try texels.appendSlice(gpa, t.image.pixels);
    for (1..baked.mipCount(w, h)) |_| {
        const nw = @max(1, w / 2);
        const nh = @max(1, h / 2);
        const next = texels.items.len;
        try texels.resize(gpa, next + @as(usize, nw) * nh * 4);
        const src = texels.items[start..next];
        const dst = texels.items[next..];
        for (0..nh) |y| for (0..nw) |x| for (0..4) |c| {
            var sum: f32 = 0;
            for ([_][2]usize{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |d| {
                const sx = @min(2 * x + d[0], w - 1);
                const sy = @min(2 * y + d[1], h - 1);
                const s = src[(sy * w + sx) * 4 + c];
                sum += if (t.srgb and c < 3) srgb_to_linear[s] else @as(f32, @floatFromInt(s)) / 255;
            }
            dst[(y * nw + x) * 4 + c] = if (t.srgb and c < 3) linearToSrgb(sum / 4) else @intFromFloat(@round(sum / 4 * 255));
        };
        start = next;
        w = nw;
        h = nh;
    }
}

const srgb_to_linear = blk: {
    @setEvalBranchQuota(1_000_000);
    var table: [256]f32 = undefined;
    for (&table, 0..) |*l, i| {
        const s = @as(f32, @floatFromInt(i)) / 255;
        l.* = if (s <= 0.04045) s / 12.92 else std.math.pow(f32, (s + 0.055) / 1.055, 2.4);
    }
    break :blk table;
};

fn linearToSrgb(l: f32) u8 {
    const s = if (l <= 0.0031308) l * 12.92 else 1.055 * std.math.pow(f32, l, 1.0 / 2.4) - 0.055;
    return @intFromFloat(@round(std.math.clamp(s, 0, 1) * 255));
}

/// A sphere around every vertex and every cluster sphere, centred on the vertices' bounding box.
fn bounds(vertices: []const baked.Vertex, clusters: []const baked.Cluster) [4]f32 {
    const V = @Vector(3, f32);
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for (vertices) |v| {
        lo = @min(lo, @as(V, v.position));
        hi = @max(hi, @as(V, v.position));
    }
    const centre = (lo + hi) * @as(V, @splat(0.5));
    var radius: f32 = 0;
    for (vertices) |v| radius = @max(radius, length(@as(V, v.position) - centre));
    for (clusters) |c| for ([_][4]f32{ c.self_sphere, c.parent_sphere }) |s| {
        radius = @max(radius, length(@as(V, s[0..3].*) - centre) + s[3]);
    };
    // Slack for rounding: the early stop needs every cluster's distance to the camera to stay at or beyond the mesh sphere's.
    return .{ centre[0], centre[1], centre[2], radius * 1.0001 };
}

fn length(v: @Vector(3, f32)) f32 {
    return @sqrt(@reduce(.Add, v * v));
}

fn sphere(b: meshopt.Bounds) [4]f32 {
    return .{ b.center[0], b.center[1], b.center[2], b.radius };
}

/// What clodBuild hands back, collected by its callback, over every material's build.
const Output = struct {
    gpa: std.mem.Allocator,
    groups: std.ArrayList(meshopt.Group) = .empty,
    clusters: std.ArrayList(Pending) = .empty,
    indices: std.ArrayList(u32) = .empty,
    original: []const baked.Vertex,
    /// What clodBuild sees; dilation moves its positions.
    work: []const baked.Vertex,
    /// The material being built.
    material: u32 = 0,
    /// The original vertices, then a copy of each vertex a cluster saw moved, one per cluster.
    vertices: std.ArrayList(baked.Vertex) = .empty,
    /// Within one cluster: original index to its copy.
    copies: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    /// An allocation failed inside the callback, which cannot return an error through C++.
    failed: bool = false,

    const Pending = struct { refined: c_int, group: u32, bounds: meshopt.Bounds, index_offset: u32, triangle_count: u32, material: u32 };

    fn deinit(o: *Output) void {
        o.groups.deinit(o.gpa);
        o.clusters.deinit(o.gpa);
        o.indices.deinit(o.gpa);
        o.vertices.deinit(o.gpa);
        o.copies.deinit(o.gpa);
    }

    /// Group ids run on across materials, so `refined` always names a group of the same build.
    fn callback(context: ?*anyopaque, group: meshopt.Group, clusters: [*]const meshopt.Cluster, count: usize) callconv(.c) c_int {
        const o: *Output = @ptrCast(@alignCast(context));
        const id: u32 = @intCast(o.groups.items.len);
        o.add(id, group, clusters[0..count]) catch {
            o.failed = true;
        };
        return @intCast(id);
    }

    fn add(o: *Output, id: u32, group: meshopt.Group, clusters: []const meshopt.Cluster) !void {
        try o.groups.append(o.gpa, group);
        for (clusters) |c| {
            try o.clusters.append(o.gpa, .{
                .refined = c.refined,
                .group = id,
                .bounds = c.bounds,
                .index_offset = @intCast(o.indices.items.len),
                .triangle_count = @intCast(c.index_count / 3),
                .material = o.material,
            });
            o.copies.clearRetainingCapacity();
            for (c.indices[0..c.index_count]) |i| {
                if (std.meta.eql(o.work[i].position, o.original[i].position)) {
                    try o.indices.append(o.gpa, i);
                    continue;
                }
                const copy = try o.copies.getOrPut(o.gpa, i);
                if (!copy.found_existing) {
                    copy.value_ptr.* = @intCast(o.vertices.items.len);
                    try o.vertices.append(o.gpa, o.work[i]);
                }
                try o.indices.append(o.gpa, copy.value_ptr.*);
            }
        }
    }
};

const testing = std.testing;

test "materials never share a cluster, and their seam stays closed" {
    // A 64 x 64 grid of quads in the plane, its left half material 0 and its right half material 1.
    const gpa = testing.allocator;
    const n = 64;
    var vertices: [(n + 1) * (n + 1)]baked.Vertex = undefined;
    for (0..n + 1) |y| for (0..n + 1) |x| {
        vertices[y * (n + 1) + x] = .{ .position = .{ @floatFromInt(x), @floatFromInt(y), 0 }, .normal = .{ 0, 0, 1 } };
    };
    var indices: [n * n * 6]u32 = undefined;
    var materials: [n * n * 2]u32 = undefined;
    for (0..n) |y| for (0..n) |x| {
        const a: u32 = @intCast(y * (n + 1) + x);
        @memcpy(indices[(y * n + x) * 6 ..][0..6], &[_]u32{ a, a + 1, a + n + 2, a, a + n + 2, a + n + 1 });
        @memset(materials[(y * n + x) * 2 ..][0..2], @intFromBool(x >= n / 2));
    };
    const result = try bake(gpa, .{ .vertices = &vertices, .indices = &indices, .triangle_materials = &materials, .materials = &.{ .{}, .{ .two_sided = 1 } } });
    defer gpa.free(result.blob);
    const mesh = try baked.read(result.blob);
    for (mesh.clusters) |c| for (mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3]) |i| {
        // Every triangle of material 0 lies left of the seam at x = 32, every one of material 1 right of it.
        const x = mesh.vertices[i].position[0];
        try testing.expect(if (c.material() == 0) x <= n / 2 else x >= n / 2);
    };
    // The coarsest form keeps every seam vertex: 65 of them in both halves' terminal clusters.
    var seam: std.AutoHashMapUnmanaged(u32, void) = .empty;
    defer seam.deinit(gpa);
    for (mesh.clusters) |c| if (c.parent_error == std.math.floatMax(f32)) for (mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3]) |i| {
        if (mesh.vertices[i].position[0] == n / 2) try seam.put(gpa, i, {});
    };
    try testing.expectEqual(@as(u32, n + 1), seam.count());
}

test "mip chains: box filtered, sRGB in linear light" {
    const gpa = testing.allocator;
    // 3x2, so level 1 is 1x1 and drops the last column; level 0 is copied as is.
    var pixels = [_]u8{ 0, 0, 0, 0, 255, 255, 255, 255, 9, 9, 9, 9, 255, 255, 255, 255, 0, 0, 0, 0, 9, 9, 9, 9 };
    var texels: std.ArrayList(u8) = .empty;
    defer texels.deinit(gpa);
    for ([_]bool{ false, true }) |srgb| try mipChain(gpa, &texels, .{ .image = .{ .width = 3, .height = 2, .pixels = &pixels }, .srgb = srgb });
    try testing.expectEqual(@as(usize, 2 * (24 + 4)), texels.items.len);
    try testing.expectEqualSlices(u8, &pixels, texels.items[0..24]);
    try testing.expectEqualSlices(u8, &.{ 128, 128, 128, 128 }, texels.items[24..28]);
    // Half black and half white is 0.5 in linear light, 188 in sRGB; alpha stays linear.
    try testing.expectEqualSlices(u8, &.{ 188, 188, 188, 128 }, texels.items[52..56]);
}

test "texture coordinates survive simplification" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // A bumpy torus as in src/render/lod.zig's test, with texture coordinates that wrap once each way, so
    // its two seams have their own vertices. Where any point of the surface should show its texture is known.
    const n = 96;
    const vertices = try gpa.alloc(baked.Vertex, (n + 1) * (n + 1));
    for (0..n + 1) |i| for (0..n + 1) |j| {
        const s = @as(f32, @floatFromInt(i)) / n;
        const t = @as(f32, @floatFromInt(j)) / n;
        const u = 2 * std.math.pi * s;
        const v = 2 * std.math.pi * t;
        const r = 1.5 + 0.15 * @sin(9 * u) * @cos(7 * v);
        vertices[i * (n + 1) + j] = .{
            .position = .{ (4 + r * @cos(v)) * @cos(u), r * @sin(v), (4 + r * @cos(v)) * @sin(u) },
            .normal = .{ @cos(v) * @cos(u), @sin(v), @cos(v) * @sin(u) },
            .u = s,
            .v = t,
        };
    };
    var indices: std.ArrayList(u32) = .empty;
    for (0..n) |i| for (0..n) |j| {
        const a: u32 = @intCast(i * (n + 1) + j);
        try indices.appendSlice(gpa, &.{ a, a + n + 1, a + n + 2, a, a + n + 2, a + 1 });
    };
    const mesh = try baked.read((try bake(gpa, .{ .vertices = vertices, .indices = indices.items })).blob);

    // For uniform cuts from full detail to the coarsest: how far each triangle's texture, at its centre, has
    // slid along the surface from where it belongs. The limit is a fraction of the cut's error, since an error
    // under a pixel then keeps the slide under a pixel too. Measured: 3.1 mm at full detail, which is the
    // original mesh's own interpolation; 0.17 times the error or less for every cut but the coarsest, a few
    // triangles around the whole torus, at 0.53. Without the texture coordinate weight: up to 0.95 times.
    const coarsest = mesh.clusters[0].self_error;
    for (0..9) |k| {
        const threshold = coarsest * @as(f32, @floatFromInt(k)) / 8;
        var worst: f32 = 0;
        for (mesh.clusters) |c| if (c.parent_error > threshold and c.self_error <= threshold) for (0..c.triangleCount()) |t| {
            const tri = mesh.indices[c.index_offset + t * 3 ..][0..3];
            var p: @Vector(3, f32) = @splat(0);
            var uv: @Vector(2, f32) = @splat(0);
            for (tri) |i| {
                p += mesh.vertices[i].position;
                uv += .{ mesh.vertices[i].u, mesh.vertices[i].v };
            }
            p /= @splat(3);
            uv /= @splat(3);
            const ring = @sqrt(p[0] * p[0] + p[2] * p[2]);
            const want: @Vector(2, f32) = .{ std.math.atan2(p[2], p[0]) / (2 * std.math.pi), std.math.atan2(p[1], ring - 4) / (2 * std.math.pi) };
            const d = uv - want;
            const wrapped = d - @round(d);
            worst = @max(worst, @sqrt(std.math.pow(f32, wrapped[0] * 2 * std.math.pi * ring, 2) + std.math.pow(f32, wrapped[1] * 2 * std.math.pi * 1.5, 2)));
        };
        try testing.expect(worst <= if (k == 0) 0.004 else 0.6 * threshold);
    }
}
