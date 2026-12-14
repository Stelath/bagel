//! A glTF 2.0 reader for the bake: `.gltf` with external files, and `.glb`. Triangle primitives with
//! positions, normals, the first set of texture coordinates and any type of indices; the default scene's
//! node hierarchy flattened into one mesh in world space; metallic-roughness materials with their PNG
//! textures. Anything else that would change what the mesh looks like is an error naming it, never skipped.

const std = @import("std");
const baked = @import("baked");
const bake = @import("bake.zig");
const png = @import("png.zig");

pub const Error = error{
    MalformedGltf,
    UnsupportedGltfVersion,
    GltfHasNoScene,
    DracoCompressionUnsupported,
    MeshoptCompressionUnsupported,
    /// KHR_texture_basisu, or an image in KTX2.
    Ktx2Unsupported,
    /// Any other extension; `detail` names it.
    GltfExtensionUnsupported,
    JpegUnsupported,
    /// An image neither PNG, JPEG nor KTX2.
    UnsupportedImageFormat,
    DataUriUnsupported,
    SparseAccessorsUnsupported,
    SkinsUnsupported,
    MorphTargetsUnsupported,
    AnimationsUnsupported,
    /// COLOR_0.
    VertexColorsUnsupported,
    /// Points, lines, strips or fans.
    PrimitiveModeUnsupported,
    MissingNormals,
    /// A textured material on a primitive without TEXCOORD_0.
    MissingTexCoords,
    /// A texture that reads a set of texture coordinates other than the first.
    TexCoordSetUnsupported,
    /// A sampler that clamps or mirrors; every baked texture repeats.
    SamplerWrapUnsupported,
    OcclusionTextureUnsupported,
    EmissiveUnsupported,
    /// alphaMode BLEND; the engine draws no transparency.
    AlphaBlendUnsupported,
} || png.Error || std.Io.Dir.ReadFileAllocError || std.mem.Allocator.Error;

pub const Model = struct {
    input: bake.Input,
    /// Every file read, the glTF or GLB first.
    files: []const []const u8,
};

/// Reads the `.gltf` or `.glb` file at `path` in `dir` and the files it refers to. Everything is allocated
/// in `arena`. On failure `detail` names the extension, file or JSON path at fault, when there is one.
pub fn load(arena: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, path: []const u8, detail: *[]const u8) Error!Model {
    detail.* = path;
    var r: Reader = .{ .arena = arena, .io = io, .dir = dir, .base = std.fs.path.dirname(path), .detail = detail, .doc = undefined };
    const bytes = try r.readFile(path);
    var json: []const u8 = bytes;
    var bin: ?[]const u8 = null;
    if (std.mem.startsWith(u8, bytes, "glTF")) json, bin = try splitGlb(bytes);
    r.doc = std.json.parseFromSliceLeaky(Document, arena, json, .{ .ignore_unknown_fields = true }) catch return error.MalformedGltf;
    const doc = r.doc;
    if (!std.mem.startsWith(u8, doc.asset.version, "2.")) return error.UnsupportedGltfVersion;
    for ([_][]const []const u8{ doc.extensionsRequired, doc.extensionsUsed }) |list| for (list) |name| {
        detail.* = name;
        if (std.mem.eql(u8, name, "KHR_draco_mesh_compression")) return error.DracoCompressionUnsupported;
        if (std.mem.eql(u8, name, "EXT_meshopt_compression") or std.mem.eql(u8, name, "KHR_meshopt_compression")) return error.MeshoptCompressionUnsupported;
        if (std.mem.eql(u8, name, "KHR_texture_basisu")) return error.Ktx2Unsupported;
        return error.GltfExtensionUnsupported;
    };
    if (doc.skins.len > 0) return error.SkinsUnsupported;
    if (doc.animations.len > 0) return error.AnimationsUnsupported;

    r.buffers = try arena.alloc([]const u8, doc.buffers.len);
    for (doc.buffers, r.buffers, 0..) |b, *data, i| {
        data.* = if (b.uri) |uri| try r.readUri(uri) else if (i == 0) bin orelse return error.MalformedGltf else return error.MalformedGltf;
        if (data.len < b.byteLength) return error.MalformedGltf;
    }
    r.images = try arena.alloc(?png.Image, doc.images.len);
    @memset(r.images, null);
    const materials = try arena.alloc(baked.Material, doc.materials.len);
    for (doc.materials, materials, 0..) |m, *out, i| {
        detail.* = try std.fmt.allocPrint(arena, "materials[{d}]", .{i});
        out.* = try r.material(m);
    }
    r.materials = .fromOwnedSlice(materials);

    detail.* = path;
    if ((doc.scene orelse 0) >= doc.scenes.len) return error.GltfHasNoScene;
    const scene = doc.scenes[doc.scene orelse 0];
    r.visited = try arena.alloc(bool, doc.nodes.len);
    @memset(r.visited, false);
    for (scene.nodes) |n| try r.node(n, identity);
    if (r.indices.items.len == 0) return error.MalformedGltf;
    return .{
        .input = .{ .vertices = r.vertices.items, .indices = r.indices.items, .triangle_materials = r.triangle_materials.items, .materials = r.materials.items, .textures = r.textures.items },
        .files = r.files.items,
    };
}

/// The JSON chunk and the binary chunk, if any, of a GLB file.
fn splitGlb(bytes: []const u8) Error!struct { []const u8, ?[]const u8 } {
    if (bytes.len < 20) return error.MalformedGltf;
    if (std.mem.readInt(u32, bytes[4..8], .little) != 2) return error.UnsupportedGltfVersion;
    const total = std.mem.readInt(u32, bytes[8..12], .little);
    if (total > bytes.len) return error.MalformedGltf;
    var rest = bytes[12..total];
    var chunks: [2]?[]const u8 = .{ null, null };
    for (&chunks, [_]u32{ 0x4E4F534A, 0x004E4942 }) |*chunk, kind| {
        if (rest.len < 8) break;
        const len = std.mem.readInt(u32, rest[0..4], .little);
        if (std.mem.readInt(u32, rest[4..8], .little) != kind or len > rest.len - 8) return error.MalformedGltf;
        chunk.* = rest[8..][0..len];
        rest = rest[8 + std.mem.alignForward(usize, len, 4) ..][0..];
    }
    return .{ chunks[0] orelse return error.MalformedGltf, chunks[1] };
}

const Reader = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    /// The folder URIs are relative to.
    base: ?[]const u8,
    detail: *[]const u8,
    doc: Document,
    buffers: [][]const u8 = &.{},
    /// Decoded on first use.
    images: []?png.Image = &.{},
    /// Images as the bake's textures; an image used both as colour and as data appears twice.
    textures: std.ArrayList(bake.Texture) = .empty,
    texture_of: std.AutoHashMapUnmanaged(struct { u32, bool }, u32) = .empty,
    materials: std.ArrayList(baked.Material) = .empty,
    /// For primitives with no material, glTF's default; added when first needed.
    default_material: ?u32 = null,
    files: std.ArrayList([]const u8) = .empty,
    visited: []bool = &.{},
    vertices: std.ArrayList(baked.Vertex) = .empty,
    indices: std.ArrayList(u32) = .empty,
    triangle_materials: std.ArrayList(u32) = .empty,

    fn readFile(r: *Reader, path: []const u8) Error![]u8 {
        r.detail.* = path;
        const bytes = try r.dir.readFileAlloc(r.io, path, r.arena, .unlimited);
        try r.files.append(r.arena, path);
        return bytes;
    }

    fn readUri(r: *Reader, uri: []const u8) Error![]u8 {
        r.detail.* = uri;
        if (std.mem.startsWith(u8, uri, "data:")) return error.DataUriUnsupported;
        const decoded = std.Uri.percentDecodeInPlace(try r.arena.dupe(u8, uri));
        return r.readFile(if (r.base) |b| try std.fs.path.join(r.arena, &.{ b, decoded }) else decoded);
    }

    fn material(r: *Reader, m: Material) Error!baked.Material {
        if (m.occlusionTexture != null) return error.OcclusionTextureUnsupported;
        if (m.emissiveTexture != null or !std.mem.eql(f32, &m.emissiveFactor, &.{ 0, 0, 0 })) return error.EmissiveUnsupported;
        if (m.alphaMode == .BLEND) return error.AlphaBlendUnsupported;
        if (!(m.alphaCutoff >= 0 and m.alphaCutoff <= 1)) return error.MalformedGltf;
        const pbr = m.pbrMetallicRoughness;
        return .{
            .base_color_factor = pbr.baseColorFactor,
            .base_color_texture = try r.texture(pbr.baseColorTexture, true),
            .normal_texture = try r.texture(if (m.normalTexture) |n| .{ .index = n.index, .texCoord = n.texCoord } else null, false),
            .metallic_roughness_texture = try r.texture(pbr.metallicRoughnessTexture, false),
            .normal_scale = if (m.normalTexture) |n| n.scale else 1,
            .metallic_factor = pbr.metallicFactor,
            .roughness_factor = pbr.roughnessFactor,
            .alpha_cutoff = if (m.alphaMode == .MASK) m.alphaCutoff else 0,
            .two_sided = @intFromBool(m.doubleSided),
        };
    }

    /// The bake's texture index for a material's texture, or `baked.no_texture`.
    fn texture(r: *Reader, info: ?TextureInfo, srgb: bool) Error!u32 {
        const i = info orelse return baked.no_texture;
        if (i.texCoord != 0) return error.TexCoordSetUnsupported;
        if (i.index >= r.doc.textures.len) return error.MalformedGltf;
        const t = r.doc.textures[i.index];
        if (t.sampler) |s| {
            if (s >= r.doc.samplers.len) return error.MalformedGltf;
            if (r.doc.samplers[s].wrapS != repeat or r.doc.samplers[s].wrapT != repeat) return error.SamplerWrapUnsupported;
        }
        const source = t.source orelse return error.MalformedGltf;
        if (source >= r.doc.images.len) return error.MalformedGltf;
        const entry = try r.texture_of.getOrPut(r.arena, .{ source, srgb });
        if (!entry.found_existing) {
            entry.value_ptr.* = @intCast(r.textures.items.len);
            try r.textures.append(r.arena, .{ .image = try r.image(source), .srgb = srgb });
        }
        return entry.value_ptr.*;
    }

    fn image(r: *Reader, index: u32) Error!png.Image {
        if (r.images[index]) |i| return i;
        const img = r.doc.images[index];
        r.detail.* = try std.fmt.allocPrint(r.arena, "images[{d}]", .{index});
        const bytes = if (img.uri) |uri| try r.readUri(uri) else if (img.bufferView) |v| try r.view(v) else return error.MalformedGltf;
        const mime = img.mimeType orelse "";
        if (std.mem.eql(u8, mime, "image/jpeg") or std.mem.startsWith(u8, bytes, "\xff\xd8\xff")) return error.JpegUnsupported;
        if (std.mem.eql(u8, mime, "image/ktx2") or std.mem.startsWith(u8, bytes, "\xabKTX 20\xbb")) return error.Ktx2Unsupported;
        const decoded = png.decode(r.arena, bytes) catch |err| return if (err == error.NotPng) error.UnsupportedImageFormat else err;
        r.images[index] = decoded;
        return decoded;
    }

    fn view(r: *Reader, index: u32) Error![]const u8 {
        if (index >= r.doc.bufferViews.len) return error.MalformedGltf;
        const v = r.doc.bufferViews[index];
        if (v.buffer >= r.buffers.len or @as(u64, v.byteOffset) + v.byteLength > r.buffers[v.buffer].len) return error.MalformedGltf;
        return r.buffers[v.buffer][v.byteOffset..][0..v.byteLength];
    }

    fn node(r: *Reader, index: u32, parent: Mat4) Error!void {
        // glTF's nodes form trees: a node visited twice is a cycle or has two parents.
        if (index >= r.doc.nodes.len or r.visited[index]) return error.MalformedGltf;
        r.visited[index] = true;
        const n = r.doc.nodes[index];
        r.detail.* = try std.fmt.allocPrint(r.arena, "nodes[{d}]", .{index});
        if (n.skin != null) return error.SkinsUnsupported;
        if (n.weights != null) return error.MorphTargetsUnsupported;
        const world = mul(parent, n.matrix orelse trs(n.translation, n.rotation, n.scale));
        if (n.mesh) |m| {
            if (m >= r.doc.meshes.len) return error.MalformedGltf;
            if (r.doc.meshes[m].weights != null) return error.MorphTargetsUnsupported;
            for (r.doc.meshes[m].primitives, 0..) |p, i| {
                r.detail.* = try std.fmt.allocPrint(r.arena, "meshes[{d}].primitives[{d}]", .{ m, i });
                try r.primitive(p, world);
            }
        }
        for (n.children) |c| try r.node(c, world);
    }

    fn primitive(r: *Reader, p: Primitive, world: Mat4) Error!void {
        if (p.mode != 4) return error.PrimitiveModeUnsupported;
        if (p.targets != null) return error.MorphTargetsUnsupported;
        const a = p.attributes;
        if (a.COLOR_0 != null) return error.VertexColorsUnsupported;
        if (a.JOINTS_0 != null or a.WEIGHTS_0 != null) return error.SkinsUnsupported;
        const m = if (p.material) |i| blk: {
            if (i >= r.doc.materials.len) return error.MalformedGltf;
            break :blk i;
        } else r.default_material orelse blk: {
            r.default_material = @intCast(r.materials.items.len);
            try r.materials.append(r.arena, .{});
            break :blk r.default_material.?;
        };
        const mat = r.materials.items[m];
        const textured = mat.base_color_texture != baked.no_texture or mat.normal_texture != baked.no_texture or mat.metallic_roughness_texture != baked.no_texture;

        const positions = try r.accessor(a.POSITION orelse return error.MalformedGltf, 3, &.{.float});
        const normals = try r.accessor(a.NORMAL orelse return error.MissingNormals, 3, &.{.float});
        const uvs = if (a.TEXCOORD_0) |t| try r.accessor(t, 2, &.{ .float, .unsigned_byte, .unsigned_short }) else if (textured) return error.MissingTexCoords else null;
        if (normals.count != positions.count or (uvs != null and uvs.?.count != positions.count)) return error.MalformedGltf;

        const first: u32 = @intCast(r.vertices.items.len);
        const normal_matrix = cofactor(world);
        const mirrored = determinant(world) < 0;
        for (0..positions.count) |i| {
            const uv = if (uvs) |u| u.get(i) else [4]f32{ 0, 0, 0, 0 };
            const n = transformNormal(normal_matrix, mirrored, normals.get(i)[0..3].*);
            try r.vertices.append(r.arena, .{ .position = transformPoint(world, positions.get(i)[0..3].*), .normal = n, .u = uv[0], .v = uv[1] });
        }
        const indices = if (p.indices) |i| try r.accessor(i, 1, &.{ .unsigned_byte, .unsigned_short, .unsigned_int }) else null;
        const count = if (indices) |i| i.count else positions.count;
        if (count % 3 != 0) return error.MalformedGltf;
        for (0..count / 3) |t| {
            var tri: [3]u32 = undefined;
            for (&tri, 0..) |*v, k| {
                const i: u32 = if (indices) |x| x.index(t * 3 + k) else @intCast(t * 3 + k);
                if (i >= positions.count) return error.MalformedGltf;
                v.* = first + i;
            }
            // A mirroring transform turns the winding inside out.
            if (mirrored) std.mem.swap(u32, &tri[1], &tri[2]);
            try r.indices.appendSlice(r.arena, &tri);
            try r.triangle_materials.append(r.arena, m);
        }
    }

    /// A checked view of accessor `index`, which must have `n` components of one of `types`.
    fn accessor(r: *Reader, index: u32, comptime n: usize, types: []const Component) Error!View {
        if (index >= r.doc.accessors.len) return error.MalformedGltf;
        const a = r.doc.accessors[index];
        if (a.sparse != null) return error.SparseAccessorsUnsupported;
        const want = switch (n) {
            1 => "SCALAR",
            2 => "VEC2",
            3 => "VEC3",
            else => unreachable,
        };
        const component = std.enums.fromInt(Component, a.componentType) orelse return error.MalformedGltf;
        if (!std.mem.eql(u8, a.type, want) or std.mem.indexOfScalar(Component, types, component) == null) return error.MalformedGltf;
        // Integer texture coordinates must be normalised; indices must not be.
        if (component != .float and a.normalized != (n != 1)) return error.MalformedGltf;
        const data = try r.view(a.bufferView orelse return error.MalformedGltf);
        const size = n * component.size();
        const stride = r.doc.bufferViews[a.bufferView.?].byteStride orelse size;
        if (stride < size or a.count == 0) return error.MalformedGltf;
        if (@as(u64, a.byteOffset) + @as(u64, stride) * (a.count - 1) + size > data.len) return error.MalformedGltf;
        return .{ .data = data[a.byteOffset..], .stride = stride, .count = a.count, .component = component, .n = n };
    }
};

const View = struct {
    data: []const u8,
    stride: usize,
    count: u32,
    component: Component,
    n: usize,

    /// Element `i`, normalised integers as floats in 0 to 1; unused components 0.
    fn get(v: View, i: usize) [4]f32 {
        var out: [4]f32 = @splat(0);
        for (out[0..v.n], 0..) |*x, c| {
            const at = v.data[i * v.stride + c * v.component.size() ..];
            x.* = switch (v.component) {
                .float => @bitCast(std.mem.readInt(u32, at[0..4], .little)),
                .unsigned_byte => @as(f32, @floatFromInt(at[0])) / 255,
                .unsigned_short => @as(f32, @floatFromInt(std.mem.readInt(u16, at[0..2], .little))) / 65535,
                .unsigned_int => unreachable,
            };
        }
        return out;
    }

    fn index(v: View, i: usize) u32 {
        const at = v.data[i * v.stride ..];
        return switch (v.component) {
            .unsigned_byte => at[0],
            .unsigned_short => std.mem.readInt(u16, at[0..2], .little),
            .unsigned_int => std.mem.readInt(u32, at[0..4], .little),
            .float => unreachable,
        };
    }
};

const Component = enum(u32) {
    unsigned_byte = 5121,
    unsigned_short = 5123,
    unsigned_int = 5125,
    float = 5126,

    fn size(c: Component) usize {
        return switch (c) {
            .unsigned_byte => 1,
            .unsigned_short => 2,
            .unsigned_int, .float => 4,
        };
    }
};

const repeat = 10497;

/// The parts of glTF's JSON the reader looks at; anything else is ignored, so whatever changes the mesh
/// and is not supported is listed here to be refused.
const Document = struct {
    asset: struct { version: []const u8 },
    extensionsUsed: []const []const u8 = &.{},
    extensionsRequired: []const []const u8 = &.{},
    scene: ?u32 = null,
    scenes: []const struct { nodes: []const u32 = &.{} } = &.{},
    nodes: []const Node = &.{},
    meshes: []const struct { primitives: []const Primitive, weights: ?std.json.Value = null } = &.{},
    accessors: []const Accessor = &.{},
    bufferViews: []const struct { buffer: u32, byteOffset: u32 = 0, byteLength: u32, byteStride: ?u32 = null } = &.{},
    buffers: []const struct { uri: ?[]const u8 = null, byteLength: u32 } = &.{},
    materials: []const Material = &.{},
    textures: []const struct { source: ?u32 = null, sampler: ?u32 = null } = &.{},
    images: []const struct { uri: ?[]const u8 = null, bufferView: ?u32 = null, mimeType: ?[]const u8 = null } = &.{},
    samplers: []const struct { wrapS: u32 = repeat, wrapT: u32 = repeat } = &.{},
    skins: []const std.json.Value = &.{},
    animations: []const std.json.Value = &.{},
};

const Node = struct {
    children: []const u32 = &.{},
    mesh: ?u32 = null,
    matrix: ?Mat4 = null,
    translation: [3]f32 = .{ 0, 0, 0 },
    rotation: [4]f32 = .{ 0, 0, 0, 1 },
    scale: [3]f32 = .{ 1, 1, 1 },
    skin: ?u32 = null,
    weights: ?std.json.Value = null,
};

const Primitive = struct {
    attributes: struct {
        POSITION: ?u32 = null,
        NORMAL: ?u32 = null,
        TEXCOORD_0: ?u32 = null,
        COLOR_0: ?u32 = null,
        JOINTS_0: ?u32 = null,
        WEIGHTS_0: ?u32 = null,
    },
    indices: ?u32 = null,
    material: ?u32 = null,
    mode: u32 = 4,
    targets: ?std.json.Value = null,
};

const Accessor = struct {
    bufferView: ?u32 = null,
    byteOffset: u32 = 0,
    componentType: u32,
    normalized: bool = false,
    count: u32,
    type: []const u8,
    sparse: ?std.json.Value = null,
};

const TextureInfo = struct { index: u32, texCoord: u32 = 0 };

const Material = struct {
    pbrMetallicRoughness: struct {
        baseColorFactor: [4]f32 = .{ 1, 1, 1, 1 },
        baseColorTexture: ?TextureInfo = null,
        metallicFactor: f32 = 1,
        roughnessFactor: f32 = 1,
        metallicRoughnessTexture: ?TextureInfo = null,
    } = .{},
    normalTexture: ?struct { index: u32, texCoord: u32 = 0, scale: f32 = 1 } = null,
    occlusionTexture: ?std.json.Value = null,
    emissiveTexture: ?std.json.Value = null,
    emissiveFactor: [3]f32 = .{ 0, 0, 0 },
    alphaMode: enum { OPAQUE, MASK, BLEND } = .OPAQUE,
    alphaCutoff: f32 = 0.5,
    doubleSided: bool = false,
};

/// Column-major, as glTF stores it.
const Mat4 = [16]f32;
const identity: Mat4 = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };

fn mul(a: Mat4, b: Mat4) Mat4 {
    var m: Mat4 = undefined;
    for (0..4) |c| for (0..4) |row| {
        var sum: f32 = 0;
        for (0..4) |k| sum += a[k * 4 + row] * b[c * 4 + k];
        m[c * 4 + row] = sum;
    };
    return m;
}

/// Translation, times rotation (a unit quaternion, xyzw), times scale.
fn trs(t: [3]f32, q: [4]f32, s: [3]f32) Mat4 {
    const x, const y, const z, const w = q;
    return .{
        (1 - 2 * (y * y + z * z)) * s[0], 2 * (x * y + z * w) * s[0],       2 * (x * z - y * w) * s[0],       0,
        2 * (x * y - z * w) * s[1],       (1 - 2 * (x * x + z * z)) * s[1], 2 * (y * z + x * w) * s[1],       0,
        2 * (x * z + y * w) * s[2],       2 * (y * z - x * w) * s[2],       (1 - 2 * (x * x + y * y)) * s[2], 0,
        t[0],                             t[1],                             t[2],                             1,
    };
}

fn transformPoint(m: Mat4, p: [3]f32) [3]f32 {
    var out: [3]f32 = undefined;
    for (&out, 0..) |*o, row| o.* = m[row] * p[0] + m[4 + row] * p[1] + m[8 + row] * p[2] + m[12 + row];
    return out;
}

const V = @Vector(3, f32);

fn column(m: Mat4, c: usize) V {
    return m[c * 4 ..][0..3].*;
}

fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

fn determinant(m: Mat4) f32 {
    return @reduce(.Add, column(m, 0) * cross(column(m, 1), column(m, 2)));
}

/// The upper 3x3's cofactor matrix, as columns: the inverse transpose times the determinant.
fn cofactor(m: Mat4) [3]V {
    return .{ cross(column(m, 1), column(m, 2)), cross(column(m, 2), column(m, 0)), cross(column(m, 0), column(m, 1)) };
}

/// `n` through the inverse transpose, unit length; straight up if it has none.
fn transformNormal(c: [3]V, mirrored: bool, n: [3]f32) [3]f32 {
    var v = c[0] * @as(V, @splat(n[0])) + c[1] * @as(V, @splat(n[1])) + c[2] * @as(V, @splat(n[2]));
    if (mirrored) v = -v;
    const len = @sqrt(@reduce(.Add, v * v));
    if (!(len > 0)) return .{ 0, 1, 0 };
    return v / @as(V, @splat(len));
}

const testing = std.testing;

/// The test scene's binary data: a triangle's positions, normals and float texture coordinates, its
/// indices as bytes and as shorts, normalised short texture coordinates, indices as ints, and a PNG.
const Bin = struct {
    bytes: []u8,

    fn make(gpa: std.mem.Allocator, image: []const u8) !Bin {
        var b: std.ArrayList(u8) = .empty;
        for ([_]f32{ 0, 0, 0, 1, 0, 0, 0, 1, 0 }) |f| try b.appendSlice(gpa, std.mem.asBytes(&f)); // 0: positions, 36 bytes
        for (0..3) |_| for ([_]f32{ 0, 0, 1 }) |f| try b.appendSlice(gpa, std.mem.asBytes(&f)); // 36: normals
        for ([_]f32{ 0, 0, 1, 0, 0, 1 }) |f| try b.appendSlice(gpa, std.mem.asBytes(&f)); // 72: texture coordinates
        try b.appendSlice(gpa, &.{ 0, 1, 2, 0 }); // 96: byte indices, padded
        for ([_]u16{ 0, 2, 1, 0 }) |i| try b.appendSlice(gpa, std.mem.asBytes(&i)); // 100: short indices, reversed, padded
        for ([_]u16{ 0, 0, 65535, 0, 0, 65535, 0, 0 }) |i| try b.appendSlice(gpa, std.mem.asBytes(&i)); // 108: normalised texture coordinates, padded
        for ([_]u32{ 0, 1, 2 }) |i| try b.appendSlice(gpa, std.mem.asBytes(&i)); // 124: int indices
        try b.appendSlice(gpa, image); // 136
        while (b.items.len % 4 != 0) try b.append(gpa, 0);
        return .{ .bytes = try b.toOwnedSlice(gpa) };
    }
};

/// Two nodes, the second a child of the first: the first moves 10 along x and draws a triangle with a
/// textured, alpha-tested, two-sided material (byte indices) and again with no material (short indices,
/// wound the other way); the second turns a quarter about z and mirrors z, drawing the triangle with an
/// untextured-coordinates material that reads its metallic-roughness texture from the binary buffer.
fn sceneJson(gpa: std.mem.Allocator, buffer_uri: []const u8, image_len: usize, bin_len: usize) ![]u8 {
    return std.fmt.allocPrint(gpa,
        \\{{"asset": {{"version": "2.0"}}, "scene": 0, "scenes": [{{"nodes": [0]}}],
        \\ "nodes": [{{"translation": [10, 0, 0], "mesh": 0, "children": [1]}},
        \\           {{"rotation": [0, 0, 0.70710678, 0.70710678], "scale": [1, 1, -1], "mesh": 1}}],
        \\ "meshes": [{{"primitives": [{{"attributes": {{"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}}, "indices": 3, "material": 0}},
        \\                            {{"attributes": {{"POSITION": 0, "NORMAL": 1}}, "indices": 4}}]}},
        \\            {{"primitives": [{{"attributes": {{"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 5}}, "indices": 6, "material": 1}}]}}],
        \\ "accessors": [{{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"}},
        \\               {{"bufferView": 0, "byteOffset": 36, "componentType": 5126, "count": 3, "type": "VEC3"}},
        \\               {{"bufferView": 0, "byteOffset": 72, "componentType": 5126, "count": 3, "type": "VEC2"}},
        \\               {{"bufferView": 1, "componentType": 5121, "count": 3, "type": "SCALAR"}},
        \\               {{"bufferView": 1, "byteOffset": 4, "componentType": 5123, "count": 3, "type": "SCALAR"}},
        \\               {{"bufferView": 2, "componentType": 5123, "normalized": true, "count": 3, "type": "VEC2"}},
        \\               {{"bufferView": 1, "byteOffset": 28, "componentType": 5125, "count": 3, "type": "SCALAR"}}],
        \\ "bufferViews": [{{"buffer": 0, "byteLength": 96}}, {{"buffer": 0, "byteOffset": 96, "byteLength": 40}},
        \\                 {{"buffer": 0, "byteOffset": 108, "byteLength": 16, "byteStride": 4}},
        \\                 {{"buffer": 0, "byteOffset": 136, "byteLength": {d}}}],
        \\ "buffers": [{{{s}"byteLength": {d}}}],
        \\ "materials": [{{"pbrMetallicRoughness": {{"baseColorFactor": [1, 0.5, 0.25, 1], "baseColorTexture": {{"index": 0}}}},
        \\                 "normalTexture": {{"index": 1, "scale": 0.5}}, "alphaMode": "MASK", "alphaCutoff": 0.3, "doubleSided": true}},
        \\               {{"pbrMetallicRoughness": {{"metallicFactor": 0, "roughnessFactor": 0.75, "metallicRoughnessTexture": {{"index": 1}}}}}}],
        \\ "textures": [{{"source": 0}}, {{"source": 1, "sampler": 0}}],
        \\ "samplers": [{{"magFilter": 9729, "wrapS": 10497}}],
        \\ "images": [{{"uri": "colour%20map.png"}}, {{"bufferView": 3, "mimeType": "image/png"}}]}}
    , .{ image_len, buffer_uri, bin_len });
}

fn glb(gpa: std.mem.Allocator, json: []const u8, bin: []const u8) ![]u8 {
    const json_len = std.mem.alignForward(usize, json.len, 4);
    var b: std.ArrayList(u8) = .empty;
    for ([_]u32{ 0x46546C67, 2, @intCast(12 + 8 + json_len + 8 + bin.len), @intCast(json_len), 0x4E4F534A }) |w| try b.appendSlice(gpa, std.mem.asBytes(&w));
    try b.appendSlice(gpa, json);
    try b.appendNTimes(gpa, ' ', json_len - json.len);
    for ([_]u32{ @intCast(bin.len), 0x004E4942 }) |w| try b.appendSlice(gpa, std.mem.asBytes(&w));
    try b.appendSlice(gpa, bin);
    return b.toOwnedSlice(gpa);
}

fn expectClose(want: []const f32, got: []const f32) !void {
    for (want, got) |w, g| try testing.expectApproxEqAbs(w, g, 1e-6);
}

test "a scene as .gltf with external files and as .glb, flattened into world space" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const grey = @embedFile("testdata/grey8.png");
    const bin = try Bin.make(gpa, grey);
    try tmp.dir.createDirPath(io, "model");
    try tmp.dir.writeFile(io, .{ .sub_path = "model/colour map.png", .data = @embedFile("testdata/rgba8.png") });
    try tmp.dir.writeFile(io, .{ .sub_path = "model/scene.bin", .data = bin.bytes });
    try tmp.dir.writeFile(io, .{ .sub_path = "model/scene.gltf", .data = try sceneJson(gpa, "\"uri\": \"scene.bin\", ", grey.len, bin.bytes.len) });
    try tmp.dir.writeFile(io, .{ .sub_path = "model/scene.glb", .data = try glb(gpa, try sceneJson(gpa, "", grey.len, bin.bytes.len), bin.bytes) });

    var detail: []const u8 = "";
    const text = try load(gpa, io, tmp.dir, "model/scene.gltf", &detail);
    const binary = try load(gpa, io, tmp.dir, "model/scene.glb", &detail);
    try testing.expectEqual(@as(usize, 3), text.files.len);
    try testing.expectEqual(@as(usize, 2), binary.files.len);
    for ([_]bake.Input{ text.input, binary.input }) |m| {
        try testing.expectEqual(@as(usize, 9), m.vertices.len);
        // Byte indices, then short indices wound the other way, then the mirrored child's ints, flipped back.
        try testing.expectEqualSlices(u32, &.{ 0, 1, 2, 3, 5, 4, 6, 8, 7 }, m.indices);
        try testing.expectEqualSlices(u32, &.{ 0, 2, 1 }, m.triangle_materials);
        try expectClose(&.{ 11, 0, 0 }, &m.vertices[1].position);
        try expectClose(&.{ 0, 0, 1 }, &m.vertices[1].normal);
        try testing.expectEqual(@as(f32, 1), m.vertices[2].v);
        // The child: (1, 0, 0) turns to (0, 1, 0), then moves with its parent; its normal mirrors to -z.
        try expectClose(&.{ 10, 1, 0 }, &m.vertices[7].position);
        try expectClose(&.{ 9, 0, 0 }, &m.vertices[8].position);
        try expectClose(&.{ 0, 0, -1 }, &m.vertices[7].normal);
        try expectClose(&.{ 1, 0 }, &.{ m.vertices[7].u, m.vertices[7].v });

        try testing.expectEqual(@as(usize, 3), m.materials.len);
        const a = m.materials[0];
        try testing.expectEqual([4]f32{ 1, 0.5, 0.25, 1 }, a.base_color_factor);
        try testing.expectEqual(@as(u32, 0), a.base_color_texture);
        try testing.expectEqual(@as(u32, 1), a.normal_texture);
        try testing.expectEqual(@as(f32, 0.5), a.normal_scale);
        try testing.expectEqual(@as(f32, 0.3), a.alpha_cutoff);
        try testing.expectEqual(@as(u32, 1), a.two_sided);
        const b = m.materials[1];
        try testing.expectEqual(@as(u32, 1), b.metallic_roughness_texture);
        try testing.expectEqual(@as(u32, baked.no_texture), b.base_color_texture);
        try testing.expectEqual(@as(f32, 0), b.metallic_factor);
        try testing.expectEqual(@as(f32, 0.75), b.roughness_factor);
        try testing.expectEqual(@as(f32, 0), b.alpha_cutoff);
        try testing.expectEqual(@as(u32, 0), b.two_sided);
        try testing.expectEqual(baked.Material{}, m.materials[2]);
        // The PNG file as colour, and the PNG in the buffer as data, once though two materials use it.
        try testing.expectEqual(@as(usize, 2), m.textures.len);
        try testing.expect(m.textures[0].srgb and !m.textures[1].srgb);
        try testing.expectEqual(@as(u32, 5), m.textures[1].image.width);
    }
    // And it bakes: three materials, two textures.
    const result = try bake.bake(gpa, text.input);
    const mesh = try baked.read(result.blob);
    try testing.expectEqual(@as(usize, 3), mesh.materials.len);
    try testing.expectEqual(@as(usize, 2), mesh.textures.len);
}

test "what the reader does not support is an error naming it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    // One triangle; each case adds what is refused.
    const triangle =
        \\"scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
        \\"accessors": [{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"},
        \\              {"bufferView": 0, "byteOffset": 36, "componentType": 5126, "count": 3, "type": "VEC3"},
        \\              {"componentType": 5126, "count": 3, "type": "VEC3", "sparse": {"count": 1}}],
        \\"bufferViews": [{"buffer": 0, "byteLength": 72}, {"buffer": 0, "byteOffset": 72, "byteLength": 4}],
        \\"buffers": [{"uri": "t.bin", "byteLength": 76}]
    ;
    var bin: [76]u8 = @splat(0);
    @memcpy(bin[72..], "\xff\xd8\xff\xe0"); // the start of a JPEG
    try tmp.dir.writeFile(io, .{ .sub_path = "t.bin", .data = &bin });
    const plain = "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1}}]}]";
    const cases = [_]struct { []const u8, Error, []const u8 }{
        .{ "\"extensionsUsed\": [\"KHR_draco_mesh_compression\"], " ++ plain, error.DracoCompressionUnsupported, "KHR_draco_mesh_compression" },
        .{ "\"extensionsRequired\": [\"EXT_meshopt_compression\"], " ++ plain, error.MeshoptCompressionUnsupported, "EXT_meshopt_compression" },
        .{ "\"extensionsUsed\": [\"KHR_texture_basisu\"], " ++ plain, error.Ktx2Unsupported, "KHR_texture_basisu" },
        .{ "\"extensionsUsed\": [\"KHR_texture_transform\"], " ++ plain, error.GltfExtensionUnsupported, "KHR_texture_transform" },
        .{ "\"skins\": [{\"joints\": [0]}], " ++ plain, error.SkinsUnsupported, "t.gltf" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1}, \"targets\": [{\"POSITION\": 1}]}]}]", error.MorphTargetsUnsupported, "meshes[0].primitives[0]" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1}, \"mode\": 5}]}]", error.PrimitiveModeUnsupported, "meshes[0].primitives[0]" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0}}]}]", error.MissingNormals, "meshes[0].primitives[0]" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 2}}]}]", error.SparseAccessorsUnsupported, "meshes[0].primitives[0]" },
        .{ "\"materials\": [{\"pbrMetallicRoughness\": {\"baseColorTexture\": {\"index\": 0}}}], \"textures\": [{\"source\": 0}], \"images\": [{\"bufferView\": 1, \"mimeType\": \"image/jpeg\"}], " ++ plain, error.JpegUnsupported, "images[0]" },
        .{ "\"materials\": [{\"alphaMode\": \"BLEND\"}], " ++ plain, error.AlphaBlendUnsupported, "materials[0]" },
        .{ "\"materials\": [{\"occlusionTexture\": {\"index\": 0}}], " ++ plain, error.OcclusionTextureUnsupported, "materials[0]" },
    };
    for (cases) |c| {
        try tmp.dir.writeFile(io, .{ .sub_path = "t.gltf", .data = try std.mem.concat(gpa, u8, &.{ "{\"asset\": {\"version\": \"2.0\"}, ", triangle, ", ", c[0], "}" }) });
        var detail: []const u8 = "";
        try testing.expectError(c[1], load(gpa, io, tmp.dir, "t.gltf", &detail));
        try testing.expectEqualStrings(c[2], detail);
    }
}
