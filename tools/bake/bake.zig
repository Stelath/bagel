//! Turns a triangle mesh with materials into the baked format (src/render/baked.zig): one cluster
//! hierarchy per material, built by meshoptimizer's clodBuild, merged and sorted for the selection walk,
//! every texture with its mip chain, block-compressed (bc.zig), and the voxel form (voxel.zig).

const std = @import("std");
const builtin = @import("builtin");
const baked = @import("baked");
const bc = @import("bc.zig");
const meshopt = @import("meshopt.zig");
const png = @import("png.zig");
const voxel = @import("voxel.zig");

pub const Texture = struct {
    image: png.Image,
    /// Colour data, filtered in linear light and marked sRGB; otherwise filtered as stored and marked linear.
    srgb: bool,
};

/// What `Input.max_texture_size` is unless a game sets it.
pub const default_max_texture_size = 4096;
/// What `Input.foliage_error` is unless a game sets it.
pub const default_foliage_error = 1.5;

pub const Input = struct {
    /// Counter-clockwise seen from outside, unit normals.
    vertices: []const baked.Vertex,
    indices: []const u32,
    /// Material of each triangle, indexing `materials`; empty when every triangle uses material 0.
    triangle_materials: []const u32 = &.{},
    /// Texture indices refer to `textures`.
    materials: []const baked.Material = &.{.{}},
    textures: []const Texture = &.{},
    /// Textures wider or taller than this are halved with the mip chain's filter until they fit.
    max_texture_size: u32 = default_max_texture_size,
    /// A mesh with more triangles is simplified to about this many before its hierarchy is built; see `simplify`.
    triangle_budget: ?usize = null,
    /// The errors stored for clusters of foliage (`dilates`) are their own divided by this, so foliage switches to
    /// coarser levels sooner than the rest of the mesh: at 1.5, foliage drawn at one pixel of error shows up to 1.5.
    /// 1 bakes foliage like everything else.
    foliage_error: f32 = default_foliage_error,
    /// Only to time the voxel form for `Result.voxel_seconds`.
    io: ?std.Io = null,
    /// Keeps base colours' alpha though no alpha test reads it: a ground set's height (ground.zig).
    keep_alpha: bool = false,
};

pub const Result = struct {
    blob: []u8,
    /// Levels of simplification in the deepest material's hierarchy, the original geometry included.
    levels: u32,
    /// Triangles the hierarchy was built from: the input's, or what the budget left.
    triangles: usize,
    /// Set when the budget simplified the mesh.
    budget: ?Budget = null,
    /// Time spent building the voxel form; 0 without `Input.io`.
    voxel_seconds: f64 = 0,
    /// Per texture, the peak signal-to-noise ratio of its level 0 after compression.
    texture_psnr: []Psnr = &.{},
    /// Per material, the share of its full-detail area where its alpha test passes; null for a material with no
    /// alpha test or no triangles. At `opaque_share` or more it was baked opaque.
    alpha_shares: []?f32 = &.{},
    /// Per alpha-tested or foliage material, per level of its hierarchy after full detail, the area it covers
    /// there where its alpha test passes, against what full detail covers.
    coverage: []Coverage = &.{},

    pub fn deinit(r: Result, gpa: std.mem.Allocator) void {
        gpa.free(r.blob);
        gpa.free(r.texture_psnr);
        gpa.free(r.alpha_shares);
        gpa.free(r.coverage);
    }
};

/// Level `level` of a material's hierarchy is the clusters of its groups of that depth, with those of shallower
/// groups nothing replaces: one whole cut through it, as clodBuild simplifies it.
/// shortcut: area, not what a view sees: triangles that overlap count twice; rasterise views when a mesh needs it.
pub const Coverage = struct { material: u32, level: u32, share: f32 };

/// In dB, infinite where nothing was lost.
pub const Psnr = struct {
    /// Of the colour channels a shader reads together: red, green and blue of a base colour, red and green of
    /// a normal map, green and blue of metallic-roughness.
    colour: f64,
    /// Null when no alpha test reads it.
    alpha: ?f64,
};

pub const Budget = struct {
    /// The largest simplification error of any material, in mesh units.
    @"error": f32,
    /// Area kept by the materials whose borders dilate (leaves), as a fraction of their area before; null without any.
    leaf_area: ?f32,
};

/// Whether a material is foliage: two-sided and alpha-tested, as the file has it (scanned assets mark bark and
/// rock two-sided too). Its simplified clusters grow their open borders to keep their area, which thin open
/// surfaces such as leaves need and other meshes must not get, and the voxel form treats it as thin. A leaf whose
/// alpha test the bake drops keeps its cutoff negated until it is written, so it stays foliage.
pub fn dilates(m: baked.Material) bool {
    return m.two_sided == 1 and m.alpha_cutoff != 0;
}

/// An alpha-tested material whose alpha test passes over at least this share of its full-detail area is baked
/// opaque: the test costs every pixel it shades a texture read and a discard and would remove almost nothing.
pub const opaque_share = 0.995;

/// Bakes `input` into a blob that `baked.read` accepts. Deterministic: the same input gives the same bytes.
/// The caller frees the result with `Result.deinit`.
pub fn bake(gpa: std.mem.Allocator, source: Input) !Result {
    try validate(source);
    var config = meshopt.clodDefaultConfig(baked.max_triangles);
    // Leaves share no vertices: 64 quads need 256 vertices, twice the default, to fill a cluster.
    config.max_vertices = meshopt.max_vertices_limit;
    var budget: ?Simplified = null;
    defer if (budget) |b| b.deinit(gpa);
    var input = source;
    if (source.triangle_budget) |limit| if (source.indices.len / 3 > limit) {
        budget = try simplify(gpa, source, config, limit);
        input.vertices = budget.?.vertices;
        input.indices = budget.?.indices;
        input.triangle_materials = budget.?.triangle_materials;
    };
    const vertices = input.vertices;
    const triangles = input.indices.len / 3;

    var subset: std.ArrayList(u32) = .empty;
    defer subset.deinit(gpa);
    // Decided before anything reads the materials, so clusters, textures and voxels agree.
    const materials = try gpa.dupe(baked.Material, input.materials);
    defer gpa.free(materials);
    const alpha_shares = try gpa.alloc(?f32, materials.len);
    errdefer gpa.free(alpha_shares);
    for (materials, alpha_shares, 0..) |*m, *share, i| {
        share.* = null;
        if (m.alpha_cutoff == 0) continue;
        try materialTriangles(gpa, input, i, &subset);
        if (subset.items.len == 0) continue;
        const area = keptArea(vertices, subset.items, m.*, input.textures);
        share.* = @floatCast(area[1] / area[0]);
        // Negated rather than 0: nothing tests alpha below 0, and `dilates` still knows it for foliage.
        if (area[1] >= opaque_share * area[0]) m.alpha_cutoff = -m.alpha_cutoff;
    }
    input.materials = materials;

    // From the triangles the hierarchy starts from, the budget's if there is one: what the clusters show
    // nearest, before dilation moves any vertex.
    const voxel_start = if (input.io) |io| std.Io.Timestamp.now(io, .awake) else null;
    const voxels = try voxel.build(gpa, input);
    defer voxels.deinit(gpa);
    const voxel_seconds = if (voxel_start) |s| @as(f64, @floatFromInt(s.untilNow(input.io.?, .awake).toNanoseconds())) / 1e9 else 0;

    // Dilation moves positions in place as it goes, so clodBuild gets a copy, fresh for each material.
    const work = try gpa.alloc(baked.Vertex, vertices.len);
    defer gpa.free(work);
    const locks = try seamLocks(gpa, input);
    defer gpa.free(locks);

    var out: Output = .{ .gpa = gpa, .original = vertices, .work = work };
    defer out.deinit();
    try out.vertices.appendSlice(gpa, vertices);
    for (input.materials, 0..) |material, m| {
        try materialTriangles(gpa, input, m, &subset);
        if (subset.items.len == 0) continue;
        @memcpy(work, vertices);
        config.simplify_dilate_borders = dilates(material);
        const weights = attributeWeights(vertices, subset.items);
        out.material = @intCast(m);
        meshopt.clodBuild(config, clodMesh(work, subset.items, locks, &weights), &out, Output.callback);
        if (out.failed) return error.OutOfMemory;
    }

    const clusters = try gpa.alloc(baked.Cluster, out.clusters.items.len);
    defer gpa.free(clusters);
    for (out.clusters.items, clusters) |p, *c| {
        const parent = out.groups.items[p.group].simplified;
        const self = if (p.refined >= 0) out.groups.items[@intCast(p.refined)].simplified else p.bounds;
        // A material's clusters are all of its own hierarchy, so scaling every error of one keeps a parent's at
        // least its children's and each group's error the same where it is a parent and where it is replaced.
        const scale = if (dilates(input.materials[p.material])) input.foliage_error else 1;
        c.* = .{
            .self_sphere = sphere(self),
            .parent_sphere = sphere(parent),
            .self_error = if (p.refined >= 0) self.@"error" / scale else 0,
            .parent_error = if (parent.@"error" == std.math.floatMax(f32)) parent.@"error" else parent.@"error" / scale,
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
    const psnr = try gpa.alloc(Psnr, input.textures.len);
    errdefer gpa.free(psnr);
    const uses = try textureUses(gpa, input);
    defer gpa.free(uses);
    for (input.textures, uses, psnr) |t, use, *p| {
        const i = try reduce(gpa, t, input.max_texture_size);
        defer if (i.pixels.ptr != t.image.pixels.ptr) gpa.free(i.pixels);
        // Blocks need a whole number of them in level 0.
        const format = if (i.width % 4 == 0 and i.height % 4 == 0) use.format else if (t.srgb) baked.Format.rgba8_srgb else .rgba8_unorm;
        try textures.append(gpa, .{ .width = i.width, .height = i.height, .mip_count = baked.mipCount(i.width, i.height), .format = format, .offset = texels.items.len });
        const sse = try mipChain(gpa, &texels, i, t.srgb, format, use.encoding);
        const n: f64 = @floatFromInt(@as(u64, i.width) * i.height);
        const read: [4]bool = if (format == .bc5_unorm) .{ true, true, false, false } else use.encoding.channels;
        var colour: f64 = 0;
        var channels: f64 = 0;
        for (sse[0..3], read[0..3]) |e, r| if (r) {
            colour += @floatFromInt(e);
            channels += 1;
        };
        p.* = .{ .colour = decibels(colour / (n * channels)), .alpha = if (read[3]) decibels(@as(f64, @floatFromInt(sse[3])) / n) else null };
    }

    const coverage = try coverageByLevel(gpa, input, &out);
    errdefer gpa.free(coverage);

    var levels: u32 = 0;
    for (out.groups.items) |g| levels = @max(levels, @as(u32, @intCast(g.depth)) + 1);
    // A leaf that lost its alpha test keeps the cutoff negated, which the lighting reads as foliage still.
    for (materials) |*m| if (m.two_sided == 0) {
        m.alpha_cutoff = @max(m.alpha_cutoff, 0);
    };
    return .{ .blob = try baked.write(gpa, .{
        .bounds = bounds(out.vertices.items, clusters),
        .vertices = out.vertices.items,
        .indices = sorted_indices,
        .clusters = clusters,
        .materials = input.materials,
        .textures = textures.items,
        .texture_data = texels.items,
        .voxel_levels = voxels.levels,
        .bricks = voxels.bricks,
        .voxels = voxels.voxels,
    }), .levels = levels, .triangles = triangles, .budget = if (budget) |b| b.budget else null, .voxel_seconds = voxel_seconds, .texture_psnr = psnr, .alpha_shares = alpha_shares, .coverage = coverage };
}

/// `Result.coverage`, from the hierarchies in `out`.
fn coverageByLevel(gpa: std.mem.Allocator, input: Input, out: *const Output) ![]Coverage {
    const kept = try gpa.alloc(f64, out.clusters.items.len);
    defer gpa.free(kept);
    for (out.clusters.items, kept) |p, *k| {
        k.* = keptArea(out.vertices.items, out.indices.items[p.index_offset..][0 .. p.triangle_count * 3], input.materials[p.material], input.textures)[1];
    }
    var coverage: std.ArrayList(Coverage) = .empty;
    errdefer coverage.deinit(gpa);
    for (input.materials, 0..) |m, i| {
        if (m.alpha_cutoff == 0 and !dilates(m)) continue;
        var deepest: ?u32 = null;
        for (out.clusters.items) |p| if (p.material == i) {
            const depth: u32 = @intCast(out.groups.items[p.group].depth);
            deepest = @max(deepest orelse 0, depth);
        };
        var full: f64 = 0;
        for (0..(deepest orelse continue) + 1) |level| {
            var area: f64 = 0;
            for (out.clusters.items, kept) |p, k| if (p.material == i) {
                const g = out.groups.items[p.group];
                if (g.depth == level or (g.depth < level and g.simplified.@"error" == std.math.floatMax(f32))) area += k;
            };
            if (level == 0) full = area else try coverage.append(gpa, .{ .material = @intCast(i), .level = @intCast(level), .share = @floatCast(if (full > 0) area / full else 0) });
        }
    }
    return coverage.toOwnedSlice(gpa);
}

fn decibels(mse: f64) f64 {
    return 10 * std.math.log10(255 * 255 / mse);
}

/// How a texture is stored, from what the materials read it as.
const Use = struct { format: baked.Format, encoding: bc.Use = .{} };

/// Each texture's `Use`. A base colour is sRGB BC7, its alpha read only by an alpha test; a normal map BC5 (x
/// and y); metallic-roughness linear BC7 of green and blue; a texture no material reads BC7 of its colour space.
fn textureUses(gpa: std.mem.Allocator, input: Input) ![]Use {
    const uses = try gpa.alloc(Use, input.textures.len);
    errdefer gpa.free(uses);
    const read = try gpa.alloc(bool, input.textures.len);
    defer gpa.free(read);
    @memset(read, false);
    for (uses, input.textures) |*u, t| u.* = .{ .format = if (t.srgb) .bc7_srgb else .bc7_unorm };
    for (input.materials) |m| {
        const fields = [_]struct { u32, baked.Format }{ .{ m.base_color_texture, .bc7_srgb }, .{ m.normal_texture, .bc5_unorm }, .{ m.metallic_roughness_texture, .bc7_unorm } };
        for (fields, 0..) |f, k| if (f[0] != baked.no_texture) {
            // validate checked the colour space; one image read as both normal and metallic-roughness cannot be both.
            const u = &uses[f[0]];
            if (!read[f[0]]) u.* = .{ .format = f[1], .encoding = .{ .channels = if (k == 2) .{ false, true, true, false } else .{ true, true, true, false } } };
            if (read[f[0]] and u.format != f[1]) return error.InvalidTexture;
            read[f[0]] = true;
            if (k == 0 and input.keep_alpha) u.encoding.channels[3] = true;
            if (k == 0 and m.alpha_cutoff > 0 and u.encoding.alpha_threshold == null) {
                // The shader discards where alpha times the factor's alpha is below the cutoff.
                const t = if (m.base_color_factor[3] > 0) m.alpha_cutoff / m.base_color_factor[3] else 1;
                u.encoding.alpha_threshold = @intFromFloat(std.math.clamp(@ceil(t * 255), 1, 255));
                u.encoding.channels[3] = true;
            }
        };
    }
    return uses;
}

fn validate(input: Input) !void {
    const vertices = input.vertices;
    const indices = input.indices;
    const triangles = indices.len / 3;
    if (indices.len == 0 or indices.len % 3 != 0 or vertices.len >= std.math.maxInt(u32)) return error.InvalidMesh;
    for (indices) |i| if (i >= vertices.len) return error.InvalidMesh;
    for (vertices) |v| for (v.position ++ v.normal ++ [2]f32{ v.u, v.v }) |x| if (!std.math.isFinite(x)) return error.InvalidMesh;
    if (input.triangle_materials.len != 0 and input.triangle_materials.len != triangles) return error.InvalidMesh;
    if (input.materials.len == 0 or input.materials.len > 1 << 24) return error.InvalidMesh;
    for (input.triangle_materials) |m| if (m >= input.materials.len) return error.InvalidMesh;
    for (input.materials) |m| if (!(m.alpha_cutoff >= 0 and m.alpha_cutoff <= 1)) return error.InvalidMesh;
    for (input.materials) |m| for ([_]u32{ m.base_color_texture, m.normal_texture, m.metallic_roughness_texture }, 0..) |t, k| {
        if (t != baked.no_texture and t >= input.textures.len) return error.InvalidMesh;
        // Base colour is sRGB, normal maps and metallic-roughness linear.
        if (t != baked.no_texture and input.textures[t].srgb != (k == 0)) return error.InvalidTexture;
    };
    for (input.textures) |t| {
        const i = t.image;
        if (i.width == 0 or i.height == 0 or i.width > baked.max_texture_size or i.height > baked.max_texture_size) return error.InvalidTexture;
        if (i.pixels.len != @as(usize, i.width) * i.height * 4) return error.InvalidTexture;
    }
    if (input.max_texture_size == 0 or input.triangle_budget == 0 or !(input.foliage_error > 0 and std.math.isFinite(input.foliage_error))) return error.InvalidMesh;
}

fn materialOf(input: Input, triangle: usize) u32 {
    return if (input.triangle_materials.len == 0) 0 else input.triangle_materials[triangle];
}

/// The indices of material `m`'s triangles, into `subset`.
fn materialTriangles(gpa: std.mem.Allocator, input: Input, m: usize, subset: *std.ArrayList(u32)) !void {
    subset.clearRetainingCapacity();
    for (0..input.indices.len / 3) |t| if (materialOf(input, t) == m) try subset.appendSlice(gpa, input.indices[t * 3 ..][0..3]);
}

/// Normals as simplification attributes, with the weight meshoptimizer's README and demo use. Texture
/// coordinates, where there are any, join them: [u, normal, v] are consecutive floats in a vertex.
fn attributeWeights(vertices: []const baked.Vertex, indices: []const u32) [5]f32 {
    const uv = uvWeight(vertices, indices);
    return .{ uv, 0.5, 0.5, 0.5, uv };
}

/// One material's triangles `subset` as clodBuild and clodSimplify take them, with positions from `work`.
fn clodMesh(work: []const baked.Vertex, subset: []const u32, locks: []const u8, weights: *const [5]f32) meshopt.Mesh {
    const uv = weights[0] > 0;
    return .{
        .indices = subset.ptr,
        .index_count = subset.len,
        .vertex_count = work.len,
        .vertex_positions = &work[0].position,
        .vertex_positions_stride = @sizeOf(baked.Vertex),
        .vertex_attributes = if (uv) @ptrCast(&work[0].u) else &work[0].normal,
        .vertex_attributes_stride = @sizeOf(baked.Vertex),
        .vertex_lock = locks.ptr,
        .attribute_weights = if (uv) weights else weights[1..4],
        .attribute_count = if (uv) 5 else 3,
        // Keeps UV seams: by default clodBuild simplifies across attribute discontinuities.
        .attribute_protect_mask = if (uv) 0b10001 else 0,
    };
}

const Simplified = struct {
    vertices: []baked.Vertex,
    indices: []u32,
    triangle_materials: []u32,
    budget: Budget,

    fn deinit(s: Simplified, gpa: std.mem.Allocator) void {
        gpa.free(s.vertices);
        gpa.free(s.indices);
        gpa.free(s.triangle_materials);
    }
};

/// `input` simplified to about `limit` triangles, each material to its share by triangle count, as one of the
/// hierarchy's own steps would: the same settings, attribute weights, seam locks and protection, and border
/// dilation for the materials that get it. Vertices no triangle uses any more are dropped.
fn simplify(gpa: std.mem.Allocator, input: Input, config: meshopt.Config, limit: usize) !Simplified {
    const triangles = input.indices.len / 3;
    const work = try gpa.dupe(baked.Vertex, input.vertices);
    defer gpa.free(work);
    const locks = try seamLocks(gpa, input);
    defer gpa.free(locks);
    var indices: std.ArrayList(u32) = .empty;
    defer indices.deinit(gpa);
    var materials: std.ArrayList(u32) = .empty;
    defer materials.deinit(gpa);
    var subset: std.ArrayList(u32) = .empty;
    defer subset.deinit(gpa);
    var budget: Budget = .{ .@"error" = 0, .leaf_area = null };
    var leaf_area: [2]f64 = .{ 0, 0 };
    for (input.materials, 0..) |material, m| {
        try materialTriangles(gpa, input, m, &subset);
        if (subset.items.len == 0) continue;
        var c = config;
        c.simplify_dilate_borders = dilates(material);
        const weights = attributeWeights(input.vertices, subset.items);
        const target = @max(1, limit * (subset.items.len / 3) / triangles) * 3;
        const start = indices.items.len;
        try indices.resize(gpa, start + subset.items.len);
        var err: f32 = 0;
        const count = meshopt.clodSimplify(c, clodMesh(work, subset.items, locks, &weights), target, indices.items[start..].ptr, &err);
        indices.shrinkRetainingCapacity(start + count);
        try materials.appendNTimes(gpa, @intCast(m), count / 3);
        budget.@"error" = @max(budget.@"error", err);
        if (c.simplify_dilate_borders) {
            leaf_area[0] += surfaceArea(input.vertices, subset.items);
            leaf_area[1] += surfaceArea(work, indices.items[start..]);
        }
    }
    if (leaf_area[0] > 0) budget.leaf_area = @floatCast(leaf_area[1] / leaf_area[0]);

    const remap = try gpa.alloc(u32, work.len);
    defer gpa.free(remap);
    @memset(remap, std.math.maxInt(u32));
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    defer vertices.deinit(gpa);
    for (indices.items) |*i| {
        if (remap[i.*] == std.math.maxInt(u32)) {
            remap[i.*] = @intCast(vertices.items.len);
            try vertices.append(gpa, work[i.*]);
        }
        i.* = remap[i.*];
    }
    const kept = try vertices.toOwnedSlice(gpa);
    errdefer gpa.free(kept);
    const kept_indices = try indices.toOwnedSlice(gpa);
    errdefer gpa.free(kept_indices);
    return .{ .vertices = kept, .indices = kept_indices, .triangle_materials = try materials.toOwnedSlice(gpa), .budget = budget };
}

/// The area of `indices`' triangles, and how much of it `m`'s alpha test keeps: all of it without one. Each
/// triangle is sampled at up to 64 equal-area points, about two texels apart, as the shader reads the base colour's
/// level 0 (bilinear, repeating, alpha times the factor's against the cutoff).
fn keptArea(vertices: []align(1) const baked.Vertex, indices: []align(1) const u32, m: baked.Material, textures: []const Texture) [2]f64 {
    var sum: [2]f64 = .{ 0, 0 };
    for (0..indices.len / 3) |t| {
        const area = surfaceArea(vertices, indices[t * 3 ..][0..3]);
        sum[0] += area;
        if (m.alpha_cutoff == 0) {
            sum[1] += area;
            continue;
        }
        if (m.base_color_texture == baked.no_texture) {
            if (m.base_color_factor[3] >= m.alpha_cutoff) sum[1] += area;
            continue;
        }
        const image = textures[m.base_color_texture].image;
        const size: [2]f32 = .{ @floatFromInt(image.width), @floatFromInt(image.height) };
        const c = [3]baked.Vertex{ vertices[indices[t * 3]], vertices[indices[t * 3 + 1]], vertices[indices[t * 3 + 2]] };
        var longest: f32 = 0;
        for (0..3) |k| {
            const a = c[k];
            const b = c[(k + 1) % 3];
            longest = @max(longest, std.math.hypot((b.u - a.u) * size[0], (b.v - a.v) * size[1]));
        }
        const n: u32 = @intFromFloat(std.math.clamp(@ceil(longest / 2), 1, 8));
        const nf: f32 = @floatFromInt(n);
        var passing: u32 = 0;
        // The centres of the n^2 equal triangles that cutting each edge in n makes.
        for (0..n) |i| for (0..n - i) |j| for (0..2) |half| {
            if (half == 1 and i + j + 1 >= n) continue;
            const o: f32 = if (half == 0) 1.0 / 3.0 else 2.0 / 3.0;
            const a = (@as(f32, @floatFromInt(i)) + o) / nf;
            const b = (@as(f32, @floatFromInt(j)) + o) / nf;
            const g = 1 - a - b;
            const alpha = bilinearAlpha(image, g * c[0].u + a * c[1].u + b * c[2].u, g * c[0].v + a * c[1].v + b * c[2].v);
            passing += @intFromBool(alpha * m.base_color_factor[3] >= m.alpha_cutoff);
        };
        sum[1] += area * @as(f64, @floatFromInt(passing)) / (nf * nf);
    }
    return sum;
}

/// Alpha at (`u`, `v`), 0 to 1, filtered bilinearly between texel centres, repeating.
fn bilinearAlpha(image: png.Image, u: f32, v: f32) f32 {
    const x = u * @as(f32, @floatFromInt(image.width)) - 0.5;
    const y = v * @as(f32, @floatFromInt(image.height)) - 0.5;
    const x0 = @floor(x);
    const y0 = @floor(y);
    var sum: f32 = 0;
    for ([_][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |d| {
        const wx = if (d[0] == 0) 1 - (x - x0) else x - x0;
        const wy = if (d[1] == 0) 1 - (y - y0) else y - y0;
        const ix: usize = @intCast(@mod(@as(i64, @intFromFloat(x0 + d[0])), image.width));
        const iy: usize = @intCast(@mod(@as(i64, @intFromFloat(y0 + d[1])), image.height));
        sum += wx * wy * @as(f32, @floatFromInt(image.pixels[(iy * image.width + ix) * 4 + 3]));
    }
    return sum / 255;
}

fn surfaceArea(vertices: []align(1) const baked.Vertex, indices: []align(1) const u32) f64 {
    const V = @Vector(3, f32);
    var sum: f64 = 0;
    for (0..indices.len / 3) |t| {
        const a: V = vertices[indices[t * 3]].position;
        const b: V = vertices[indices[t * 3 + 1]].position;
        const c: V = vertices[indices[t * 3 + 2]].position;
        const e = b - a;
        const f = c - a;
        sum += length(.{ e[1] * f[2] - e[2] * f[1], e[2] * f[0] - e[0] * f[2], e[0] * f[1] - e[1] * f[0] }) / 2;
    }
    return sum;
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

/// Appends every level of `image` in `format`, each a 2x2 box filter of the one before (the last row or column of
/// an odd size dropped). With an alpha threshold, each level's alpha is scaled so as many of its texels pass the
/// alpha test as do in level 0 (Castaño 2010, "Computing Alpha Mipmaps"); the next level is filtered from the
/// unscaled one. Returns level 0's squared error per channel, all 0 when it is stored uncompressed.
fn mipChain(gpa: std.mem.Allocator, texels: *std.ArrayList(u8), image: png.Image, srgb: bool, format: baked.Format, use: bc.Use) ![4]u64 {
    const alpha_threshold = use.alpha_threshold;
    var w = image.width;
    var h = image.height;
    var level = image.pixels;
    defer if (level.ptr != image.pixels.ptr) gpa.free(level);
    const out = try gpa.alloc(u8, level.len);
    defer gpa.free(out);
    var sse: [4]u64 = @splat(0);
    const passing = if (alpha_threshold) |t| countPassing(level, t, 255) else 0;
    for (0..baked.mipCount(w, h)) |k| {
        if (k > 0) {
            const next = try gpa.alloc(u8, @as(usize, @max(1, w / 2)) * @max(1, h / 2) * 4);
            halve(level, w, h, next, srgb);
            if (level.ptr != image.pixels.ptr) gpa.free(level);
            level = next;
            w = @max(1, w / 2);
            h = @max(1, h / 2);
        }
        const texture = out[0..level.len];
        @memcpy(texture, level);
        if (alpha_threshold) |t| if (k > 0) scaleAlpha(texture, t, passing, image.pixels.len / 4);
        if (!format.compressed()) {
            try texels.appendSlice(gpa, texture);
            continue;
        }
        const start = texels.items.len;
        try texels.resize(gpa, start + @as(usize, (w + 3) / 4) * ((h + 3) / 4) * 16);
        const e = bc.encodeLevel(format, texture, w, h, texels.items[start..], use);
        if (k == 0) sse = e;
    }
    return sse;
}

/// Texels of `pixels` whose alpha, scaled by `scale` / 255, reaches `threshold`.
fn countPassing(pixels: []const u8, threshold: u8, scale: u32) usize {
    var n: usize = 0;
    for (0..pixels.len / 4) |i| n += @intFromBool(scaled(pixels[i * 4 + 3], scale) >= threshold);
    return n;
}

fn scaled(alpha: u8, scale: u32) u8 {
    return @intCast(@min(255, (@as(u32, alpha) * scale + 127) / 255));
}

/// Scales the alpha of `pixels` by the factor out of 255 (up to 16 times) whose share of texels passing
/// `threshold` comes closest to `passing` of `total` at level 0.
fn scaleAlpha(pixels: []u8, threshold: u8, passing: usize, total: usize) void {
    const n = pixels.len / 4;
    const want = (passing * n + total / 2) / total;
    // The smallest scale that passes at least `want`; passing only grows with the scale.
    var lo: u32 = 0;
    var hi: u32 = 255 * 16;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (countPassing(pixels, threshold, mid) >= want) hi = mid else lo = mid + 1;
    }
    var scale = lo;
    if (lo > 0 and want - countPassing(pixels, threshold, lo - 1) < countPassing(pixels, threshold, lo) - want) scale = lo - 1;
    for (0..n) |i| pixels[i * 4 + 3] = scaled(pixels[i * 4 + 3], scale);
}

/// `t`'s image halved with the mip chain's filter until it is no wider or taller than `max`. The caller
/// owns the pixels when they are not `t`'s own.
fn reduce(gpa: std.mem.Allocator, t: Texture, max: u32) !png.Image {
    var image = t.image;
    while (@max(image.width, image.height) > max) {
        const w = @max(1, image.width / 2);
        const h = @max(1, image.height / 2);
        const smaller: png.Image = .{ .width = w, .height = h, .pixels = try gpa.alloc(u8, @as(usize, w) * h * 4) };
        halve(image.pixels, image.width, image.height, smaller.pixels, t.srgb);
        if (image.pixels.ptr != t.image.pixels.ptr) gpa.free(image.pixels);
        image = smaller;
    }
    return image;
}

/// The next level down from `src`, `w` by `h`, into `dst`.
fn halve(src: []const u8, w: u32, h: u32, dst: []u8, srgb: bool) void {
    const nw = @max(1, w / 2);
    const nh = @max(1, h / 2);
    for (0..nh) |y| for (0..nw) |x| for (0..4) |c| {
        var sum: f32 = 0;
        for ([_][2]usize{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |d| {
            const sx = @min(2 * x + d[0], w - 1);
            const sy = @min(2 * y + d[1], h - 1);
            const s = src[(sy * w + sx) * 4 + c];
            sum += if (srgb and c < 3) srgb_to_linear[s] else @as(f32, @floatFromInt(s)) / 255;
        }
        dst[(y * nw + x) * 4 + c] = if (srgb and c < 3) linearToSrgb(sum / 4) else @intFromFloat(@round(sum / 4 * 255));
    };
}

pub const srgb_to_linear = blk: {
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
    defer result.deinit(gpa);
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
    for ([_]bool{ false, true }) |srgb| _ = try mipChain(gpa, &texels, .{ .width = 3, .height = 2, .pixels = &pixels }, srgb, if (srgb) .rgba8_srgb else .rgba8_unorm, .{});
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

    // For uniform cuts from full detail towards the coarsest: how far each triangle's texture, at its centre,
    // has slid along the surface from where it belongs. The limit is a fraction of the cut's error, since an
    // error under a pixel then keeps the slide under a pixel too. Measured: 3.1 mm at full detail, which is the
    // original mesh's own interpolation; then at most 0.17 times the error on arm64 and 0.28 on x86-64, where
    // the simplifier's arithmetic rounds differently. Without the texture coordinate weight: up to 0.85 and
    // 1.09 times. The coarsest cut itself is left out: a few triangles around the whole torus, where the
    // surface the slide is measured along no longer exists (0.53 on arm64, 1.03 on x86-64).
    const coarsest = mesh.clusters[0].self_error;
    for (0..8) |k| {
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
        try testing.expect(worst <= if (k == 0) 0.004 else 0.35 * threshold);
    }
}

const test_triangle = [_]baked.Vertex{ .{ .position = .{ 0, 0, 0 }, .normal = .{ 0, 0, 1 } }, .{ .position = .{ 1, 0, 0 }, .normal = .{ 0, 0, 1 } }, .{ .position = .{ 0, 1, 0 }, .normal = .{ 0, 0, 1 } } };

test "the texture size limit halves larger textures with the mip chain's own filter" {
    const gpa = testing.allocator;
    var pixels: [32 * 16 * 4]u8 = undefined;
    for (&pixels, 0..) |*p, i| p.* = @intCast(i * 37 % 256);
    var input: Input = .{ .vertices = &test_triangle, .indices = &.{ 0, 1, 2 }, .materials = &.{.{ .base_color_texture = 0 }}, .textures = &.{.{ .image = .{ .width = 32, .height = 16, .pixels = &pixels }, .srgb = true }} };
    const full = try bake(gpa, input);
    defer full.deinit(gpa);
    input.max_texture_size = 15;
    const small = try bake(gpa, input);
    defer small.deinit(gpa);
    // 32x16 halves twice to 8x4: the same blocks as levels 2 and on of the full chain.
    const a = try baked.read(full.blob);
    const b = try baked.read(small.blob);
    try testing.expectEqual(baked.Format.bc7_srgb, b.textures[0].format);
    try testing.expectEqual([2]u32{ 8, 4 }, [2]u32{ b.textures[0].width, b.textures[0].height });
    try testing.expectEqualSlices(u8, a.texture_data[a.texture_data.len - b.texture_data.len ..], b.texture_data);
    // 2x1 is less than a block: stored uncompressed.
    input.max_texture_size = 3;
    const tiny = try bake(gpa, input);
    defer tiny.deinit(gpa);
    try testing.expectEqual(baked.Format.rgba8_srgb, (try baked.read(tiny.blob)).textures[0].format);
    input.max_texture_size = 0;
    try testing.expectError(error.InvalidMesh, bake(gpa, input));
    input.max_texture_size = 3;
    input.triangle_budget = 0;
    try testing.expectError(error.InvalidMesh, bake(gpa, input));
}

test "textures are stored by their use, and alpha-tested ones keep their coverage in every level" {
    const gpa = testing.allocator;
    // Rings a few texels wide with soft edges, about a quarter of the area, as thin twigs are: box filtering alone
    // turns them into a grey haze that an alpha test at 0.5 thins out level by level.
    const side = 64;
    var pixels: [side * side * 4]u8 = undefined;
    for (0..side * side) |i| {
        const dx = @as(i32, @intCast(i % side * 2)) - (side - 1);
        const dy = @as(i32, @intCast(i / side * 2)) - (side - 1);
        const t = @mod(dx * dx + dy * dy, 1200);
        pixels[i * 4 ..][0..4].* = .{ 90, 140, 40, @intCast(std.math.clamp(510 - @divTrunc(t * 255, 150), 0, 255)) };
    }
    const source_share = @as(f64, @floatFromInt(countPassing(&pixels, 128, 255))) / (side * side);
    const leaf: baked.Material = .{ .base_color_texture = 0, .normal_texture = 1, .metallic_roughness_texture = 2, .alpha_cutoff = 0.5, .two_sided = 1 };
    const result = try bake(gpa, .{
        .vertices = &test_triangle,
        .indices = &.{ 0, 1, 2 },
        .materials = &.{leaf},
        .textures = &.{ .{ .image = .{ .width = side, .height = side, .pixels = &pixels }, .srgb = true }, .{ .image = .{ .width = side, .height = side, .pixels = &pixels }, .srgb = false }, .{ .image = .{ .width = side, .height = side, .pixels = &pixels }, .srgb = false } },
    });
    defer result.deinit(gpa);
    const mesh = try baked.read(result.blob);
    try testing.expectEqual([3]baked.Format{ .bc7_srgb, .bc5_unorm, .bc7_unorm }, [3]baked.Format{ mesh.textures[0].format, mesh.textures[1].format, mesh.textures[2].format });
    // Texels passing the test, decoded, in every level down to 16x16, within 2% of the share in the source
    // (5 texels at 16x16). Measured: 21.1% in the source, then 21.1%, 21.5% and 20.3%; without the scaling
    // 21.1%, 20.7% and 4.7%.
    var decoded: [side * side * 4]u8 = undefined;
    for (0..3) |level| {
        const s = mesh.textures[0].levelSize(@intCast(level));
        baked.decodeLevel(.bc7_srgb, mesh.textureLevel(0, @intCast(level)), s[0], s[1], &decoded);
        const n = s[0] * s[1];
        const share = @as(f64, @floatFromInt(countPassing(decoded[0 .. n * 4], 128, 255))) / @as(f64, @floatFromInt(n));
        if (@abs(share - source_share) > 0.02) {
            std.debug.print("level {d}: {d:.3} pass the alpha test, against {d:.3} in the source\n", .{ level, share, source_share });
            return error.TestUnexpectedResult;
        }
    }
    // Colour and alpha came through BC7 nearly unchanged; the normal map's red and green through BC5.
    const p = result.texture_psnr;
    try testing.expect(p[0].colour > 40 and p[0].alpha.? > 40 and p[1].colour > 40 and p[1].alpha == null and p[2].colour > 40);
}

const LeavesAndTorus = struct { vertices: []baked.Vertex, indices: []u32, materials: []u32, leaf_triangles: usize };

/// `leaves` round leaves, each a fan of 24 triangles, cupped a little, turned every way in a 4 m box, their
/// texture coordinates a disc in [0, 1]^2, material 0; and a closed bumpy torus of 18,432 triangles, material 1.
fn leavesAndTorus(gpa: std.mem.Allocator, leaves: usize) !LeavesAndTorus {
    const rim = 24;
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    var indices: std.ArrayList(u32) = .empty;
    var materials: std.ArrayList(u32) = .empty;
    var rng: std.Random.DefaultPrng = .init(5);
    const random = rng.random();
    const V = @Vector(3, f32);
    for (0..leaves) |_| {
        const centre: V = .{ random.float(f32) * 4, random.float(f32) * 4, random.float(f32) * 4 };
        var n: V = .{ random.float(f32) - 0.5, random.float(f32) - 0.5, random.float(f32) - 0.5 };
        n /= @splat(length(n));
        const t0: V = if (@abs(n[1]) < 0.9) .{ 0, 1, 0 } else .{ 1, 0, 0 };
        var u: V = .{ n[1] * t0[2] - n[2] * t0[1], n[2] * t0[0] - n[0] * t0[2], n[0] * t0[1] - n[1] * t0[0] };
        u /= @splat(length(u));
        const w: V = .{ n[1] * u[2] - n[2] * u[1], n[2] * u[0] - n[0] * u[2], n[0] * u[1] - n[1] * u[0] };
        const first: u32 = @intCast(vertices.items.len);
        try vertices.append(gpa, .{ .position = centre, .normal = n, .u = 0.5, .v = 0.5 });
        for (0..rim) |k| {
            const a = @as(f32, @floatFromInt(k)) * 2 * std.math.pi / rim;
            const p = centre + u * @as(V, @splat(0.05 * @cos(a))) + w * @as(V, @splat(0.05 * @sin(a))) + n * @as(V, @splat(0.01));
            try vertices.append(gpa, .{ .position = p, .normal = n, .u = 0.5 + 0.5 * @cos(a), .v = 0.5 + 0.5 * @sin(a) });
        }
        for (0..rim) |k| try indices.appendSlice(gpa, &.{ first, first + 1 + @as(u32, @intCast(k)), first + 1 + @as(u32, @intCast((k + 1) % rim)) });
        try materials.appendNTimes(gpa, 0, rim);
    }
    const leaf_triangles = indices.items.len / 3;
    const ring = 96;
    const first: u32 = @intCast(vertices.items.len);
    for (0..ring) |i| for (0..ring / 2) |j| {
        const a = 2 * std.math.pi * @as(f32, @floatFromInt(i)) / ring;
        const b = 2 * std.math.pi * @as(f32, @floatFromInt(j)) / (ring / 2);
        const r = 0.5 + 0.05 * @sin(7 * a) * @cos(5 * b);
        try vertices.append(gpa, .{ .position = .{ 8 + (2 + r * @cos(b)) * @cos(a), r * @sin(b), (2 + r * @cos(b)) * @sin(a) }, .normal = .{ @cos(b) * @cos(a), @sin(b), @cos(b) * @sin(a) } });
    };
    for (0..ring) |i| for (0..ring / 2) |j| {
        const at = struct {
            fn f(x: usize, y: usize) u32 {
                return @intCast(x % ring * (ring / 2) + y % (ring / 2));
            }
        }.f;
        try indices.appendSlice(gpa, &.{ first + at(i, j), first + at(i, j + 1), first + at(i + 1, j + 1), first + at(i, j), first + at(i + 1, j + 1), first + at(i + 1, j) });
        try materials.appendNTimes(gpa, 1, 2);
    };
    return .{ .vertices = vertices.items, .indices = indices.items, .materials = materials.items, .leaf_triangles = leaf_triangles };
}

test "a triangle budget simplifies each material to its share, and leaves keep their area" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const mesh_in = try leavesAndTorus(gpa, 1500);
    const vertices = mesh_in.vertices;
    const indices = mesh_in.indices;
    const leaf_triangles = mesh_in.leaf_triangles;
    const triangles = indices.len / 3;
    var input: Input = .{
        .vertices = vertices,
        .indices = indices,
        .triangle_materials = mesh_in.materials,
        .materials = &.{ .{ .two_sided = 1, .alpha_cutoff = 0.5 }, .{} },
        .triangle_budget = triangles / 4,
    };
    const area_before = surfaceArea(vertices, indices[0 .. leaf_triangles * 3]);
    // Twice: as leaves, and one-sided so their borders do not dilate. Measured: the leaves keep 101% of their
    // area with dilation, 81% without.
    var kept: [2]f64 = undefined;
    for ([_]baked.Material{ .{ .two_sided = 1, .alpha_cutoff = 0.5 }, .{} }, &kept) |leaf, *k| {
        input.materials = &.{ leaf, .{} };
        const result = try bake(gpa, input);
        const mesh = try baked.read(result.blob);
        // The hierarchy's full detail is the budget's simplified mesh: at most the budget, each material near its share.
        var finest: [2]usize = .{ 0, 0 };
        var finest_leaf_area: f64 = 0;
        for (mesh.clusters) |c| if (c.self_error == 0) {
            finest[c.material()] += c.triangleCount();
            if (c.material() == 0) finest_leaf_area += surfaceArea(mesh.vertices, mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3]);
        };
        try testing.expectEqual(result.triangles, finest[0] + finest[1]);
        try testing.expect(result.triangles <= triangles / 4);
        try testing.expect(finest[0] * 4 > leaf_triangles * 9 / 10 and finest[0] * 4 <= leaf_triangles);
        try testing.expect(finest[1] * 4 > (triangles - leaf_triangles) * 9 / 10);
        k.* = finest_leaf_area / area_before;
        if (dilates(leaf)) try testing.expectApproxEqAbs(result.budget.?.leaf_area.?, @as(f32, @floatCast(k.*)), 1e-4) else try testing.expect(result.budget.?.leaf_area == null);
    }
    try testing.expect(kept[0] > 0.95 and kept[0] < 1.05 and kept[1] < 0.9);
}

test "an alpha test that passes over a material's whole area is dropped; a real cut-out keeps it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // Two unit squares, a metre apart, textured once over: material 0's alpha is opaque everywhere, material 1's
    // is opaque and clear in alternate columns of texels, so it averages out to passing everywhere at its 1x1 mip.
    var vertices: [8]baked.Vertex = undefined;
    for (&vertices, 0..) |*v, i| {
        const x: f32 = @floatFromInt(i % 2);
        const y: f32 = @floatFromInt(i / 2 % 2);
        v.* = .{ .position = .{ x, y, @floatFromInt(i / 4) }, .normal = .{ 0, 0, 1 }, .u = x, .v = y };
    }
    const indices = [_]u32{ 0, 1, 3, 0, 3, 2, 4, 5, 7, 4, 7, 6 };
    var solid: [4 * 4 * 4]u8 = undefined;
    var stripes: [8 * 8 * 4]u8 = undefined;
    for (0..16) |i| solid[i * 4 ..][0..4].* = .{ 90, 140, 40, 255 };
    for (0..64) |i| stripes[i * 4 ..][0..4].* = .{ 90, 140, 40, if (i % 2 == 0) 255 else 0 };
    var input: Input = .{
        .vertices = &vertices,
        .indices = &indices,
        .triangle_materials = &.{ 0, 0, 1, 1 },
        .materials = &.{ .{ .base_color_texture = 0, .alpha_cutoff = 0.5, .two_sided = 1 }, .{ .base_color_texture = 1, .alpha_cutoff = 0.5, .two_sided = 1 } },
        .textures = &.{ .{ .image = .{ .width = 4, .height = 4, .pixels = &solid }, .srgb = true }, .{ .image = .{ .width = 8, .height = 8, .pixels = &stripes }, .srgb = true } },
    };
    const result = try bake(gpa, input);
    const mesh = try baked.read(result.blob);
    // Measured: 100% and 50%.
    try testing.expectEqual(@as(?f32, 1), result.alpha_shares[0]);
    try testing.expectApproxEqAbs(@as(f32, 0.5), result.alpha_shares[1].?, 0.02);
    try testing.expectEqual(@as(f32, -0.5), mesh.materials[0].alpha_cutoff);
    try testing.expectEqual(@as(u32, 1), mesh.materials[0].two_sided);
    try testing.expectEqual(@as(f32, 0.5), mesh.materials[1].alpha_cutoff);
    // It stays foliage: its voxels are thin, unlike those of a two-sided material the file asked to be opaque.
    const as_opaque = input.materials[1..];
    input.materials = &.{ .{ .base_color_texture = 0, .two_sided = 1 }, as_opaque[0] };
    try testing.expect(!std.mem.eql(u8, (try bake(gpa, input)).blob, result.blob));
    // One-sided, everything, the voxel form included, is as if the file had asked for an opaque material.
    input.materials = &.{ .{ .base_color_texture = 0, .alpha_cutoff = 0.5 }, as_opaque[0] };
    const one_sided = try bake(gpa, input);
    try testing.expectEqual(@as(?f32, 1), one_sided.alpha_shares[0]);
    input.materials = &.{ .{ .base_color_texture = 0 }, as_opaque[0] };
    try testing.expectEqualSlices(u8, (try bake(gpa, input)).blob, one_sided.blob);
}

/// 300 leaves and a torus (`leavesAndTorus`), the leaves two-sided and alpha-tested with a texture clear on its
/// right half, so the alpha test stays; the torus one-sided and opaque.
fn foliageTestInput(gpa: std.mem.Allocator, foliage_error: f32) !Input {
    const m = try leavesAndTorus(gpa, 300);
    const pixels = try gpa.dupe(u8, &.{ 90, 140, 40, 255, 90, 140, 40, 0 });
    return .{
        .vertices = m.vertices,
        .indices = m.indices,
        .triangle_materials = m.materials,
        .materials = &.{ .{ .base_color_texture = 0, .two_sided = 1, .alpha_cutoff = 0.5 }, .{} },
        .textures = try gpa.dupe(Texture, &.{.{ .image = .{ .width = 2, .height = 1, .pixels = pixels }, .srgb = true }}),
        .foliage_error = foliage_error,
    };
}

test "foliage error 1 bakes the same bytes as before it existed" {
    // Taken on arm64 at the commit before foliage errors, and again when voxel coverage came from rays, which changes
    // only the voxel records; the simplifier rounds differently on x86-64.
    if (builtin.cpu.arch != .aarch64) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const result = try bake(gpa, try foliageTestInput(gpa, 1));
    try testing.expectEqual(@as(u64, 0x4703975f09c4846b), std.hash.Wyhash.hash(0, result.blob));
}

/// A cluster by material and spheres, which name the groups it comes from and is in, with its errors.
const ClusterRecord = struct {
    material: u32,
    spheres: [8]f32,
    errors: [2]f32,

    /// `mesh`'s clusters, sorted by material, spheres and errors.
    fn of(gpa: std.mem.Allocator, mesh: baked.Mesh) ![]ClusterRecord {
        const records = try gpa.alloc(ClusterRecord, mesh.clusters.len);
        for (records, mesh.clusters) |*r, c| r.* = .{ .material = c.material(), .spheres = c.self_sphere ++ c.parent_sphere, .errors = .{ c.self_error, c.parent_error } };
        std.mem.sort(ClusterRecord, records, {}, less);
        return records;
    }

    fn less(_: void, x: ClusterRecord, y: ClusterRecord) bool {
        if (x.material != y.material) return x.material < y.material;
        const spheres = std.mem.order(u8, std.mem.asBytes(&x.spheres), std.mem.asBytes(&y.spheres));
        // Groups of one cluster share their sphere with the group before them; dividing keeps the errors' order.
        return if (spheres != .eq) spheres == .lt else x.errors[0] < y.errors[0] or (x.errors[0] == y.errors[0] and x.errors[1] < y.errors[1]);
    }
};

test "foliage error scales exactly the foliage clusters' errors, and keeps the hierarchy whole" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const one = try baked.read((try bake(gpa, try foliageTestInput(gpa, 1))).blob);
    const coarser = try baked.read((try bake(gpa, try foliageTestInput(gpa, 1.5))).blob);
    // Every cluster's parent error is at least its own, and the group a cluster was simplified from carries the same
    // error where its clusters are drawn: so a uniform cut neither leaves a hole nor draws a part twice.
    // A group is known by its sphere and error; a group of one cluster can have the sphere of the one before it.
    var groups: std.AutoHashMapUnmanaged([5]u32, void) = .empty;
    for (coarser.clusters) |c| try groups.put(gpa, @bitCast(c.parent_sphere ++ [1]f32{c.parent_error}), {});
    for (coarser.clusters) |c| {
        try testing.expect(c.parent_error >= c.self_error);
        if (c.self_error > 0) try testing.expect(groups.contains(@bitCast(c.self_sphere ++ [1]f32{c.self_error})));
    }
    const a = try ClusterRecord.of(gpa, one);
    const b = try ClusterRecord.of(gpa, coarser);
    try testing.expectEqual(a.len, b.len);
    var foliage: usize = 0;
    for (a, b) |x, y| {
        try testing.expectEqual(x.material, y.material);
        try testing.expectEqual(x.spheres, y.spheres);
        // Leaves (material 0) divided by 1.5, a terminal group's error kept as the mark it is; the torus untouched.
        const want: [2]f32 = if (x.material == 1) x.errors else .{ x.errors[0] / 1.5, if (x.errors[1] == std.math.floatMax(f32)) x.errors[1] else x.errors[1] / 1.5 };
        try testing.expectEqual(want, y.errors);
        foliage += @intFromBool(x.material == 0 and x.errors[0] > 0);
    }
    try testing.expect(foliage > 100);
}

test "covered area by level: a flat square half cut out, and dilated leaves" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // A 64 m square of 64 x 64 quads, textured once over by a texture clear on its right half, one-sided.
    const n = 64;
    var vertices: [(n + 1) * (n + 1)]baked.Vertex = undefined;
    for (0..n + 1) |y| for (0..n + 1) |x| {
        const u = @as(f32, @floatFromInt(x)) / n;
        const v = @as(f32, @floatFromInt(y)) / n;
        vertices[y * (n + 1) + x] = .{ .position = .{ @floatFromInt(x), @floatFromInt(y), 0 }, .normal = .{ 0, 0, 1 }, .u = u, .v = v };
    };
    var indices: [n * n * 6]u32 = undefined;
    for (0..n) |y| for (0..n) |x| {
        const a: u32 = @intCast(y * (n + 1) + x);
        @memcpy(indices[(y * n + x) * 6 ..][0..6], &[_]u32{ a, a + 1, a + n + 2, a, a + n + 2, a + n + 1 });
    };
    const pixels = try gpa.dupe(u8, &.{ 90, 140, 40, 255, 90, 140, 40, 0 });
    const textures: []const Texture = &.{.{ .image = .{ .width = 2, .height = 1, .pixels = pixels }, .srgb = true }};
    const material: baked.Material = .{ .base_color_texture = 0, .alpha_cutoff = 0.5 };
    // The alpha test keeps exactly the left half: bilinear alpha passes 0.5 at u = 0.5.
    try testing.expectEqual([2]f64{ n * n, n * n / 2 }, keptArea(&vertices, &indices, material, textures));
    const square = try bake(gpa, .{ .vertices = &vertices, .indices = &indices, .materials = &.{material}, .textures = textures });
    // Measured: 100.4%, 100.6%, 100.7%, 99.6%, 97.8% and 107.3% at levels 1 to 6; the last is two triangles, sampled
    // at 64 points each.
    try testing.expect(square.coverage.len >= 5);
    for (square.coverage) |c| try testing.expect(c.share > 0.95 and c.share < 1.1);
    // 300 leaves, two-sided and alpha-tested with nothing to cut, so foliage baked opaque, which dilates, beside a torus,
    // which is neither and so has no entries. Measured: 100.1%, 100.5%, 101.1%, 104%, 112%, 123%, 137% and 154%.
    const leaves = try leavesAndTorus(gpa, 300);
    const cloud = try bake(gpa, .{ .vertices = leaves.vertices, .indices = leaves.indices, .triangle_materials = leaves.materials, .materials = &.{ .{ .two_sided = 1, .alpha_cutoff = 0.5 }, .{} } });
    try testing.expectEqual(@as(f32, -0.5), (try baked.read(cloud.blob)).materials[0].alpha_cutoff);
    try testing.expect(cloud.coverage.len >= 6);
    for (cloud.coverage) |c| try testing.expect(c.material == 0 and c.share > 0.99);
    // The same leaves one-sided and cut out by half: they neither dilate nor stay. Measured: 99%, 81%, 72%, 50%, 29%,
    // 16%, 8% and 4%.
    const thin = try bake(gpa, .{ .vertices = leaves.vertices, .indices = leaves.indices, .triangle_materials = leaves.materials, .materials = &.{ material, .{} }, .textures = textures });
    const c = thin.coverage;
    try testing.expect(c.len >= 6 and c[0].share > 0.95 and c[1].share < 0.85 and c[c.len - 1].share < 0.1);
}
