//! The baked mesh format: one little-endian blob, written by the bake tool (tools/bake) and read by
//! the engine, usually straight from `@embedFile`. A header, then vertices, indices, clusters, materials,
//! texture records and texture data, packed in that order with no gaps. No GPU code and no imports
//! beyond std: the build makes this file its own module, so import it as `@import("baked")`, never by path.
//!
//! What a valid blob guarantees, because selection at run time relies on it:
//! - every cluster has 1 to `max_triangles` triangles, contiguous in the index array, all of one material;
//! - clusters are sorted by `parent_error`, largest first, so the selection walk can stop early;
//! - `parent_error` is never below `self_error`, and the parent sphere contains the self sphere (up to rounding);
//! - the header's sphere contains every vertex and every cluster's two spheres.
//! `read` checks the parts a corrupt blob could use to read out of bounds, plus the sort order.

const std = @import("std");
const builtin = @import("builtin");

comptime {
    std.debug.assert(builtin.cpu.arch.endian() == .little);
}

pub const magic = "BGLM".*;
pub const version: u32 = 2;
/// Most triangles in one cluster.
pub const max_triangles = 128;
/// Largest texture width or height.
pub const max_texture_size = 16384;
/// A material's texture index when it has no such texture.
pub const no_texture = std.math.maxInt(u32);

/// 44 bytes, at the start of the blob.
pub const Header = extern struct {
    magic: [4]u8 = magic,
    version: u32 = version,
    vertex_count: u32,
    /// Three per triangle.
    index_count: u32,
    cluster_count: u32,
    material_count: u32,
    texture_count: u32,
    /// Mesh space, xyz centre and w radius; contains every vertex and every cluster sphere.
    bounds: [4]f32,
};

/// 32 bytes, the layout the shaders read from a storage buffer.
pub const Vertex = extern struct {
    position: [3]f32,
    /// Texture coordinates, glTF's convention: (0, 0) is the top left of the image, v grows downwards.
    u: f32 = 0,
    /// Unit length.
    normal: [3]f32,
    v: f32 = 0,
};

/// 48 bytes, the layout the shaders read from a storage buffer.
pub const Cluster = extern struct {
    /// The group this cluster was simplified from: xyz centre, w radius. For original geometry, the cluster's own bounds.
    self_sphere: [4]f32,
    /// The group this cluster is in, which a coarser group replaces once its error is small enough on screen.
    parent_sphere: [4]f32,
    /// Error of the group this cluster was simplified from, in mesh units; 0 for original geometry.
    self_error: f32,
    /// Error of the group this cluster is in; `std.math.floatMax(f32)` for a group nothing replaces.
    parent_error: f32,
    /// First index of the cluster's triangles in the index array.
    index_offset: u32,
    /// Triangles in the low 8 bits, the material index in the high 24. Use `triangleCount` and `material`.
    triangle_count_material: u32,

    pub fn pack(triangle_count: u32, material_index: u32) u32 {
        std.debug.assert(triangle_count <= 0xff and material_index <= 0xff_ffff);
        return material_index << 8 | triangle_count;
    }

    pub fn triangleCount(c: Cluster) u32 {
        return c.triangle_count_material & 0xff;
    }

    pub fn material(c: Cluster) u32 {
        return c.triangle_count_material >> 8;
    }
};

/// 48 bytes. Texture indices refer to the blob's textures, or are `no_texture`.
pub const Material = extern struct {
    base_color_factor: [4]f32 = .{ 1, 1, 1, 1 },
    /// sRGB; multiplied by `base_color_factor`.
    base_color_texture: u32 = no_texture,
    /// Linear, tangent space, xyz in rgb as glTF stores it.
    normal_texture: u32 = no_texture,
    /// Linear; roughness in green, metallic in blue, as glTF stores them.
    metallic_roughness_texture: u32 = no_texture,
    normal_scale: f32 = 1,
    metallic_factor: f32 = 1,
    roughness_factor: f32 = 1,
    /// A pixel whose alpha is below this is discarded; 0 for an opaque material.
    alpha_cutoff: f32 = 0,
    /// 1 when both faces are drawn, else 0.
    two_sided: u32 = 0,
};

pub const Format = enum(u32) {
    rgba8_unorm = 0,
    rgba8_srgb = 1,
    _,
};

/// 24 bytes. Every texture has a full mip chain, each level half the size of the one before, rounded down.
pub const Texture = extern struct {
    width: u32,
    height: u32,
    /// floor(log2(max(width, height))) + 1.
    mip_count: u32,
    format: Format,
    /// Where level 0 starts in the texture data. Levels follow it, largest first, 4 bytes per texel,
    /// rows top to bottom, no padding. Textures are packed in order.
    offset: u64,

    pub fn levelSize(t: Texture, level: u32) [2]u32 {
        return .{ @max(1, t.width >> @intCast(level)), @max(1, t.height >> @intCast(level)) };
    }

    /// Bytes of level 0 through `level - 1`.
    fn levelOffset(t: Texture, level: u32) u64 {
        var sum: u64 = 0;
        for (0..level) |l| {
            const s = t.levelSize(@intCast(l));
            sum += @as(u64, s[0]) * s[1] * 4;
        }
        return sum;
    }
};

pub fn mipCount(width: u32, height: u32) u32 {
    return std.math.log2_int(u32, @max(width, height)) + 1;
}

/// Typed views into a blob. Not aligned, since `@embedFile` data is not.
pub const Mesh = struct {
    bounds: [4]f32,
    vertices: []align(1) const Vertex,
    /// Into `vertices`, three per triangle.
    indices: []align(1) const u32,
    clusters: []align(1) const Cluster,
    materials: []align(1) const Material,
    textures: []align(1) const Texture,
    /// Every texture's levels; see `Texture.offset`.
    texture_data: []const u8,

    /// The texels of one level of one texture.
    pub fn textureLevel(m: Mesh, texture: u32, level: u32) []const u8 {
        const t = m.textures[texture];
        const s = t.levelSize(level);
        return m.texture_data[@intCast(t.offset + t.levelOffset(level))..][0 .. @as(usize, s[0]) * s[1] * 4];
    }
};

/// Checks `blob` and returns views into it. Fails on any length, count, offset or index that does not fit,
/// on clusters out of order, and on unknown formats and flags, so a truncated or corrupt blob is never
/// read out of bounds. A blob of another version, version 1 included, needs baking again.
pub fn read(blob: []const u8) error{ InvalidBakedMesh, UnsupportedBakedVersion }!Mesh {
    if (blob.len < @sizeOf(Header)) return error.InvalidBakedMesh;
    const h = std.mem.bytesToValue(Header, blob[0..@sizeOf(Header)]);
    if (!std.mem.eql(u8, &h.magic, &magic)) return error.InvalidBakedMesh;
    if (h.version != version) return error.UnsupportedBakedVersion;
    if (h.index_count % 3 != 0) return error.InvalidBakedMesh;
    const vertex_end = @sizeOf(Header) + @as(u64, h.vertex_count) * @sizeOf(Vertex);
    const index_end = vertex_end + @as(u64, h.index_count) * @sizeOf(u32);
    const cluster_end = index_end + @as(u64, h.cluster_count) * @sizeOf(Cluster);
    const material_end = cluster_end + @as(u64, h.material_count) * @sizeOf(Material);
    const texture_end = material_end + @as(u64, h.texture_count) * @sizeOf(Texture);
    if (texture_end > blob.len) return error.InvalidBakedMesh;

    const mesh: Mesh = .{
        .bounds = h.bounds,
        .vertices = std.mem.bytesAsSlice(Vertex, blob[@sizeOf(Header)..@intCast(vertex_end)]),
        .indices = std.mem.bytesAsSlice(u32, blob[@intCast(vertex_end)..@intCast(index_end)]),
        .clusters = std.mem.bytesAsSlice(Cluster, blob[@intCast(index_end)..@intCast(cluster_end)]),
        .materials = std.mem.bytesAsSlice(Material, blob[@intCast(cluster_end)..@intCast(material_end)]),
        .textures = std.mem.bytesAsSlice(Texture, blob[@intCast(material_end)..@intCast(texture_end)]),
        .texture_data = blob[@intCast(texture_end)..],
    };
    var data_size: u64 = 0;
    for (mesh.textures) |t| {
        if (t.format != .rgba8_unorm and t.format != .rgba8_srgb) return error.InvalidBakedMesh;
        if (t.width == 0 or t.height == 0 or t.width > max_texture_size or t.height > max_texture_size) return error.InvalidBakedMesh;
        if (t.mip_count != mipCount(t.width, t.height) or t.offset != data_size) return error.InvalidBakedMesh;
        data_size += t.levelOffset(t.mip_count);
    }
    if (data_size != mesh.texture_data.len) return error.InvalidBakedMesh;
    for (mesh.materials) |m| {
        for ([_]u32{ m.base_color_texture, m.normal_texture, m.metallic_roughness_texture }) |t|
            if (t != no_texture and t >= h.texture_count) return error.InvalidBakedMesh;
        if (m.two_sided > 1 or !(m.alpha_cutoff >= 0 and m.alpha_cutoff <= 1)) return error.InvalidBakedMesh;
    }
    for (mesh.indices) |i| if (i >= h.vertex_count) return error.InvalidBakedMesh;
    for (mesh.clusters, 0..) |c, n| {
        const triangles = c.triangleCount();
        if (triangles == 0 or triangles > max_triangles or c.material() >= h.material_count) return error.InvalidBakedMesh;
        if (@as(u64, c.index_offset) + triangles * 3 > h.index_count) return error.InvalidBakedMesh;
        // Also rejects NaN, which would break the early stop.
        if (n > 0 and !(mesh.clusters[n - 1].parent_error >= c.parent_error)) return error.InvalidBakedMesh;
    }
    return mesh;
}

/// Packs `mesh` into a blob that `read` accepts. The caller (the bake tool) guarantees the rules above.
pub fn write(gpa: std.mem.Allocator, mesh: Mesh) ![]u8 {
    const header: Header = .{
        .vertex_count = @intCast(mesh.vertices.len),
        .index_count = @intCast(mesh.indices.len),
        .cluster_count = @intCast(mesh.clusters.len),
        .material_count = @intCast(mesh.materials.len),
        .texture_count = @intCast(mesh.textures.len),
        .bounds = mesh.bounds,
    };
    const parts = [_][]const u8{
        std.mem.asBytes(&header),            std.mem.sliceAsBytes(mesh.vertices),  std.mem.sliceAsBytes(mesh.indices),
        std.mem.sliceAsBytes(mesh.clusters), std.mem.sliceAsBytes(mesh.materials), std.mem.sliceAsBytes(mesh.textures),
        mesh.texture_data,
    };
    return std.mem.concat(gpa, u8, &parts);
}

test "round trip, and read rejects truncated and corrupt blobs" {
    const gpa = std.testing.allocator;
    const n: [3]f32 = .{ 0, 0, 1 };
    const vertices = [_]Vertex{ .{ .position = .{ 0, 0, 0 }, .normal = n, .u = 0.25, .v = 1 }, .{ .position = .{ 1, 0, 0 }, .normal = n }, .{ .position = .{ 0, 1, 0 }, .normal = n } };
    const indices = [_]u32{ 0, 1, 2, 0, 1, 2 };
    const sphere: [4]f32 = .{ 0.5, 0.5, 0, 1 };
    const clusters = [_]Cluster{
        .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0.1, .parent_error = std.math.floatMax(f32), .index_offset = 3, .triangle_count_material = Cluster.pack(1, 1) },
        .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0, .parent_error = 0.1, .index_offset = 0, .triangle_count_material = Cluster.pack(1, 0) },
    };
    const materials = [_]Material{ .{}, .{ .base_color_texture = 1, .normal_texture = 0, .alpha_cutoff = 0.5, .two_sided = 1 } };
    // A 2x1 linear texture (levels 2x1 and 1x1) and a 1x1 sRGB one.
    const textures = [_]Texture{
        .{ .width = 2, .height = 1, .mip_count = 2, .format = .rgba8_unorm, .offset = 0 },
        .{ .width = 1, .height = 1, .mip_count = 1, .format = .rgba8_srgb, .offset = 12 },
    };
    const texels = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 3, 4, 5, 6, 9, 9, 9, 9 };
    const original: Mesh = .{ .bounds = sphere, .vertices = &vertices, .indices = &indices, .clusters = &clusters, .materials = &materials, .textures = &textures, .texture_data = &texels };
    const blob = try write(gpa, original);
    defer gpa.free(blob);
    const vertices_end = 44 + 3 * 32;
    const clusters_start = vertices_end + 6 * 4;
    const materials_start = clusters_start + 2 * 48;
    const textures_start = materials_start + 2 * 48;
    try std.testing.expectEqual(@as(usize, textures_start + 2 * 24 + 16), blob.len);

    const mesh = try read(blob);
    const again = try write(gpa, mesh);
    defer gpa.free(again);
    try std.testing.expectEqualSlices(u8, blob, again);
    try std.testing.expectEqual(@as(f32, 0.25), mesh.vertices[0].u);
    try std.testing.expectEqual(@as(u32, 1), mesh.clusters[0].material());
    try std.testing.expectEqual(@as(u32, 1), mesh.clusters[0].triangleCount());
    try std.testing.expectEqualSlices(u8, &.{ 3, 4, 5, 6 }, mesh.textureLevel(0, 1));
    try std.testing.expectEqualSlices(u8, &.{ 9, 9, 9, 9 }, mesh.textureLevel(1, 0));
    // Unaligned, as `@embedFile` data can be.
    const shifted = try gpa.alloc(u8, blob.len + 1);
    defer gpa.free(shifted);
    @memcpy(shifted[1..], blob);
    try std.testing.expectEqual(@as(u32, 2), (try read(shifted[1..])).indices[2]);

    for (0..blob.len) |len| if (read(blob[0..len])) |_| return error.TestUnexpectedResult else |_| {};
    try std.testing.expectError(error.InvalidBakedMesh, read(shifted)); // one byte too many, and shifted

    const bad = try gpa.dupe(u8, blob);
    defer gpa.free(bad);
    const Corruption = struct { offset: usize, value: u32 };
    const corruptions = [_]Corruption{
        .{ .offset = 0, .value = 0x4d4c4742 + 1 }, // magic
        .{ .offset = 8, .value = 4 }, // vertex count, so lengths no longer add up
        .{ .offset = 12, .value = 5 }, // index count not a multiple of three
        .{ .offset = 16, .value = 0xffff_ffff }, // cluster count overflowing 32 bits of length
        .{ .offset = 24, .value = 0xffff_ffff }, // texture count
        .{ .offset = vertices_end + 4, .value = 3 }, // an index past the last vertex
        .{ .offset = clusters_start + 40, .value = 4 }, // first cluster's triangles run past the indices
        .{ .offset = clusters_start + 40, .value = 0xffff_fffe }, // index offset that overflows 32 bits
        .{ .offset = clusters_start + 44, .value = Cluster.pack(0, 0) }, // empty cluster
        .{ .offset = clusters_start + 44, .value = Cluster.pack(max_triangles + 1, 0) },
        .{ .offset = clusters_start + 44, .value = Cluster.pack(1, 2) }, // material past the table
        .{ .offset = clusters_start + 36, .value = @bitCast(@as(f32, 0.05)) }, // clusters no longer sorted
        .{ .offset = clusters_start + 48 + 36, .value = @bitCast(std.math.nan(f32)) },
        .{ .offset = materials_start + 48 + 16, .value = 2 }, // base colour texture past the table
        .{ .offset = materials_start + 48 + 20, .value = 7 }, // normal texture past the table
        .{ .offset = materials_start + 48 + 44, .value = 2 }, // two-sided flag not 0 or 1
        .{ .offset = materials_start + 48 + 40, .value = @bitCast(std.math.nan(f32)) }, // alpha cutoff
        .{ .offset = textures_start, .value = 4 }, // width, so the data no longer adds up
        .{ .offset = textures_start, .value = 0 },
        .{ .offset = textures_start, .value = max_texture_size * 2 },
        .{ .offset = textures_start + 8, .value = 1 }, // mip chain cut short
        .{ .offset = textures_start + 12, .value = 2 }, // unknown format
        .{ .offset = textures_start + 24 + 16, .value = 8 }, // second texture overlapping the first
    };
    for (corruptions) |c| {
        @memcpy(bad, blob);
        std.mem.writeInt(u32, bad[c.offset..][0..4], c.value, .little);
        try std.testing.expectError(error.InvalidBakedMesh, read(bad));
    }
    @memcpy(bad, blob);
    std.mem.writeInt(u32, bad[4..8], 1, .little);
    try std.testing.expectError(error.UnsupportedBakedVersion, read(bad));
}
