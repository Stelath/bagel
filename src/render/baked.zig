//! The baked mesh format: one little-endian blob, written by the bake tool (tools/bake) and read by
//! the engine, usually straight from `@embedFile`. A header, then vertices, indices, clusters, materials,
//! texture records, texture data, voxel levels, bricks and voxel records, packed in that order with no gaps. No GPU code and no imports
//! beyond std: the build makes this file its own module, so import it as `@import("baked")`, never by path.
//!
//! What a valid blob guarantees, because selection at run time relies on it:
//! - every cluster has 1 to `max_triangles` triangles, contiguous in the index array, all of one material;
//! - clusters are sorted by `parent_error`, largest first, so the selection walk can stop early;
//! - `parent_error` is never below `self_error`, and the parent sphere contains the self sphere (up to rounding);
//! - the header's sphere contains every vertex and every cluster's two spheres;
//! - voxel levels, if any, run from the finest to one voxel, each half the resolution of the one before, and
//!   their bricks' records are packed in order with no gaps.
//! `read` checks the parts a corrupt blob could use to read out of bounds, plus the sort order and the voxel levels.

const std = @import("std");
const builtin = @import("builtin");

comptime {
    std.debug.assert(builtin.cpu.arch.endian() == .little);
}

pub const magic = "BGLM".*;
pub const version: u32 = 3;
/// Most triangles in one cluster.
pub const max_triangles = 128;
/// Largest texture width or height.
pub const max_texture_size = 16384;
/// A material's texture index when it has no such texture.
pub const no_texture = std.math.maxInt(u32);

/// 56 bytes, at the start of the blob.
pub const Header = extern struct {
    magic: [4]u8 = magic,
    version: u32 = version,
    vertex_count: u32,
    /// Three per triangle.
    index_count: u32,
    cluster_count: u32,
    material_count: u32,
    texture_count: u32,
    voxel_level_count: u32,
    brick_count: u32,
    voxel_count: u32,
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

/// 48 bytes. One level of a mesh's voxel form: a grid of `dims` voxels, cut into bricks of 4x4x4 voxels.
pub const VoxelLevel = extern struct {
    /// Mesh space, the corner of voxel (0, 0, 0); the same at every level.
    origin: [3]f32,
    /// Side of one voxel in mesh units; twice the level before's.
    voxel_size: f32,
    /// Voxels along x, y and z; each half the level before's, rounded up, and 1 at the last level.
    dims: [3]u32,
    /// The level's bricks start here in the brick array: ceil(dims / 4) of them along each axis, x fastest,
    /// then y, then z, every brick present, empty or not.
    first_brick: u32,
    /// The base of the level's first brick.
    first_voxel: u32,
    _pad: [3]u32 = .{ 0, 0, 0 },

    pub fn brickDims(l: VoxelLevel) [3]u32 {
        return .{ (l.dims[0] + 3) / 4, (l.dims[1] + 3) / 4, (l.dims[2] + 3) / 4 };
    }
};

/// 16 bytes. Bit x + 4 y + 16 z of the mask is the brick's voxel (x, y, z); its record is `base` plus the
/// number of mask bits below it. Bits for voxels outside the level's dims are never set.
pub const Brick = extern struct {
    /// Bits 0 to 31, then 32 to 63.
    mask: [2]u32,
    /// Into the blob's voxel records.
    base: u32,
    _pad: u32 = 0,

    pub fn bits(b: Brick) u64 {
        return @as(u64, b.mask[1]) << 32 | b.mask[0];
    }
};

/// 16 bytes: what a voxel holds of the surfaces inside it. Unorm bytes are value * 255, snorm bytes value * 127.
/// Means are over the surfaces' area that passes the alpha test.
pub const Voxel = extern struct {
    /// Mean base colour, sRGB.
    albedo: [3]u8,
    /// Unorm: the share of the voxel's face, seen along x, y and z, that its surfaces cover.
    coverage: [3]u8,
    /// Unorm: the normals' weighted second moment, E[w n n^T], diagonal xx, yy, zz. The weight w is 1 for
    /// two-sided alpha-tested surfaces (foliage) and 0.5 for others, so the trace is the foliage share plus
    /// half the rest.
    moment_diagonal: [3]u8,
    /// Snorm: twice the second moment's xy, xz and yz.
    moment_off_diagonal: [3]i8,
    /// Snorm: E[o n] with o 1 for surfaces other than foliage and 0 for foliage: their mean normal times their share.
    mean_normal: [3]i8,
    /// Unorm: mean roughness.
    roughness: u8,
};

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
    /// From the finest to one voxel; none for a mesh without a voxel form.
    voxel_levels: []align(1) const VoxelLevel = &.{},
    /// Every level's, in level order.
    bricks: []align(1) const Brick = &.{},
    /// Every level's, in brick order, and within a brick by bit.
    voxels: []align(1) const Voxel = &.{},

    /// The texels of one level of one texture.
    pub fn textureLevel(m: Mesh, texture: u32, level: u32) []const u8 {
        const t = m.textures[texture];
        const s = t.levelSize(level);
        return m.texture_data[@intCast(t.offset + t.levelOffset(level))..][0 .. @as(usize, s[0]) * s[1] * 4];
    }
};

/// What `readDetailed` can fail with: `InvalidBakedMesh` for anything wrong before the voxel data, a named
/// error for each way the voxel data can be wrong.
pub const Error = error{
    InvalidBakedMesh,
    UnsupportedBakedVersion,
    /// The voxel level, brick or record counts reach past the end of the blob.
    VoxelCountsPastEnd,
    /// A level's first brick is not the sum of the bricks its dims give the levels before it, or all levels'
    /// bricks are not the header's brick count.
    VoxelBricksMismatchLevels,
    /// A level's dims are not the level before's halved and rounded up, its voxel not twice as large, or its
    /// origin elsewhere; or the level before is already one voxel; or level 0's size or origin is not finite, or
    /// its dims are 0.
    VoxelLevelsNotHalving,
    VoxelLastLevelNotOneVoxel,
    /// A brick's mask has a bit for a voxel outside its level's dims.
    VoxelOutsideLevel,
    /// A brick's base plus the bits in its mask pass the voxel record count.
    VoxelBrickPastRecords,
    /// A brick's base is not the records of the bricks before it, a level's first voxel is not its first
    /// brick's base, or records are left over after the last brick.
    VoxelRecordsOutOfOrder,
};

/// Checks `blob` and returns views into it. Fails on any length, count, offset or index that does not fit,
/// on clusters out of order, on unknown formats and flags, and on voxel levels that are not what this
/// file's guarantees say, so a truncated or corrupt blob is never read out of bounds. A blob of another
/// version needs baking again.
pub fn readDetailed(blob: []const u8) Error!Mesh {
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
    const textures = std.mem.bytesAsSlice(Texture, blob[@intCast(material_end)..@intCast(texture_end)]);
    var data_size: u64 = 0;
    for (textures) |t| {
        if (t.format != .rgba8_unorm and t.format != .rgba8_srgb) return error.InvalidBakedMesh;
        if (t.width == 0 or t.height == 0 or t.width > max_texture_size or t.height > max_texture_size) return error.InvalidBakedMesh;
        if (t.mip_count != mipCount(t.width, t.height) or t.offset != data_size) return error.InvalidBakedMesh;
        data_size += t.levelOffset(t.mip_count);
    }
    const data_end = texture_end + data_size;
    if (data_end > blob.len) return error.InvalidBakedMesh;
    const level_end = data_end + @as(u64, h.voxel_level_count) * @sizeOf(VoxelLevel);
    const brick_end = level_end + @as(u64, h.brick_count) * @sizeOf(Brick);
    const voxel_end = brick_end + @as(u64, h.voxel_count) * @sizeOf(Voxel);
    if (voxel_end > blob.len) return error.VoxelCountsPastEnd;
    if (voxel_end != blob.len) return error.InvalidBakedMesh;

    const mesh: Mesh = .{
        .bounds = h.bounds,
        .vertices = std.mem.bytesAsSlice(Vertex, blob[@sizeOf(Header)..@intCast(vertex_end)]),
        .indices = std.mem.bytesAsSlice(u32, blob[@intCast(vertex_end)..@intCast(index_end)]),
        .clusters = std.mem.bytesAsSlice(Cluster, blob[@intCast(index_end)..@intCast(cluster_end)]),
        .materials = std.mem.bytesAsSlice(Material, blob[@intCast(cluster_end)..@intCast(material_end)]),
        .textures = textures,
        .texture_data = blob[@intCast(texture_end)..@intCast(data_end)],
        .voxel_levels = std.mem.bytesAsSlice(VoxelLevel, blob[@intCast(data_end)..@intCast(level_end)]),
        .bricks = std.mem.bytesAsSlice(Brick, blob[@intCast(level_end)..@intCast(brick_end)]),
        .voxels = std.mem.bytesAsSlice(Voxel, blob[@intCast(brick_end)..@intCast(voxel_end)]),
    };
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
    try checkVoxels(mesh);
    return mesh;
}

fn checkVoxels(mesh: Mesh) Error!void {
    var bricks: u64 = 0;
    var records: u64 = 0;
    for (mesh.voxel_levels, 0..) |l, n| {
        if (l.first_brick != bricks) return error.VoxelBricksMismatchLevels;
        if (n == 0) {
            for (l.origin) |o| if (!std.math.isFinite(o)) return error.VoxelLevelsNotHalving;
            if (!(l.voxel_size > 0 and std.math.isFinite(l.voxel_size))) return error.VoxelLevelsNotHalving;
            for (l.dims) |d| if (d == 0) return error.VoxelLevelsNotHalving;
        } else {
            const p = mesh.voxel_levels[n - 1];
            if (std.mem.eql(u32, &p.dims, &.{ 1, 1, 1 })) return error.VoxelLevelsNotHalving;
            if (!std.mem.eql(f32, &l.origin, &p.origin) or l.voxel_size != 2 * p.voxel_size) return error.VoxelLevelsNotHalving;
            for (l.dims, p.dims) |d, pd| if (d != pd / 2 + pd % 2) return error.VoxelLevelsNotHalving;
        }
        const bd = l.brickDims();
        const count = @as(u64, bd[0]) * bd[1] * bd[2]; // under 2^64: each factor is under 2^31
        if (count > mesh.bricks.len - bricks) return error.VoxelBricksMismatchLevels;
        if (l.first_voxel != records) return error.VoxelRecordsOutOfOrder;
        for (0..bd[2]) |bz| for (0..bd[1]) |by| for (0..bd[0]) |bx| {
            const b = mesh.bricks[@intCast(bricks + (bz * bd[1] + by) * bd[0] + bx)];
            const mask = b.bits();
            if (mask & ~inside(l.dims, .{ @intCast(bx), @intCast(by), @intCast(bz) }) != 0) return error.VoxelOutsideLevel;
            if (@as(u64, b.base) + @popCount(mask) > mesh.voxels.len) return error.VoxelBrickPastRecords;
            if (b.base != records) return error.VoxelRecordsOutOfOrder;
            records += @popCount(mask);
        };
        bricks += count;
    }
    if (bricks != mesh.bricks.len) return error.VoxelBricksMismatchLevels;
    if (records != mesh.voxels.len) return error.VoxelRecordsOutOfOrder;
    if (mesh.voxel_levels.len == 0) return;
    const last = mesh.voxel_levels[mesh.voxel_levels.len - 1];
    if (!std.mem.eql(u32, &last.dims, &.{ 1, 1, 1 })) return error.VoxelLastLevelNotOneVoxel;
}

/// The mask bits of brick `brick` that lie inside a level of `dims` voxels.
fn inside(dims: [3]u32, brick: [3]u32) u64 {
    var mask: u64 = 0;
    for (0..64) |bit| {
        const v = [3]u64{ brick[0] * 4 + bit % 4, brick[1] * 4 + bit / 4 % 4, brick[2] * 4 + bit / 16 };
        if (v[0] < dims[0] and v[1] < dims[1] and v[2] < dims[2]) mask |= @as(u64, 1) << @intCast(bit);
    }
    return mask;
}

/// `readDetailed` with every voxel error reported as `InvalidBakedMesh`: the two errors the engine's loader names.
pub fn read(blob: []const u8) error{ InvalidBakedMesh, UnsupportedBakedVersion }!Mesh {
    return readDetailed(blob) catch |err| switch (err) {
        error.UnsupportedBakedVersion => error.UnsupportedBakedVersion,
        else => error.InvalidBakedMesh,
    };
}

/// Packs `mesh` into a blob that `read` accepts. The caller (the bake tool) guarantees the rules above.
pub fn write(gpa: std.mem.Allocator, mesh: Mesh) ![]u8 {
    const header: Header = .{
        .vertex_count = @intCast(mesh.vertices.len),
        .index_count = @intCast(mesh.indices.len),
        .cluster_count = @intCast(mesh.clusters.len),
        .material_count = @intCast(mesh.materials.len),
        .texture_count = @intCast(mesh.textures.len),
        .voxel_level_count = @intCast(mesh.voxel_levels.len),
        .brick_count = @intCast(mesh.bricks.len),
        .voxel_count = @intCast(mesh.voxels.len),
        .bounds = mesh.bounds,
    };
    const parts = [_][]const u8{
        std.mem.asBytes(&header),            std.mem.sliceAsBytes(mesh.vertices),     std.mem.sliceAsBytes(mesh.indices),
        std.mem.sliceAsBytes(mesh.clusters), std.mem.sliceAsBytes(mesh.materials),    std.mem.sliceAsBytes(mesh.textures),
        mesh.texture_data,                   std.mem.sliceAsBytes(mesh.voxel_levels), std.mem.sliceAsBytes(mesh.bricks),
        std.mem.sliceAsBytes(mesh.voxels),
    };
    return std.mem.concat(gpa, u8, &parts);
}

/// Two levels of voxels for the tests: 2x1x1 voxels of 0.5, then one of 1, a brick each, three records.
const test_levels = [_]VoxelLevel{
    .{ .origin = .{ -1, -1, -1 }, .voxel_size = 0.5, .dims = .{ 2, 1, 1 }, .first_brick = 0, .first_voxel = 0 },
    .{ .origin = .{ -1, -1, -1 }, .voxel_size = 1, .dims = .{ 1, 1, 1 }, .first_brick = 1, .first_voxel = 2 },
};
const test_bricks = [_]Brick{ .{ .mask = .{ 0b11, 0 }, .base = 0 }, .{ .mask = .{ 1, 0 }, .base = 2 } };
const test_voxels = [_]Voxel{
    .{ .albedo = .{ 1, 2, 3 }, .coverage = .{ 4, 5, 6 }, .moment_diagonal = .{ 7, 8, 9 }, .moment_off_diagonal = .{ -1, -2, -3 }, .mean_normal = .{ 10, -11, 12 }, .roughness = 13 },
    .{ .albedo = .{ 255, 0, 0 }, .coverage = .{ 255, 255, 255 }, .moment_diagonal = .{ 0, 0, 0 }, .moment_off_diagonal = .{ 0, 0, 0 }, .mean_normal = .{ 0, 0, 0 }, .roughness = 0 },
    .{ .albedo = .{ 9, 9, 9 }, .coverage = .{ 1, 1, 1 }, .moment_diagonal = .{ 1, 1, 1 }, .moment_off_diagonal = .{ 127, -127, 0 }, .mean_normal = .{ -127, 0, 127 }, .roughness = 255 },
};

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
    const original: Mesh = .{
        .bounds = sphere,
        .vertices = &vertices,
        .indices = &indices,
        .clusters = &clusters,
        .materials = &materials,
        .textures = &textures,
        .texture_data = &texels,
        .voxel_levels = &test_levels,
        .bricks = &test_bricks,
        .voxels = &test_voxels,
    };
    const blob = try write(gpa, original);
    defer gpa.free(blob);
    const vertices_end = 56 + 3 * 32;
    const clusters_start = vertices_end + 6 * 4;
    const materials_start = clusters_start + 2 * 48;
    const textures_start = materials_start + 2 * 48;
    const levels_start = textures_start + 2 * 24 + 16;
    const bricks_start = levels_start + 2 * 48;
    try std.testing.expectEqual(@as(usize, bricks_start + 2 * 16 + 3 * 16), blob.len);

    const mesh = try read(blob);
    const again = try write(gpa, mesh);
    defer gpa.free(again);
    try std.testing.expectEqualSlices(u8, blob, again);
    try std.testing.expectEqual(@as(f32, 0.25), mesh.vertices[0].u);
    try std.testing.expectEqual(@as(u32, 1), mesh.clusters[0].material());
    try std.testing.expectEqual(@as(u32, 1), mesh.clusters[0].triangleCount());
    try std.testing.expectEqualSlices(u8, &.{ 3, 4, 5, 6 }, mesh.textureLevel(0, 1));
    try std.testing.expectEqualSlices(u8, &.{ 9, 9, 9, 9 }, mesh.textureLevel(1, 0));
    try std.testing.expectEqual(test_levels[1], mesh.voxel_levels[1]);
    try std.testing.expectEqual(@as(u64, 1), mesh.bricks[1].bits());
    try std.testing.expectEqual(test_voxels[2], mesh.voxels[2]);
    // Unaligned, as `@embedFile` data can be.
    const shifted = try gpa.alloc(u8, blob.len + 1);
    defer gpa.free(shifted);
    @memcpy(shifted[1..], blob);
    try std.testing.expectEqual(@as(u32, 2), (try read(shifted[1..])).indices[2]);
    // A mesh without voxels is valid.
    var plain = original;
    plain.voxel_levels = &.{};
    plain.bricks = &.{};
    plain.voxels = &.{};
    const plain_blob = try write(gpa, plain);
    defer gpa.free(plain_blob);
    try std.testing.expectEqual(@as(usize, 0), (try read(plain_blob)).voxels.len);

    for (0..blob.len) |len| if (read(blob[0..len])) |_| return error.TestUnexpectedResult else |_| {};
    try std.testing.expectError(error.InvalidBakedMesh, read(shifted)); // one byte too many, and shifted

    const bad = try gpa.dupe(u8, blob);
    defer gpa.free(bad);
    const Corruption = struct { offset: usize, value: u32, err: Error = error.InvalidBakedMesh };
    const nan: u32 = @bitCast(std.math.nan(f32));
    const corruptions = [_]Corruption{
        .{ .offset = 0, .value = 0x4d4c4742 + 1 }, // magic
        .{ .offset = 4, .value = 2, .err = error.UnsupportedBakedVersion },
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
        .{ .offset = clusters_start + 48 + 36, .value = nan },
        .{ .offset = materials_start + 48 + 16, .value = 2 }, // base colour texture past the table
        .{ .offset = materials_start + 48 + 20, .value = 7 }, // normal texture past the table
        .{ .offset = materials_start + 48 + 44, .value = 2 }, // two-sided flag not 0 or 1
        .{ .offset = materials_start + 48 + 40, .value = nan }, // alpha cutoff
        .{ .offset = textures_start, .value = 4 }, // width, so the data no longer adds up
        .{ .offset = textures_start, .value = 0 },
        .{ .offset = textures_start, .value = max_texture_size * 2 },
        .{ .offset = textures_start + 8, .value = 1 }, // mip chain cut short
        .{ .offset = textures_start + 12, .value = 2 }, // unknown format
        .{ .offset = textures_start + 24 + 16, .value = 8 }, // second texture overlapping the first
        .{ .offset = 28, .value = 0xffff_ffff, .err = error.VoxelCountsPastEnd }, // levels
        .{ .offset = 32, .value = 3, .err = error.VoxelCountsPastEnd }, // bricks
        .{ .offset = 36, .value = 4, .err = error.VoxelCountsPastEnd }, // records
        .{ .offset = 36, .value = 2 }, // records, leaving bytes over at the end
        // Level 0 five voxels wide: two bricks, so level 1's first brick is wrong.
        .{ .offset = levels_start + 16, .value = 5, .err = error.VoxelBricksMismatchLevels },
        .{ .offset = levels_start + 48 + 28, .value = 0, .err = error.VoxelBricksMismatchLevels }, // level 1's first brick
        .{ .offset = levels_start + 48 + 12, .value = @bitCast(@as(f32, 1.5)), .err = error.VoxelLevelsNotHalving }, // voxel size
        .{ .offset = levels_start + 48 + 20, .value = 2, .err = error.VoxelLevelsNotHalving }, // dims, still one brick
        .{ .offset = levels_start + 48 + 4, .value = 0, .err = error.VoxelLevelsNotHalving }, // origin
        .{ .offset = levels_start, .value = nan, .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 12, .value = @bitCast(-std.math.inf(f32)), .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 20, .value = 0, .err = error.VoxelLevelsNotHalving }, // dims 0
        .{ .offset = levels_start + 48 + 32, .value = 3, .err = error.VoxelRecordsOutOfOrder }, // level 1's first record, one off
        .{ .offset = levels_start + 48 + 32, .value = 1, .err = error.VoxelRecordsOutOfOrder },
        .{ .offset = levels_start + 32, .value = 1, .err = error.VoxelRecordsOutOfOrder },
        .{ .offset = bricks_start, .value = 0b101, .err = error.VoxelOutsideLevel }, // voxel (2, 0, 0) of a level 2 wide
        .{ .offset = bricks_start + 4, .value = 1, .err = error.VoxelOutsideLevel },
        .{ .offset = bricks_start, .value = 0b1, .err = error.VoxelRecordsOutOfOrder }, // one record fewer, so the next base is off
        .{ .offset = bricks_start, .value = 0, .err = error.VoxelRecordsOutOfOrder }, // records left over
        .{ .offset = bricks_start + 16 + 8, .value = 3, .err = error.VoxelBrickPastRecords },
        .{ .offset = bricks_start + 16 + 8, .value = 0xffff_ffff, .err = error.VoxelBrickPastRecords },
        .{ .offset = bricks_start + 16 + 8, .value = 1, .err = error.VoxelRecordsOutOfOrder },
    };
    for (corruptions) |c| {
        @memcpy(bad, blob);
        std.mem.writeInt(u32, bad[c.offset..][0..4], c.value, .little);
        std.testing.expectError(c.err, readDetailed(bad)) catch |err| {
            std.debug.print("corruption at offset {d} to {d}\n", .{ c.offset, c.value });
            return err;
        };
        // `read` names only the version.
        try std.testing.expectError(if (c.err == error.UnsupportedBakedVersion) c.err else error.InvalidBakedMesh, read(bad));
    }

    // Level structures no single word can break: a last level of several voxels, a level after the one of
    // one voxel, a brick no level owns, records no brick owns.
    const extra_level = test_levels ++ [1]VoxelLevel{.{ .origin = .{ -1, -1, -1 }, .voxel_size = 2, .dims = .{ 1, 1, 1 }, .first_brick = 2, .first_voxel = 3 }};
    const Variant = struct { levels: []const VoxelLevel, bricks: []const Brick, voxels: []const Voxel, err: Error };
    const variants = [_]Variant{
        .{ .levels = test_levels[0..1], .bricks = test_bricks[0..1], .voxels = test_voxels[0..2], .err = error.VoxelLastLevelNotOneVoxel },
        .{ .levels = &extra_level, .bricks = &(test_bricks ++ [1]Brick{.{ .mask = .{ 1, 0 }, .base = 3 }}), .voxels = &(test_voxels ++ test_voxels[0..1].*), .err = error.VoxelLevelsNotHalving },
        .{ .levels = &test_levels, .bricks = &(test_bricks ++ [1]Brick{.{ .mask = .{ 0, 0 }, .base = 3 }}), .voxels = &test_voxels, .err = error.VoxelBricksMismatchLevels },
        .{ .levels = &test_levels, .bricks = &test_bricks, .voxels = &(test_voxels ++ test_voxels[0..1].*), .err = error.VoxelRecordsOutOfOrder },
        .{ .levels = &.{}, .bricks = &.{}, .voxels = test_voxels[0..1], .err = error.VoxelRecordsOutOfOrder },
    };
    for (variants) |v| {
        var m = original;
        m.voxel_levels = v.levels;
        m.bricks = v.bricks;
        m.voxels = v.voxels;
        const b = try write(gpa, m);
        defer gpa.free(b);
        try std.testing.expectError(v.err, readDetailed(b));
    }
}
