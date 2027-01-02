const std = @import("std");
const builtin = @import("builtin");
pub const rigged = @import("rigged.zig");

comptime {
    std.debug.assert(builtin.cpu.arch.endian() == .little);
}

pub const magic = "BGLM".*;
pub const version: u32 = 10;
pub const max_triangles = 128;
pub const max_texture_size = 16384;
pub const no_texture = std.math.maxInt(u32);

pub const Header = extern struct {
    magic: [4]u8 = magic,
    version: u32 = version,
    vertex_count: u32,
    index_count: u32,
    cluster_count: u32,
    material_count: u32,
    texture_count: u32,
    voxel_level_count: u32,
    brick_count: u32,
    voxel_count: u32,
    section_count: u32,
    bounds: [4]f32,
};

const Section = extern struct { name: [8]u8, size: u64 };

const Extra = struct {
    parts: []align(1) const Part = &.{},
    places: []align(1) const Place = &.{},
    joints: []align(1) const Joints = &.{},
    follows: []align(1) const Follow = &.{},

    fn read(blob: []const u8, count: u32) Error!Extra {
        var extra: Extra = .{};
        var rest = blob;
        for (0..count) |_| {
            if (rest.len < @sizeOf(Section)) return error.InvalidBakedMesh;
            const s = std.mem.bytesToValue(Section, rest[0..@sizeOf(Section)]);
            rest = rest[@sizeOf(Section)..];
            if (s.size > rest.len) return error.InvalidBakedMesh;
            try extra.take(std.mem.sliceTo(&s.name, 0), rest[0..@intCast(s.size)]);
            rest = rest[@intCast(s.size)..];
        }
        if (rest.len != 0) return error.InvalidBakedMesh;
        return extra;
    }

    fn take(extra: *Extra, name: []const u8, data: []const u8) Error!void {
        inline for (comptime std.meta.fieldNames(Extra)) |field| if (std.mem.eql(u8, field, name)) {
            const T = @typeInfo(@FieldType(Extra, field)).pointer.child;
            if (data.len == 0 or data.len % @sizeOf(T) != 0 or @field(extra, field).len > 0) return error.InvalidBakedMesh;
            @field(extra, field) = std.mem.bytesAsSlice(T, data);
            return;
        };
        return error.InvalidBakedMesh;
    }
};

pub const Vertex = extern struct {
    position: [3]f32,
    /// Texture coordinates, glTF's convention: (0, 0) is the top left of the image, v grows downwards.
    u: f32 = 0,
    normal: [3]f32,
    v: f32 = 0,
};

pub const Joints = extern struct {
    leaf: [2]u32 = @splat(0),
    twig: u32 = unknown,
    bough: u32 = unknown,

    pub const unknown = 0;
    pub const none = 1;
    pub const lengths = [4]f32{ 0.6, 1.5, 3, 6 };

    pub fn leafAt(foot: [3]f32) [2]u32 {
        const c = coded(foot, .{ 1000, 1000, 1000 }, .{ 1 << 20, 1 << 20, 1 << 20 }, .{ (1 << 21) - 1, (1 << 22) - 1, (1 << 21) - 1 });
        return .{ c[0] | c[1] << 21, c[1] >> 11 | c[2] << 11 };
    }

    pub fn limb(foot: [3]f32, long: f32) u32 {
        const c = coded(foot, @splat(25), .{ 512, 128, 512 }, @splat(1023));
        const class: u32 = for (lengths[0..3], 0..) |most, k| {
            if (long <= most) break @intCast(k);
        } else 3;
        return @max(c[0] << 22 | c[1] << 12 | c[2] << 2 | class, 2);
    }

    pub fn footOf(code: u32) [3]f32 {
        return .{ (@as(f32, @floatFromInt(code >> 22)) - 512) / 25, (@as(f32, @floatFromInt(code >> 12 & 1023)) - 128) / 25, (@as(f32, @floatFromInt(code >> 2 & 1023)) - 512) / 25 };
    }

    fn coded(foot: @Vector(3, f32), steps: @Vector(3, f32), middle: @Vector(3, f32), most: @Vector(3, f32)) [3]u32 {
        return @as(@Vector(3, u32), @intFromFloat(@max(@as(@Vector(3, f32), @splat(1)), @min(@round(foot * steps) + middle, most))));
    }
};

pub const Follow = extern struct {
    at: [4]u16 = @splat(0),
    share: [4]u8 = .{ 255, 0, 0, 0 },
};

pub const Cluster = extern struct {
    self_sphere: [4]f32,
    parent_sphere: [4]f32,
    self_error: f32,
    parent_error: f32,
    index_offset: u32,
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

pub const Finish = extern struct {
    coat: f32 = 0,
    coat_roughness: f32 = 0.05,
    coat_tint: [3]f32 = .{ 1, 1, 1 },
    cloth: [3]f32 = .{ 0, 0, 0 },
    cloth_roughness: f32 = 0.5,
    skin: [3]f32 = .{ 0, 0, 0 },
    skin_depth: f32 = 0.08,
    through: [3]f32 = .{ 0, 0, 0 },
    glow: [3]f32 = .{ 0, 0, 0 },
    vary: f32 = 0,

    specular: f32 = 1,
    hair: f32 = 0,
    under: [4]f32 = .{ 1, 1, 1, 1 },
    brushed: f32 = 0,

    pub fn glows(f: Finish) bool {
        return @reduce(.Max, @as(@Vector(3, f32), f.glow)) > 0;
    }

    pub fn valid(f: Finish) bool {
        for (@as(*const [27]f32, @ptrCast(&f))) |v| if (!(v >= 0 and v <= std.math.floatMax(f32))) return false;
        for (f.under) |v| if (v < 1.0 / 64.0) return false;
        if (f.brushed > 1) return false;
        return @reduce(.Max, @as(@Vector(3, f32), f.skin)) == 0 or @reduce(.Max, @as(@Vector(3, f32), f.through)) == 0;
    }
};

pub const Made = struct {
    size: [2]f32,
    finish: Finish = .{},
    lying: bool = false,
    relief: f32 = 0,
    shaped: f32 = 0,
};

pub const Material = extern struct {
    base_color_factor: [4]f32 = .{ 1, 1, 1, 1 },
    base_color_texture: u32 = no_texture,
    /// Linear, tangent space, xyz in rgb as glTF stores it.
    normal_texture: u32 = no_texture,
    /// Linear; roughness in green, metallic in blue, as glTF stores them.
    metallic_roughness_texture: u32 = no_texture,
    normal_scale: f32 = 1,
    metallic_factor: f32 = 1,
    roughness_factor: f32 = 1,
    alpha_cutoff: f32 = 0,
    two_sided: u32 = 0,
    through: [3]f32 = .{ 1, 1, 1 },
    error_scale: f32 = 1,
    finish: Finish = .{},
    finish_masked: u32 = 0,

    pub const usually_through = 0.62;

    pub fn sends(m: Material) [3]f32 {
        var o: [3]f32 = undefined;
        for (&o, m.through, m.finish.under[0..3]) |*x, t, under| x.* = ((1 + if (m.finish_masked != 0) under else 1) / 2 + usually_through * t) / (1 + usually_through);
        return o;
    }
};

pub const Format = enum(u32) {
    rgba8_unorm = 0,
    rgba8_srgb = 1,
    bc7_unorm = 2,
    bc7_srgb = 3,
    /// BC4 of red then BC4 of green.
    bc5_unorm = 4,
    _,

    pub fn compressed(f: Format) bool {
        return f == .bc7_unorm or f == .bc7_srgb or f == .bc5_unorm;
    }
};

pub const Texture = extern struct {
    width: u32,
    height: u32,
    mip_count: u32,
    format: Format,
    offset: u64,

    pub fn levelSize(t: Texture, level: u32) [2]u32 {
        return .{ @max(1, t.width >> @intCast(level)), @max(1, t.height >> @intCast(level)) };
    }

    pub fn levelBytes(t: Texture, level: u32) u64 {
        const s = t.levelSize(level);
        if (t.format.compressed()) return @as(u64, (s[0] + 3) / 4) * ((s[1] + 3) / 4) * 16;
        return @as(u64, s[0]) * s[1] * 4;
    }

    pub fn levelOffset(t: Texture, level: u32) u64 {
        var sum: u64 = 0;
        for (0..level) |l| sum += t.levelBytes(@intCast(l));
        return sum;
    }
};

pub fn mipCount(width: u32, height: u32) u32 {
    return std.math.log2_int(u32, @max(width, height)) + 1;
}

/// BC7's interpolation weights out of 64 for 4-bit indices.
pub const bc7_weights = [16]u32{ 0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64 };

/// BC7's mode 6: endpoints of 7 bits per channel and a shared low bit each, 4-bit indices, the first texel's index with its
/// top bit left out.
pub fn decodeBc7(block: *const [16]u8) [16][4]u8 {
    const bits = std.mem.readInt(u128, block, .little);
    var ends: [2][4]u32 = undefined;
    for (0..2) |k| for (0..4) |c| {
        const high: u32 = @truncate(bits >> @intCast(7 + c * 14 + k * 7) & 0x7f);
        ends[k][c] = high << 1 | @as(u32, @truncate(bits >> @intCast(63 + k) & 1));
    };
    var out: [16][4]u8 = undefined;
    for (&out, 0..) |*texel, i| {
        const index: usize = @truncate(if (i == 0) bits >> 65 & 7 else bits >> @intCast(64 + i * 4) & 15);
        const w = bc7_weights[index];
        for (texel, ends[0], ends[1]) |*t, e0, e1| t.* = @intCast(((64 - w) * e0 + w * e1 + 32) >> 6);
    }
    return out;
}

pub fn bc4Palette(r0: u8, r1: u8) [8]u8 {
    const a: u32 = r0;
    const b: u32 = r1;
    var p: [8]u8 = .{ r0, r1, 0, 0, 0, 0, 0, 255 };
    if (r0 > r1) {
        for (2..8) |i| p[i] = @intCast(((8 - i) * a + (i - 1) * b + 3) / 7);
    } else {
        for (2..6) |i| p[i] = @intCast(((6 - i) * a + (i - 1) * b + 2) / 5);
    }
    return p;
}

/// A BC4 block: two endpoints, then a 3-bit index per value from the lowest bits.
pub fn decodeBc4(block: *const [8]u8) [16]u8 {
    const p = bc4Palette(block[0], block[1]);
    const bits = std.mem.readInt(u48, block[2..8], .little);
    var out: [16]u8 = undefined;
    for (&out, 0..) |*v, i| v.* = p[@truncate(bits >> @intCast(i * 3) & 7)];
    return out;
}

pub fn decodeBc5(block: *const [16]u8) [16][4]u8 {
    const r = decodeBc4(block[0..8]);
    const g = decodeBc4(block[8..16]);
    var out: [16][4]u8 = undefined;
    for (&out, r, g) |*t, x, y| t.* = .{ x, y, 0, 255 };
    return out;
}

pub fn decodeLevel(format: Format, data: []const u8, width: u32, height: u32, out: []u8) void {
    const blocks_wide = (width + 3) / 4;
    for (0..(height + 3) / 4) |by| for (0..blocks_wide) |bx| {
        const block = data[(by * blocks_wide + bx) * 16 ..][0..16];
        const texels = if (format == .bc5_unorm) decodeBc5(block) else decodeBc7(block);
        for (texels, 0..) |t, i| {
            const x = bx * 4 + i % 4;
            const y = by * 4 + i / 4;
            if (x < width and y < height) out[(y * width + x) * 4 ..][0..4].* = t;
        }
    };
}

pub const VoxelLevel = extern struct {
    origin: [3]f32,
    voxel_size: f32,
    dims: [3]u32,
    first_brick: u32,
    first_voxel: u32,
    _pad: [3]u32 = .{ 0, 0, 0 },

    pub fn brickDims(l: VoxelLevel) [3]u32 {
        return .{ (l.dims[0] + 3) / 4, (l.dims[1] + 3) / 4, (l.dims[2] + 3) / 4 };
    }
};

pub const Brick = extern struct {
    mask: [2]u32,
    base: u32,
    _pad: u32 = 0,

    pub fn bits(b: Brick) u64 {
        return @as(u64, b.mask[1]) << 32 | b.mask[0];
    }
};

pub const Voxel = extern struct {
    albedo: [3]u8,
    coverage: [3]u8,
    moment_diagonal: [3]u8,
    moment_off_diagonal: [3]i8,
    mean_normal: [3]i8,
    roughness: u8,
};

pub const Part = extern struct {
    bounds: [4]f32,
    vertex_count: u32,
    index_count: u32,
    cluster_count: u32,
};

pub const Place = extern struct {
    position: [3]f32,
    scale: f32,
    rotation: [4]f32,
    part: u32,

    pub fn point(at: Place, p: [3]f32) [3]f32 {
        const V = @Vector(3, f32);
        return @as(V, at.position) + @as(V, at.way(p)) * @as(V, @splat(at.scale));
    }

    pub fn way(at: Place, d: [3]f32) [3]f32 {
        const V = @Vector(3, f32);
        const u: V = at.rotation[0..3].*;
        const t = cross(u, d) * @as(V, @splat(2));
        return @as(V, d) + t * @as(V, @splat(at.rotation[3])) + cross(u, t);
    }

    fn cross(a: @Vector(3, f32), b: @Vector(3, f32)) @Vector(3, f32) {
        return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
    }
};

pub const Mesh = struct {
    bounds: [4]f32,
    vertices: []align(1) const Vertex,
    indices: []align(1) const u32,
    clusters: []align(1) const Cluster,
    materials: []align(1) const Material,
    textures: []align(1) const Texture,
    texture_data: []const u8,
    voxel_levels: []align(1) const VoxelLevel = &.{},
    bricks: []align(1) const Brick = &.{},
    voxels: []align(1) const Voxel = &.{},
    part_vertices: []align(1) const Vertex = &.{},
    part_indices: []align(1) const u32 = &.{},
    part_clusters: []align(1) const Cluster = &.{},
    parts: []align(1) const Part = &.{},
    places: []align(1) const Place = &.{},
    joints: []align(1) const Joints = &.{},
    follows: []align(1) const Follow = &.{},

    pub fn part(m: Mesh, index: usize) Mesh {
        var first: @Vector(3, usize) = @splat(0);
        for (m.parts[0..index]) |p| first += .{ p.vertex_count, p.index_count, p.cluster_count };
        const p = m.parts[index];
        return .{
            .bounds = p.bounds,
            .vertices = m.part_vertices[first[0]..][0..p.vertex_count],
            .indices = m.part_indices[first[1]..][0..p.index_count],
            .clusters = m.part_clusters[first[2]..][0..p.cluster_count],
            .materials = m.materials,
            .textures = m.textures,
            .texture_data = m.texture_data,
        };
    }

    pub fn standIn(m: Mesh) ?u32 {
        if (m.parts.len == 0) return null;
        const last: u32 = @intCast(m.parts.len - 1);
        for (m.places) |p| if (p.part == last) return null;
        return last;
    }

    pub fn textureLevel(m: Mesh, texture: u32, level: u32) []const u8 {
        const t = m.textures[texture];
        return m.texture_data[@intCast(t.offset + t.levelOffset(level))..][0..@intCast(t.levelBytes(level))];
    }
};

pub const Error = error{
    InvalidBakedMesh,
    UnsupportedBakedVersion,
    TextureFormatUnknown,
    TextureSizeInvalid,
    TextureMipCountWrong,
    TextureOffsetWrong,
    TextureDataPastEnd,
    TextureBlockNotMode6,
    TextureFormatWrongForUse,
    VoxelCountsPastEnd,
    VoxelBricksMismatchLevels,
    VoxelLevelsNotHalving,
    VoxelLastLevelNotOneVoxel,
    VoxelOutsideLevel,
    VoxelBrickPastRecords,
    VoxelRecordsOutOfOrder,
};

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
        if (std.enums.tagName(Format, t.format) == null) return error.TextureFormatUnknown;
        if (t.width == 0 or t.height == 0 or t.width > max_texture_size or t.height > max_texture_size) return error.TextureSizeInvalid;
        if (t.format.compressed() and (t.width % 4 != 0 or t.height % 4 != 0)) return error.TextureSizeInvalid;
        if (t.mip_count != mipCount(t.width, t.height)) return error.TextureMipCountWrong;
        if (t.offset != data_size) return error.TextureOffsetWrong;
        data_size += t.levelOffset(t.mip_count);
    }
    const data_end = texture_end + data_size;
    if (data_end > blob.len) return error.TextureDataPastEnd;
    const level_end = data_end + @as(u64, h.voxel_level_count) * @sizeOf(VoxelLevel);
    const brick_end = level_end + @as(u64, h.brick_count) * @sizeOf(Brick);
    const voxel_end = brick_end + @as(u64, h.voxel_count) * @sizeOf(Voxel);
    if (voxel_end > blob.len) return error.VoxelCountsPastEnd;
    const extra = try Extra.read(blob[@intCast(voxel_end)..], h.section_count);
    for ([_]usize{ extra.joints.len, extra.follows.len }) |n| if (n != 0 and n != h.vertex_count) return error.InvalidBakedMesh;
    var in_parts: @Vector(3, u64) = @splat(0);
    for (extra.parts) |p| {
        if (p.cluster_count == 0) return error.InvalidBakedMesh;
        in_parts += .{ p.vertex_count, p.index_count, p.cluster_count };
    }
    const all: @Vector(3, u64) = .{ h.vertex_count, h.index_count, h.cluster_count };
    if (@reduce(.Or, in_parts > all)) return error.InvalidBakedMesh;
    const own = all - in_parts;
    for (extra.places) |p| {
        if (p.part >= extra.parts.len or !(p.scale > 0)) return error.InvalidBakedMesh;
        for (p.position ++ p.rotation ++ [1]f32{p.scale}) |x| if (!std.math.isFinite(x)) return error.InvalidBakedMesh;
    }
    const vertices = std.mem.bytesAsSlice(Vertex, blob[@sizeOf(Header)..@intCast(vertex_end)]);
    const indices = std.mem.bytesAsSlice(u32, blob[@intCast(vertex_end)..@intCast(index_end)]);
    const clusters = std.mem.bytesAsSlice(Cluster, blob[@intCast(index_end)..@intCast(cluster_end)]);

    const mesh: Mesh = .{
        .bounds = h.bounds,
        .vertices = vertices[0..@intCast(own[0])],
        .indices = indices[0..@intCast(own[1])],
        .clusters = clusters[0..@intCast(own[2])],
        .part_vertices = vertices[@intCast(own[0])..],
        .part_indices = indices[@intCast(own[1])..],
        .part_clusters = clusters[@intCast(own[2])..],
        .parts = extra.parts,
        .places = extra.places,
        .joints = extra.joints,
        .follows = extra.follows,
        .materials = std.mem.bytesAsSlice(Material, blob[@intCast(cluster_end)..@intCast(material_end)]),
        .textures = textures,
        .texture_data = blob[@intCast(texture_end)..@intCast(data_end)],
        .voxel_levels = std.mem.bytesAsSlice(VoxelLevel, blob[@intCast(data_end)..@intCast(level_end)]),
        .bricks = std.mem.bytesAsSlice(Brick, blob[@intCast(level_end)..@intCast(brick_end)]),
        .voxels = std.mem.bytesAsSlice(Voxel, blob[@intCast(brick_end)..@intCast(voxel_end)]),
    };
    for (mesh.materials) |m| {
        const uses = [_]struct { u32, [2]Format }{
            .{ m.base_color_texture, .{ .rgba8_srgb, .bc7_srgb } },
            .{ m.normal_texture, .{ .rgba8_unorm, .bc5_unorm } },
            .{ m.metallic_roughness_texture, .{ .rgba8_unorm, .bc7_unorm } },
        };
        for (uses) |u| if (u[0] != no_texture) {
            if (u[0] >= h.texture_count) return error.InvalidBakedMesh;
            if (std.mem.indexOfScalar(Format, &u[1], textures[u[0]].format) == null) return error.TextureFormatWrongForUse;
        };
        if (m.two_sided > 2 or m.finish_masked > 1 or !m.finish.valid() or !(m.error_scale > 0 and std.math.isFinite(m.error_scale)) or !(m.alpha_cutoff >= -1 and m.alpha_cutoff <= 1)) return error.InvalidBakedMesh;
        for (m.through) |t| if (!(t >= 0 and std.math.isFinite(t))) return error.InvalidBakedMesh;
    }
    for (textures) |t| if (t.format == .bc7_unorm or t.format == .bc7_srgb) {
        const data = mesh.texture_data[@intCast(t.offset)..][0..@intCast(t.levelOffset(t.mip_count))];
        var at: usize = 0;
        while (at < data.len) : (at += 16) if (data[at] & 0x7f != 0x40) return error.TextureBlockNotMode6;
    };
    try checkClusters(mesh);
    for (0..mesh.parts.len) |i| try checkClusters(mesh.part(i));
    try checkVoxels(mesh);
    return mesh;
}

fn checkClusters(mesh: Mesh) Error!void {
    for (mesh.indices) |i| if (i >= mesh.vertices.len) return error.InvalidBakedMesh;
    for (mesh.clusters, 0..) |c, n| {
        const triangles = c.triangleCount();
        if (triangles == 0 or triangles > max_triangles or c.material() >= mesh.materials.len) return error.InvalidBakedMesh;
        if (@as(u64, c.index_offset) + triangles * 3 > mesh.indices.len) return error.InvalidBakedMesh;
        if (n > 0 and !(mesh.clusters[n - 1].parent_error >= c.parent_error)) return error.InvalidBakedMesh;
    }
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
        const count = @as(u64, bd[0]) * bd[1] * bd[2];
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

fn inside(dims: [3]u32, brick: [3]u32) u64 {
    var mask: u64 = 0;
    for (0..64) |bit| {
        const v = [3]u64{ brick[0] * 4 + bit % 4, brick[1] * 4 + bit / 4 % 4, brick[2] * 4 + bit / 16 };
        if (v[0] < dims[0] and v[1] < dims[1] and v[2] < dims[2]) mask |= @as(u64, 1) << @intCast(bit);
    }
    return mask;
}

pub fn read(blob: []const u8) error{ InvalidBakedMesh, UnsupportedBakedVersion }!Mesh {
    return readDetailed(blob) catch |err| switch (err) {
        error.UnsupportedBakedVersion => error.UnsupportedBakedVersion,
        else => error.InvalidBakedMesh,
    };
}

pub fn write(gpa: std.mem.Allocator, mesh: Mesh) ![]u8 {
    const names = comptime std.meta.fieldNames(Extra);
    var heads: [names.len]Section = undefined;
    var extra: [2 * names.len][]const u8 = @splat("");
    var section_count: u32 = 0;
    inline for (names, 0..) |name, i| if (@field(mesh, name).len > 0) {
        const data = std.mem.sliceAsBytes(@field(mesh, name));
        heads[i] = .{ .name = @splat(0), .size = data.len };
        heads[i].name[0..name.len].* = name[0..name.len].*;
        extra[2 * i ..][0..2].* = .{ std.mem.asBytes(&heads[i]), data };
        section_count += 1;
    };
    const header: Header = .{
        .vertex_count = @intCast(mesh.vertices.len + mesh.part_vertices.len),
        .index_count = @intCast(mesh.indices.len + mesh.part_indices.len),
        .cluster_count = @intCast(mesh.clusters.len + mesh.part_clusters.len),
        .material_count = @intCast(mesh.materials.len),
        .texture_count = @intCast(mesh.textures.len),
        .voxel_level_count = @intCast(mesh.voxel_levels.len),
        .brick_count = @intCast(mesh.bricks.len),
        .voxel_count = @intCast(mesh.voxels.len),
        .section_count = section_count,
        .bounds = mesh.bounds,
    };
    const sections = [_][]const u8{
        std.mem.asBytes(&header),
        std.mem.sliceAsBytes(mesh.vertices),
        std.mem.sliceAsBytes(mesh.part_vertices),
        std.mem.sliceAsBytes(mesh.indices),
        std.mem.sliceAsBytes(mesh.part_indices),
        std.mem.sliceAsBytes(mesh.clusters),
        std.mem.sliceAsBytes(mesh.part_clusters),
        std.mem.sliceAsBytes(mesh.materials),
        std.mem.sliceAsBytes(mesh.textures),
        mesh.texture_data,
        std.mem.sliceAsBytes(mesh.voxel_levels),
        std.mem.sliceAsBytes(mesh.bricks),
        std.mem.sliceAsBytes(mesh.voxels),
    } ++ extra;
    return std.mem.concat(gpa, u8, &sections);
}

fn bc7Test(index: u4) [16]u8 {
    var bits: u128 = 1 << 6;
    for (0..4) |c| bits |= @as(u128, 0x7f) << @intCast(7 + c * 14 + 7);
    bits |= 1 << 64;
    bits |= @as(u128, index & 7) << 65;
    for (1..16) |i| bits |= @as(u128, index) << @intCast(64 + i * 4);
    var block: [16]u8 = undefined;
    std.mem.writeInt(u128, &block, bits, .little);
    return block;
}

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
    const materials = [_]Material{ .{}, .{ .base_color_texture = 1, .normal_texture = 0, .metallic_roughness_texture = 2, .alpha_cutoff = 0.5, .two_sided = 1, .finish = .{ .coat = 0.5 }, .finish_masked = 1 } };
    const textures = [_]Texture{
        .{ .width = 2, .height = 1, .mip_count = 2, .format = .rgba8_unorm, .offset = 0 },
        .{ .width = 1, .height = 1, .mip_count = 1, .format = .rgba8_srgb, .offset = 12 },
        .{ .width = 4, .height = 4, .mip_count = 3, .format = .bc7_unorm, .offset = 16 },
    };
    const bc7_blocks = [3][16]u8{ bc7Test(0), bc7Test(15), bc7Test(7) };
    const texels = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 3, 4, 5, 6, 9, 9, 9, 9 } ++ bc7_blocks[0] ++ bc7_blocks[1] ++ bc7_blocks[2];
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
    const vertices_end = 60 + 3 * 32;
    const clusters_start = vertices_end + 6 * 4;
    const materials_start = clusters_start + 2 * 48;
    const textures_start = materials_start + 2 * 176;
    const data_start = textures_start + 3 * 24;
    const levels_start = data_start + 16 + 3 * 16;
    const bricks_start = levels_start + 2 * 48;
    try std.testing.expectEqual(@as(usize, bricks_start + 2 * 16 + 3 * 16), blob.len);

    const mesh = try read(blob);
    const again = try write(gpa, mesh);
    defer gpa.free(again);
    try std.testing.expectEqualSlices(u8, blob, again);
    try std.testing.expectEqual(@as(f32, 0.25), mesh.vertices[0].u);
    try std.testing.expectEqual(materials[1], mesh.materials[1]);
    try std.testing.expectEqual(@as(u32, 1), mesh.clusters[0].material());
    try std.testing.expectEqual(@as(u32, 1), mesh.clusters[0].triangleCount());
    try std.testing.expectEqualSlices(u8, &.{ 3, 4, 5, 6 }, mesh.textureLevel(0, 1));
    try std.testing.expectEqualSlices(u8, &.{ 9, 9, 9, 9 }, mesh.textureLevel(1, 0));
    try std.testing.expectEqualSlices(u8, &bc7_blocks[1], mesh.textureLevel(2, 1));
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, decodeBc7(&bc7_blocks[1])[5]);
    try std.testing.expectEqual([4]u8{ 0, 0, 0, 0 }, decodeBc7(&bc7_blocks[0])[0]);
    try std.testing.expectEqual(test_levels[1], mesh.voxel_levels[1]);
    try std.testing.expectEqual(@as(u64, 1), mesh.bricks[1].bits());
    try std.testing.expectEqual(test_voxels[2], mesh.voxels[2]);
    const shifted = try gpa.alloc(u8, blob.len + 1);
    defer gpa.free(shifted);
    @memcpy(shifted[1..], blob);
    try std.testing.expectEqual(@as(u32, 2), (try read(shifted[1..])).indices[2]);
    var plain = original;
    plain.voxel_levels = &.{};
    plain.bricks = &.{};
    plain.voxels = &.{};
    const plain_blob = try write(gpa, plain);
    defer gpa.free(plain_blob);
    try std.testing.expectEqual(@as(usize, 0), (try read(plain_blob)).voxels.len);
    plain.texture_data = texels[0 .. texels.len - 1];
    const short = try write(gpa, plain);
    defer gpa.free(short);
    try std.testing.expectError(error.TextureDataPastEnd, readDetailed(short));

    var parted = original;
    const places = [_]Place{ .{ .position = .{ 1, 2, 3 }, .scale = 2, .rotation = .{ 0, 0, 0, 1 }, .part = 0 }, .{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 1, 0, 0 }, .part = 0 } };
    parted.part_vertices = &vertices;
    parted.part_indices = &indices;
    parted.part_clusters = &clusters;
    parted.parts = &.{.{ .bounds = sphere, .vertex_count = 3, .index_count = 6, .cluster_count = 2 }};
    parted.places = &places;
    const joints = @as([6]Joints, @splat(.{ .twig = 7 }));
    const follows = @as([6]Follow, @splat(.{ .at = .{ 1, 2, 3, 4 }, .share = .{ 100, 100, 50, 5 } }));
    parted.joints = &joints;
    parted.follows = &follows;
    const parted_blob = try write(gpa, parted);
    defer gpa.free(parted_blob);
    const whole = try read(parted_blob);
    try std.testing.expectEqual(@as(usize, 2), whole.clusters.len);
    try std.testing.expectEqual(clusters[1], whole.part(0).clusters[1]);
    try std.testing.expectEqual(places[1], whole.places[1]);
    try std.testing.expectEqual(joints[5], whole.joints[5]);
    try std.testing.expectEqual(follows[5], whole.follows[5]);
    for (0..parted_blob.len) |len| if (read(parted_blob[0..len])) |_| return error.TestUnexpectedResult else |_| {};
    const last_place = parted_blob.len - 2 * 16 - 6 * (16 + 12);
    std.mem.writeInt(u32, parted_blob[last_place - 4 ..][0..4], 1, .little);
    try std.testing.expectError(error.InvalidBakedMesh, read(parted_blob));
    std.mem.writeInt(u32, parted_blob[last_place - 4 ..][0..4], 0, .little);
    _ = try read(parted_blob);
    parted_blob[last_place] = 'k';
    try std.testing.expectError(error.InvalidBakedMesh, read(parted_blob));

    for (0..blob.len) |len| if (read(blob[0..len])) |_| return error.TestUnexpectedResult else |_| {};
    try std.testing.expectError(error.InvalidBakedMesh, read(shifted));

    const bad = try gpa.dupe(u8, blob);
    defer gpa.free(bad);
    const Corruption = struct { offset: usize, value: u32, err: Error = error.InvalidBakedMesh };
    const nan: u32 = @bitCast(std.math.nan(f32));
    const corruptions = [_]Corruption{
        .{ .offset = 0, .value = 0x4d4c4742 + 1 },
        .{ .offset = 4, .value = 7, .err = error.UnsupportedBakedVersion },
        .{ .offset = 8, .value = 4, .err = error.TextureMipCountWrong },
        .{ .offset = 12, .value = 5 },
        .{ .offset = 16, .value = 0xffff_ffff },
        .{ .offset = 24, .value = 0xffff_ffff },
        .{ .offset = vertices_end + 4, .value = 3 },
        .{ .offset = clusters_start + 40, .value = 4 },
        .{ .offset = clusters_start + 40, .value = 0xffff_fffe },
        .{ .offset = clusters_start + 44, .value = Cluster.pack(0, 0) },
        .{ .offset = clusters_start + 44, .value = Cluster.pack(max_triangles + 1, 0) },
        .{ .offset = clusters_start + 44, .value = Cluster.pack(1, 2) },
        .{ .offset = clusters_start + 36, .value = @bitCast(@as(f32, 0.05)) },
        .{ .offset = clusters_start + 48 + 36, .value = nan },
        .{ .offset = materials_start + 176 + 16, .value = 3 },
        .{ .offset = materials_start + 176 + 20, .value = 7 },
        .{ .offset = materials_start + 176 + 44, .value = 3 },
        .{ .offset = materials_start + 176 + 40, .value = nan },
        .{ .offset = materials_start + 176 + 52, .value = nan },
        .{ .offset = materials_start + 176 + 60, .value = 0 },
        .{ .offset = materials_start + 176 + 64, .value = nan },
        .{ .offset = materials_start + 176 + 152, .value = 0 },
        .{ .offset = materials_start + 176 + 168, .value = @bitCast(@as(f32, 1.5)) },
        .{ .offset = materials_start + 176 + 172, .value = 2 },
        .{ .offset = textures_start, .value = 4, .err = error.TextureMipCountWrong },
        .{ .offset = textures_start, .value = 0, .err = error.TextureSizeInvalid },
        .{ .offset = textures_start, .value = max_texture_size * 2, .err = error.TextureSizeInvalid },
        .{ .offset = textures_start + 8, .value = 1, .err = error.TextureMipCountWrong },
        .{ .offset = textures_start + 12, .value = 9, .err = error.TextureFormatUnknown },
        .{ .offset = textures_start + 12, .value = @backingInt(Format.bc7_unorm), .err = error.TextureSizeInvalid },
        .{ .offset = textures_start + 24 + 16, .value = 8, .err = error.TextureOffsetWrong },
        .{ .offset = textures_start + 2 * 24 + 16, .value = 32, .err = error.TextureOffsetWrong },
        .{ .offset = textures_start + 2 * 24 + 4, .value = 6, .err = error.TextureSizeInvalid },
        .{ .offset = textures_start + 24 + 12, .value = @backingInt(Format.rgba8_unorm), .err = error.TextureFormatWrongForUse },
        .{ .offset = textures_start + 12, .value = @backingInt(Format.rgba8_srgb), .err = error.TextureFormatWrongForUse },
        .{ .offset = textures_start + 2 * 24 + 12, .value = @backingInt(Format.bc5_unorm), .err = error.TextureFormatWrongForUse },
        .{ .offset = data_start + 16 + 16, .value = 1, .err = error.TextureBlockNotMode6 },
        .{ .offset = 28, .value = 0xffff_ffff, .err = error.VoxelCountsPastEnd },
        .{ .offset = 32, .value = 3, .err = error.VoxelCountsPastEnd },
        .{ .offset = 36, .value = 4, .err = error.VoxelCountsPastEnd },
        .{ .offset = 36, .value = 2 },
        .{ .offset = 40, .value = 1 },
        .{ .offset = levels_start + 16, .value = 5, .err = error.VoxelBricksMismatchLevels },
        .{ .offset = levels_start + 48 + 28, .value = 0, .err = error.VoxelBricksMismatchLevels },
        .{ .offset = levels_start + 48 + 12, .value = @bitCast(@as(f32, 1.5)), .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 48 + 20, .value = 2, .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 48 + 4, .value = 0, .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start, .value = nan, .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 12, .value = @bitCast(-std.math.inf(f32)), .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 20, .value = 0, .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 48 + 32, .value = 3, .err = error.VoxelRecordsOutOfOrder },
        .{ .offset = levels_start + 48 + 32, .value = 1, .err = error.VoxelRecordsOutOfOrder },
        .{ .offset = levels_start + 32, .value = 1, .err = error.VoxelRecordsOutOfOrder },
        .{ .offset = bricks_start, .value = 0b101, .err = error.VoxelOutsideLevel },
        .{ .offset = bricks_start + 4, .value = 1, .err = error.VoxelOutsideLevel },
        .{ .offset = bricks_start, .value = 0b1, .err = error.VoxelRecordsOutOfOrder },
        .{ .offset = bricks_start, .value = 0, .err = error.VoxelRecordsOutOfOrder },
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
        try std.testing.expectError(if (c.err == error.UnsupportedBakedVersion) c.err else error.InvalidBakedMesh, read(bad));
    }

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
