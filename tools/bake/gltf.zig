//! A glTF 2.0 reader for the bake: `.gltf` with external files, and `.glb`. Triangle primitives with
//! positions, normals, the set of texture coordinates their material reads and any type of indices; the default scene's
//! node hierarchy flattened into one mesh in world space, or one node of it; metallic-roughness materials
//! with their PNG and JPEG textures, and KHR_texture_transform. Anything else that would change what the
//! mesh looks like is an error naming it, never skipped; what is accepted but not drawn is listed in
//! `Model.notes`.

const std = @import("std");
const baked = @import("baked");
const bake = @import("bake.zig");
const png = @import("png.zig");
const jpeg = @import("jpeg.zig");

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
    /// An image neither PNG, JPEG nor KTX2.
    UnsupportedImageFormat,
    DataUriUnsupported,
    SparseAccessorsUnsupported,
    SkinsUnsupported,
    MorphTargetsUnsupported,
    AnimationsUnsupported,
    /// A vertex attribute glTF does not define; `detail` names it.
    GltfAttributeUnsupported,
    /// Points, lines, strips or fans.
    PrimitiveModeUnsupported,
    MissingNormals,
    /// A textured material on a primitive without the TEXCOORD_n it reads.
    MissingTexCoords,
    /// Textures of one material that read different sets of texture coordinates; a vertex has one.
    TexCoordSetsDiffer,
    /// Textures of one material with different KHR_texture_transforms; they share one set of coordinates.
    TextureTransformsDiffer,
    /// A sampler that clamps or mirrors; every baked texture repeats.
    SamplerWrapUnsupported,
    EmissiveUnsupported,
    /// `Options.node` names no node, or more than one; `detail` is the name.
    NodeNotFound,
    AmbiguousNodeName,
    /// An alpha mask's material is not in the file, or more than one material has its name.
    MaterialNotFound,
    AmbiguousMaterialName,
    /// The material has no base colour texture to put the mask in.
    AlphaMaskWithoutTexture,
    /// The mask is not the size of the base colour texture.
    AlphaMaskSizeMismatch,
    /// The mask has colour or transparency; it must be opaque grey.
    AlphaMaskNotGrey,
    /// metal.png or finish.png is not the size of roughness.png beside it.
    MadeImagesDiffer,
    /// material.json is not a `baked.Made`.
    MadeMaterialInvalid,
} || png.Error || jpeg.Error || std.Io.Dir.ReadFileAllocError || std.mem.Allocator.Error;

pub const Options = struct {
    /// Bake only the node of this name and its children, in its own frame: its world transform with the
    /// horizontal part of its translation dropped, so its pivot stands at x = z = 0 at the height, turn and
    /// scale it has in the file. Every node of the default scene otherwise, as placed.
    node: ?[]const u8 = null,
    alpha_masks: []const AlphaMask = &.{},
    made: []const Made = &.{},
    /// A folder with one of those for every other material, by its name.
    made_in: ?[]const u8 = null,
    /// Meshes that several nodes show are baked once and placed (`bake.Input.parts`), where they are worth it.
    parts: bool = false,
};

/// A smaller mesh costs less written out at each node than as something to draw by itself.
const part_triangles = 1024;

/// Textures from code (tools/material) for a material, in place of any it has: color.png, normal.png and roughness.png in
/// `folder`, and metal.png if there is one. The material keeps its base colour factor and sides, and its alpha test unless
/// it has none and the colour has holes.
pub const Made = struct { material: []const u8, folder: []const u8 };

/// A greyscale image, PNG or JPEG, that becomes the alpha of a material's base colour texture, for
/// assets that keep it in a file of its own. It goes into the texture, so every material sharing that
/// texture gets it; an opaque material becomes alpha-tested at 0.5.
pub const AlphaMask = struct { material: []const u8, path: []const u8 };

pub const Model = struct {
    input: bake.Input,
    /// Every file read, the glTF or GLB first.
    files: []const []const u8,
    /// What was accepted but is not drawn as the file asks, one line each, starting "ignored:", "changed:", "moved:" or "warning:".
    notes: []const []const u8,
    /// Each of `input.materials`' name in the file.
    material_names: []const []const u8,
};

/// Reads the `.gltf` or `.glb` file at `path` in `dir` and the files it refers to. Everything is allocated
/// in `arena`. On failure `detail` names the extension, file or JSON path at fault, when there is one.
pub fn load(arena: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, path: []const u8, options: Options, detail: *[]const u8) Error!Model {
    detail.* = path;
    var r: Reader = .{ .arena = arena, .io = io, .dir = dir, .base = std.fs.path.dirname(path), .made = options.made, .made_in = options.made_in, .detail = detail, .doc = undefined };
    const bytes = try r.readFile(path);
    var json: []const u8 = bytes;
    var bin: ?[]const u8 = null;
    if (std.mem.startsWith(u8, bytes, "glTF")) json, bin = try splitGlb(bytes);
    r.doc = std.json.parseFromSliceLeaky(Document, arena, json, .{ .ignore_unknown_fields = true }) catch return error.MalformedGltf;
    const doc = r.doc;
    if (!std.mem.startsWith(u8, doc.asset.version, "2.")) return error.UnsupportedGltfVersion;
    for ([_][]const []const u8{ doc.extensionsRequired, doc.extensionsUsed }) |list| for (list) |name| {
        detail.* = name;
        if (std.mem.eql(u8, name, "KHR_texture_transform")) continue;
        if (std.mem.eql(u8, name, "KHR_materials_diffuse_transmission")) {
            try r.note("in part: {s} (without an alpha test such a surface is cloth, which sends half of its base color's light to either side; with one it is a leaf, and lets its base color through times diffuseTransmissionColorFactor)", .{name});
            continue;
        }
        if (std.mem.eql(u8, name, "KHR_materials_specular") or std.mem.eql(u8, name, "KHR_materials_ior")) {
            try r.note("ignored: {s} (the material model has no specular or index of refraction terms)", .{name});
            continue;
        }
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
    r.material_of = try arena.alloc(?u32, doc.materials.len);
    @memset(r.material_of, null);

    for (options.made) |x| {
        detail.* = x.material;
        for (doc.materials) |m| {
            if (std.mem.eql(u8, m.name orelse "", x.material)) break;
        } else return error.MaterialNotFound;
    }

    detail.* = path;
    if ((doc.scene orelse 0) >= doc.scenes.len) return error.GltfHasNoScene;
    const scene = doc.scenes[doc.scene orelse 0];
    r.visited = try arena.alloc(bool, doc.nodes.len);
    @memset(r.visited, false);
    if (options.node) |name| {
        const index = try r.findNode(name);
        const parent = try r.parentWorld(index);
        const world = mul(parent, local(doc.nodes[index]));
        if (world[12] != 0 or world[14] != 0) try r.note("moved: node {s} by ({d:.3}, 0, {d:.3}) to stand at the origin", .{ name, 0 - world[12], 0 - world[14] });
        try r.node(index, mul(trs(.{ -world[12], 0, -world[14] }, .{ 0, 0, 0, 1 }, .{ 1, 1, 1 }), parent));
    } else for (scene.nodes) |n| try r.node(n, identity);
    try r.build(options.parts);
    if (r.indices.items.len == 0) return error.MalformedGltf;
    try r.keepUsed();
    for (options.alpha_masks) |mask| try r.alphaMask(mask);
    for (r.materials.items, r.names.items) |m, name| if (m.alpha_cutoff > 0 and m.base_color_factor[3] == 1 and allOpaque(r.textureImage(m.base_color_texture))) {
        try r.note("warning: {s} is alpha-tested, but its base colour is opaque everywhere (give it an alpha mask)", .{name});
    };
    return .{
        .input = .{ .vertices = r.vertices.items, .follows = r.follows.items, .indices = r.indices.items, .triangle_materials = r.triangle_materials.items, .materials = r.materials.items, .needles = r.needles.items, .textures = r.textures.items, .parts = r.parts.items, .places = r.places.items, .joints = r.joints.items },
        .files = r.files.items,
        .notes = r.notes.keys(),
        .material_names = r.names.items,
    };
}

fn allOpaque(image: ?png.Image) bool {
    const i = image orelse return true;
    for (0..i.pixels.len / 4) |p| if (i.pixels[p * 4 + 3] != 255) return false;
    return true;
}

/// Decodes a PNG or JPEG file, told apart by their first bytes.
fn decodeImage(arena: std.mem.Allocator, bytes: []const u8) Error!png.Image {
    if (std.mem.startsWith(u8, bytes, "\xabKTX 20\xbb")) return error.Ktx2Unsupported;
    if (std.mem.startsWith(u8, bytes, "\xff\xd8")) return jpeg.decode(arena, bytes);
    return png.decode(arena, bytes) catch |err| return if (err == error.NotPng) error.UnsupportedImageFormat else err;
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
    made: []const Made,
    made_in: ?[]const u8,
    detail: *[]const u8,
    doc: Document,
    buffers: [][]const u8 = &.{},
    /// Decoded on first use.
    images: []?png.Image = &.{},
    /// Images as the bake's textures, once for each use, which picks how the bake stores them.
    textures: std.ArrayList(bake.Texture) = .empty,
    texture_of: std.AutoHashMapUnmanaged(struct { u32, TextureUse }, u32) = .empty,
    /// The first of each made folder's three textures.
    made_of: std.StringHashMapUnmanaged(u32) = .empty,
    /// The bake's materials, read when a primitive first uses them, so unused ones and their textures are left out.
    materials: std.ArrayList(baked.Material) = .empty,
    /// For each of the bake's materials: its name, and the texture coordinates its textures read.
    names: std.ArrayList([]const u8) = .empty,
    uv_maps: std.ArrayList(UvMap) = .empty,
    /// Those marked `"extras": {"needles": true}`: `bake.Input.needles`.
    needles: std.ArrayList(bool) = .empty,
    /// The bake's index of each of the file's materials, once read.
    material_of: []?u32 = &.{},
    /// For primitives with no material, glTF's default; added when first needed.
    default_material: ?u32 = null,
    files: std.ArrayList([]const u8) = .empty,
    notes: std.StringArrayHashMapUnmanaged(void) = .empty,
    visited: []bool = &.{},
    /// Every node with a mesh, in the order they were met.
    shown: std.ArrayList(struct { mesh: u32, world: Mat4 }) = .empty,
    joints: std.ArrayList(baked.Joints) = .empty,
    parts: std.ArrayList(bake.Part) = .empty,
    places: std.ArrayList(baked.Place) = .empty,
    vertices: std.ArrayList(baked.Vertex) = .empty,
    /// As far as the last vertex that has one.
    follows: std.ArrayList(baked.Follow) = .empty,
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

    /// Adds a line to `Model.notes`, once however often it comes up.
    fn note(r: *Reader, comptime format: []const u8, args: anytype) Error!void {
        try r.notes.put(r.arena, try std.fmt.allocPrint(r.arena, format, args), {});
    }

    /// The bake's index of the file's material `index`, reading it on first use.
    fn useMaterial(r: *Reader, index: ?u32) Error!u32 {
        const i = index orelse {
            if (r.default_material == null) {
                r.default_material = @intCast(r.materials.items.len);
                try r.addMaterial(.{}, "(default)", .{}, false);
            }
            return r.default_material.?;
        };
        if (i >= r.doc.materials.len) return error.MalformedGltf;
        if (r.material_of[i]) |m| return m;
        const saved = r.detail.*;
        r.detail.* = try std.fmt.allocPrint(r.arena, "materials[{d}]", .{i});
        const m = r.doc.materials[i];
        const name = m.name orelse r.detail.*;
        r.material_of[i] = @intCast(r.materials.items.len);
        const pbr = m.pbrMetallicRoughness;
        const normal: ?TextureInfo = if (m.normalTexture) |n| .{ .index = n.index, .texCoord = n.texCoord, .extensions = n.extensions } else null;
        // The transform first, so a material it refuses decodes no image.
        const uv = try uvMap(&.{ pbr.baseColorTexture, pbr.metallicRoughnessTexture, normal });
        const needles = if (m.extras == .object) if (m.extras.object.get("needles")) |x| x == .bool and x.bool else false else false;
        const made = for (r.made) |x| {
            if (std.mem.eql(u8, x.material, name)) break x.folder;
        } else if (r.made_in) |all| try std.fmt.allocPrint(r.arena, "{s}/{s}", .{ all, name }) else null;
        try r.addMaterial(if (made) |folder| try r.madeMaterial(m, name, folder) else try r.material(m, name), name, uv, needles);
        r.detail.* = saved;
        return r.material_of[i].?;
    }

    fn addMaterial(r: *Reader, m: baked.Material, name: []const u8, uv: UvMap, needles: bool) Error!void {
        try r.materials.append(r.arena, m);
        try r.names.append(r.arena, name);
        try r.uv_maps.append(r.arena, uv);
        try r.needles.append(r.arena, needles);
    }

    /// `m` with the textures in `folder`; its own are not read.
    fn madeMaterial(r: *Reader, m: Material, name: []const u8, folder: []const u8) Error!baked.Material {
        var bare = m;
        bare.normalTexture = null;
        bare.pbrMetallicRoughness.baseColorTexture = null;
        bare.pbrMetallicRoughness.metallicRoughnessTexture = null;
        var out = try r.material(bare, name);
        out.roughness_factor = 1;
        const first = try r.made_of.getOrPut(r.arena, folder);
        if (!first.found_existing) first.value_ptr.* = @intCast(r.textures.items.len);
        for ([_]*u32{ &out.base_color_texture, &out.normal_texture, &out.metallic_roughness_texture }, [_][]const u8{ "color", "normal", "roughness" }, 0..) |index, file, i| {
            index.* = first.value_ptr.* + @as(u32, @intCast(i));
            if (first.found_existing) continue;
            const bytes = try r.readFile(try std.fmt.allocPrint(r.arena, "{s}/{s}.png", .{ folder, file }));
            try r.textures.append(r.arena, .{ .image = try decodeImage(r.arena, bytes), .srgb = i == 0 });
        }
        if (out.alpha_cutoff == 0 and !allOpaque(r.textureImage(out.base_color_texture))) out.alpha_cutoff = 0.5;
        const roughness = r.textures.items[out.metallic_roughness_texture].image;
        // Roughness is grey, and its blue would be read as metal.
        if (try r.into(roughness, 2, folder, "metal.png")) out.metallic_factor = 1 else out.metallic_factor = 0;
        if (try r.into(roughness, 0, folder, "finish.png")) out.finish_masked = 1;
        const json = r.readFile(try std.fmt.allocPrint(r.arena, "{s}/material.json", .{folder})) catch |err| switch (err) {
            error.FileNotFound => return out, // a scan's
            else => |e| return e,
        };
        const made = std.json.parseFromSliceLeaky(baked.Made, r.arena, json, .{}) catch return error.MadeMaterialInvalid;
        out.finish = made.finish;
        // What is cut out of its texture is lit as a leaf, which has a colour of its own for what it lets through.
        if (out.alpha_cutoff != 0 and !std.mem.eql(f32, &made.finish.through, &.{ 0, 0, 0 })) {
            for (&out.through, made.finish.through) |*x, share| x.* = share / baked.Material.usually_through;
            out.finish.through = @splat(0);
        }
        if (made.lying) out.two_sided = 2;
        return out;
    }

    /// Puts the grey image `file` of `folder` into a channel of `to`; false where there is none.
    fn into(r: *Reader, to: png.Image, channel: usize, folder: []const u8, file: []const u8) Error!bool {
        const grey = try decodeImage(r.arena, r.readFile(try std.fmt.allocPrint(r.arena, "{s}/{s}", .{ folder, file })) catch |err| switch (err) {
            error.FileNotFound => return false,
            else => |e| return e,
        });
        if (grey.width != to.width or grey.height != to.height) return error.MadeImagesDiffer;
        for (0..to.pixels.len / 4) |p| to.pixels[p * 4 + channel] = grey.pixels[p * 4];
        return true;
    }

    fn material(r: *Reader, m: Material, name: []const u8) Error!baked.Material {
        // Scanned assets often pack occlusion with roughness and metallic; ambient light has no term for it.
        if (m.occlusionTexture != null) try r.note("ignored: {s}: occlusionTexture (ambient occlusion is not drawn)", .{name});
        if (m.emissiveTexture != null or !std.mem.eql(f32, &m.emissiveFactor, &.{ 0, 0, 0 })) return error.EmissiveUnsupported;
        if (!(m.alphaCutoff >= 0 and m.alphaCutoff <= 1)) return error.MalformedGltf;
        // Cut-out foliage is often marked BLEND; the engine draws no transparency, so it is alpha-tested at glTF's default cutoff.
        if (m.alphaMode == .BLEND) try r.note("changed: {s}: alphaMode BLEND baked as alpha test at cutoff 0.5", .{name});
        const pbr = m.pbrMetallicRoughness;
        var factor = pbr.baseColorFactor;
        var through: [3]f32 = @splat(1);
        var passes = false;
        if (m.extensions.KHR_materials_diffuse_transmission) |t| {
            const share = t.diffuseTransmissionFactor;
            if (!(share >= 0 and share <= 1)) return error.MalformedGltf;
            passes = share > 0;
            // The engine's leaf has the colour it reflects, and what it lets through against that.
            if (passes and share < 1 and m.alphaMode != .OPAQUE) for (factor[0..3], &through, t.diffuseTransmissionColorFactor) |*f, *x, c| {
                f.* *= 1 - share;
                x.* = c * share / (1 - share) / baked.Material.usually_through;
            };
        }
        return .{
            .base_color_factor = factor,
            .base_color_texture = try r.texture(pbr.baseColorTexture, .color),
            .normal_texture = try r.texture(if (m.normalTexture) |n| .{ .index = n.index, .texCoord = n.texCoord } else null, .normal),
            .metallic_roughness_texture = try r.texture(pbr.metallicRoughnessTexture, .data),
            .normal_scale = if (m.normalTexture) |n| n.scale else 1,
            .metallic_factor = pbr.metallicFactor,
            .roughness_factor = pbr.roughnessFactor,
            .alpha_cutoff = switch (m.alphaMode) {
                .OPAQUE => 0,
                .MASK => m.alphaCutoff,
                .BLEND => 0.5,
            },
            .two_sided = if (passes and m.alphaMode == .OPAQUE) 2 else @intFromBool(m.doubleSided or passes),
            .through = through,
        };
    }

    /// The bake's texture index for a material's texture, or `baked.no_texture`.
    fn texture(r: *Reader, info: ?TextureInfo, use: TextureUse) Error!u32 {
        const i = info orelse return baked.no_texture;
        if (i.index >= r.doc.textures.len) return error.MalformedGltf;
        const t = r.doc.textures[i.index];
        if (t.sampler) |s| {
            if (s >= r.doc.samplers.len) return error.MalformedGltf;
            if (r.doc.samplers[s].wrapS != repeat or r.doc.samplers[s].wrapT != repeat) return error.SamplerWrapUnsupported;
        }
        const source = t.source orelse return error.MalformedGltf;
        if (source >= r.doc.images.len) return error.MalformedGltf;
        const entry = try r.texture_of.getOrPut(r.arena, .{ source, use });
        if (!entry.found_existing) {
            entry.value_ptr.* = @intCast(r.textures.items.len);
            try r.textures.append(r.arena, .{ .image = try r.image(source), .srgb = use == .color });
        }
        return entry.value_ptr.*;
    }

    fn textureImage(r: *Reader, index: u32) ?png.Image {
        return if (index == baked.no_texture) null else r.textures.items[index].image;
    }

    fn image(r: *Reader, index: u32) Error!png.Image {
        if (r.images[index]) |i| return i;
        const img = r.doc.images[index];
        r.detail.* = try std.fmt.allocPrint(r.arena, "images[{d}]", .{index});
        const bytes = if (img.uri) |uri| try r.readUri(uri) else if (img.bufferView) |v| try r.view(v) else return error.MalformedGltf;
        if (std.mem.eql(u8, img.mimeType orelse "", "image/ktx2")) return error.Ktx2Unsupported;
        const decoded = try decodeImage(r.arena, bytes);
        r.images[index] = decoded;
        return decoded;
    }

    /// Puts `mask` into the alpha of its material's base colour texture.
    fn alphaMask(r: *Reader, mask: AlphaMask) Error!void {
        r.detail.* = mask.material;
        var found: ?usize = null;
        for (r.doc.materials, 0..) |m, i| if (std.mem.eql(u8, m.name orelse "", mask.material)) {
            if (found != null) return error.AmbiguousMaterialName;
            found = i;
        };
        const m = r.material_of[found orelse return error.MaterialNotFound] orelse
            return r.note("ignored: the alpha mask of {s} (no baked primitive has the material)", .{mask.material});
        const mat = &r.materials.items[m];
        if (mat.base_color_texture == baked.no_texture) return error.AlphaMaskWithoutTexture;
        const t = &r.textures.items[mat.base_color_texture].image;
        const alpha = try decodeImage(r.arena, try r.readFile(mask.path));
        r.detail.* = mask.path;
        if (alpha.width != t.width or alpha.height != t.height) return error.AlphaMaskSizeMismatch;
        // A copy: the image may also be another texture's, read as data.
        t.pixels = try r.arena.dupe(u8, t.pixels);
        for (0..t.pixels.len / 4) |p| {
            const a = alpha.pixels[p * 4 ..][0..4];
            if (a[0] != a[1] or a[0] != a[2] or a[3] != 255) return error.AlphaMaskNotGrey;
            t.pixels[p * 4 + 3] = a[0];
        }
        if (mat.alpha_cutoff == 0) {
            mat.alpha_cutoff = 0.5;
            try r.note("changed: {s}: opaque, made alpha-tested at cutoff 0.5 by its alpha mask", .{mask.material});
        }
    }

    fn view(r: *Reader, index: u32) Error![]const u8 {
        if (index >= r.doc.bufferViews.len) return error.MalformedGltf;
        const v = r.doc.bufferViews[index];
        if (v.buffer >= r.buffers.len or @as(u64, v.byteOffset) + v.byteLength > r.buffers[v.buffer].len) return error.MalformedGltf;
        return r.buffers[v.buffer][v.byteOffset..][0..v.byteLength];
    }

    /// The one node named `name`.
    fn findNode(r: *Reader, name: []const u8) Error!u32 {
        r.detail.* = name;
        var found: ?u32 = null;
        for (r.doc.nodes, 0..) |n, i| if (std.mem.eql(u8, n.name orelse "", name)) {
            if (found != null) return error.AmbiguousNodeName;
            found = @intCast(i);
        };
        return found orelse error.NodeNotFound;
    }

    /// The world transform of node `index`'s parent, identity for a root.
    fn parentWorld(r: *Reader, index: u32) Error!Mat4 {
        var world = identity;
        var at = index;
        // At most one step per node, or the parents form a cycle.
        for (0..r.doc.nodes.len + 1) |_| {
            const parent = for (r.doc.nodes, 0..) |n, i| {
                if (std.mem.indexOfScalar(u32, n.children, at) != null) break @as(u32, @intCast(i));
            } else return world;
            world = mul(local(r.doc.nodes[parent]), world);
            at = parent;
        }
        return error.MalformedGltf;
    }

    fn node(r: *Reader, index: u32, parent: Mat4) Error!void {
        // glTF's nodes form trees: a node visited twice is a cycle or has two parents.
        if (index >= r.doc.nodes.len or r.visited[index]) return error.MalformedGltf;
        r.visited[index] = true;
        const n = r.doc.nodes[index];
        r.detail.* = try std.fmt.allocPrint(r.arena, "nodes[{d}]", .{index});
        if (n.skin != null) return error.SkinsUnsupported;
        if (n.weights != null) return error.MorphTargetsUnsupported;
        const world = mul(parent, local(n));
        if (n.mesh) |m| {
            if (m >= r.doc.meshes.len) return error.MalformedGltf;
            if (r.doc.meshes[m].weights != null) return error.MorphTargetsUnsupported;
            try r.shown.append(r.arena, .{ .mesh = m, .world = world });
        }
        for (n.children) |c| try r.node(c, world);
    }

    /// The geometry of the nodes met: written out where they stand, or with `parts` once for all of a mesh's.
    fn build(r: *Reader, parts: bool) Error!void {
        const part_of = try r.arena.alloc(?u32, r.doc.meshes.len);
        @memset(part_of, null);
        var once: std.ArrayList(u32) = .empty;
        if (parts) {
            const places = try r.arena.alloc(u32, r.doc.meshes.len);
            @memset(places, 0);
            for (r.shown.items) |s| if (place(s.world) != null) {
                places[s.mesh] += 1;
                if (places[s.mesh] != 2 or r.triangles(s.mesh) < part_triangles) continue;
                part_of[s.mesh] = @intCast(once.items.len);
                try once.append(r.arena, s.mesh);
            };
        }
        for (r.shown.items) |s| {
            if (part_of[s.mesh]) |part| if (place(s.world)) |at| {
                var p = at;
                p.part = part;
                try r.places.append(r.arena, p);
                continue;
            };
            try r.geometry(s.mesh, s.world);
        }
        for (once.items) |m| {
            const first = r.indices.items.len;
            try r.geometry(m, identity);
            try r.parts.append(r.arena, .{ .triangles = (r.indices.items.len - first) / 3 });
        }
    }

    fn geometry(r: *Reader, mesh: u32, world: Mat4) Error!void {
        for (r.doc.meshes[mesh].primitives, 0..) |p, i| {
            r.detail.* = try std.fmt.allocPrint(r.arena, "meshes[{d}].primitives[{d}]", .{ mesh, i });
            try r.primitive(p, world);
        }
    }

    /// As the file says; whether it can be is `primitive`'s to check.
    fn triangles(r: *Reader, mesh: u32) usize {
        var n: usize = 0;
        for (r.doc.meshes[mesh].primitives) |p| {
            const a = p.indices orelse p.attributes.map.get("POSITION") orelse continue;
            if (a < r.doc.accessors.len) n += r.doc.accessors[a].count / 3;
        }
        return n;
    }

    fn primitive(r: *Reader, p: Primitive, world: Mat4) Error!void {
        if (p.mode != 4) return error.PrimitiveModeUnsupported;
        if (p.targets != null) return error.MorphTargetsUnsupported;
        const m = try r.useMaterial(p.material);
        const a = p.attributes.map;
        const x = r.uv_maps.items[m];
        const texcoord = try std.fmt.allocPrint(r.arena, "TEXCOORD_{d}", .{x.set});
        for (a.keys()) |name| {
            if (std.mem.eql(u8, name, "POSITION") or std.mem.eql(u8, name, "NORMAL") or std.mem.eql(u8, name, texcoord) or std.mem.eql(u8, name, "JOINTS_0") or std.mem.eql(u8, name, "WEIGHTS_0")) continue;
            if (std.mem.startsWith(u8, name, "JOINTS_") or std.mem.startsWith(u8, name, "WEIGHTS_")) return error.SkinsUnsupported;
            if (std.mem.startsWith(u8, name, "COLOR_")) {
                try r.note("ignored: {s} (vertex colours are not drawn)", .{name});
            } else if (std.mem.startsWith(u8, name, "TEXCOORD_")) {
                try r.note("ignored: {s} (no texture reads it)", .{name});
            } else if (std.mem.eql(u8, name, "_LEAF") or std.mem.eql(u8, name, "_TWIG") or std.mem.eql(u8, name, "_BOUGH")) {
                // The feet of what turns in the wind, xyz and then 1 or the limb's length in metres, 0 for none; read below.
            } else if (std.mem.eql(u8, name, "TANGENT")) {
                try r.note("ignored: TANGENT (normal maps take their frame from screen-space derivatives)", .{});
            } else if (name[0] == '_') {
                try r.note("ignored: {s} (an application's own attribute)", .{name});
            } else {
                r.detail.* = name;
                return error.GltfAttributeUnsupported;
            }
        }
        const mat = r.materials.items[m];
        const textured = mat.base_color_texture != baked.no_texture or mat.normal_texture != baked.no_texture or mat.metallic_roughness_texture != baked.no_texture;

        const positions = try r.accessor(a.get("POSITION") orelse return error.MalformedGltf, 3, &.{.float});
        const normals = try r.accessor(a.get("NORMAL") orelse return error.MissingNormals, 3, &.{.float});
        const uvs = if (a.get(texcoord)) |t| try r.accessor(t, 2, &.{ .float, .unsigned_byte, .unsigned_short }) else if (textured) return error.MissingTexCoords else null;
        if (normals.count != positions.count or (uvs != null and uvs.?.count != positions.count)) return error.MalformedGltf;

        var feet: [3]?View = undefined;
        for (&feet, [_][]const u8{ "_LEAF", "_TWIG", "_BOUGH" }) |*f, name| {
            f.* = if (a.get(name)) |i| try r.accessor(i, 4, &.{.float}) else null;
            if (f.* != null and f.*.?.count != positions.count) return error.MalformedGltf;
        }
        if (feet[2] != null and r.joints.items.len == 0) try r.joints.appendNTimes(r.arena, .{}, r.vertices.items.len);

        const first: u32 = @intCast(r.vertices.items.len);
        if (a.get("JOINTS_0")) |j| {
            const joints = try r.accessor(j, 4, &.{ .unsigned_byte, .unsigned_short });
            const weights = try r.accessor(a.get("WEIGHTS_0") orelse return error.MalformedGltf, 4, &.{ .float, .unsigned_byte, .unsigned_short });
            if (joints.count != positions.count or weights.count != positions.count) return error.MalformedGltf;
            try r.follows.appendNTimes(r.arena, .{}, first - r.follows.items.len);
            for (0..positions.count) |i| try r.follows.append(r.arena, followOf(joints.whole(i), weights.get(i)));
        }
        const normal_matrix = cofactor(world);
        const mirrored = determinant(world) < 0;
        for (0..positions.count) |i| {
            const uv = if (uvs) |u| u.get(i) else [4]f32{ 0, 0, 0, 0 };
            const n = transformNormal(normal_matrix, mirrored, normals.get(i)[0..3].*);
            try r.vertices.append(r.arena, .{
                .position = transformPoint(world, positions.get(i)[0..3].*),
                .normal = n,
                .u = x.map[0] * uv[0] + x.map[2] * uv[1] + x.map[4],
                .v = x.map[1] * uv[0] + x.map[3] * uv[1] + x.map[5],
            });
            if (r.joints.items.len == 0 and feet[2] == null) continue;
            var j: baked.Joints = .{};
            for (feet, 0..) |given, k| if (given) |f| {
                const at = f.get(i);
                const foot = transformPoint(world, at[0..3].*);
                const long = at[3] * std.math.cbrt(@abs(determinant(world)));
                if (k == 0) {
                    if (long > 0) j.leaf = baked.Joints.leafAt(foot);
                } else (if (k == 1) &j.twig else &j.bough).* = if (long > 0) baked.Joints.limb(foot, long) else baked.Joints.none;
            };
            try r.joints.append(r.arena, j);
        }
        const indices = if (p.indices) |i| try r.accessor(i, 1, &.{ .unsigned_byte, .unsigned_short, .unsigned_int }) else null;
        const count = if (indices) |i| i.count else positions.count;
        if (count % 3 != 0) return error.MalformedGltf;
        for (0..count / 3) |t| {
            var tri: [3]u32 = undefined;
            for (&tri, 0..) |*v, k| {
                const i: u32 = if (indices) |ix| ix.index(t * 3 + k) else @intCast(t * 3 + k);
                if (i >= positions.count) return error.MalformedGltf;
                v.* = first + i;
            }
            // A mirroring transform turns the winding inside out.
            if (mirrored) std.mem.swap(u32, &tri[1], &tri[2]);
            try r.indices.appendSlice(r.arena, &tri);
            try r.triangle_materials.append(r.arena, m);
        }
    }

    /// Primitives that share their vertices have read all of them each: only those that triangles use stay. Then there is one of
    /// `follows` and of `joints` for each vertex, or none if no primitive had any.
    fn keepUsed(r: *Reader) !void {
        const vertices = r.vertices.items;
        if (r.follows.items.len > 0) try r.follows.appendNTimes(r.arena, .{}, vertices.len - r.follows.items.len);
        const follows = r.follows.items;
        const joints = r.joints.items;
        const to = try r.arena.alloc(?u32, vertices.len);
        @memset(to, null);
        for (r.indices.items) |i| to[i] = 0;
        var kept: u32 = 0;
        for (to, 0..) |*t, i| if (t.* != null) {
            vertices[kept] = vertices[i];
            if (follows.len > 0) follows[kept] = follows[i];
            if (joints.len > 0) joints[kept] = joints[i];
            t.* = kept;
            kept += 1;
        };
        for (r.indices.items) |*i| i.* = to[i.*].?;
        r.vertices.shrinkRetainingCapacity(kept);
        if (follows.len > 0) r.follows.shrinkRetainingCapacity(kept);
        if (joints.len > 0) r.joints.shrinkRetainingCapacity(kept);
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
            4 => "VEC4",
            else => unreachable,
        };
        const component = std.enums.fromInt(Component, a.componentType) orelse return error.MalformedGltf;
        if (!std.mem.eql(u8, a.type, want) or std.mem.indexOfScalar(Component, types, component) == null) return error.MalformedGltf;
        // Integers that stand for fractions must be normalised; indices must not be.
        if (component != .float and a.normalized != (std.mem.indexOfScalar(Component, types, .float) != null)) return error.MalformedGltf;
        const data = try r.view(a.bufferView orelse return error.MalformedGltf);
        const size = n * component.size();
        const stride = r.doc.bufferViews[a.bufferView.?].byteStride orelse size;
        if (stride < size or a.count == 0) return error.MalformedGltf;
        if (@as(u64, a.byteOffset) + @as(u64, stride) * (a.count - 1) + size > data.len) return error.MalformedGltf;
        return .{ .data = data[a.byteOffset..], .stride = stride, .count = a.count, .component = component, .n = n };
    }
};

/// Shares of 255 that add up to it, whatever the weights did.
fn followOf(at: [4]u16, weights: [4]f32) baked.Follow {
    var out: baked.Follow = .{ .at = at, .share = @splat(0) };
    const sum = @max(@reduce(.Add, @as(@Vector(4, f32), weights)), 1e-6);
    var left: u8 = 255;
    var most: usize = 0;
    for (weights, &out.share, 0..) |w, *s, i| {
        s.* = @min(left, @as(u8, @intFromFloat(@round(255 * std.math.clamp(w / sum, 0, 1)))));
        left -= s.*;
        if (w > weights[most]) most = i;
    }
    out.share[most] += left;
    return out;
}

test "what a vertex goes with adds up to all of it" {
    try testing.expectEqual([4]u8{ 85, 85, 85, 0 }, followOf(.{ 1, 2, 3, 0 }, .{ 0.2, 0.2, 0.2, 0 }).share);
    try testing.expectEqual([4]u8{ 0, 204, 51, 0 }, followOf(.{ 1, 2, 3, 0 }, .{ 0, 0.8, 0.2, 0 }).share);
    for ([_][4]f32{ .{ 0.3, 0.3, 0.2, 0.2 }, .{ 0.125, 0.125, 0.125, 0.625 } }) |w| {
        var sum: u32 = 0;
        for (followOf(@splat(0), w).share) |s| sum += s;
        try testing.expectEqual(@as(u32, 255), sum);
    }
}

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

    /// Element `i` of four integers below 65536.
    fn whole(v: View, i: usize) [4]u16 {
        var out: [4]u16 = undefined;
        for (&out, 0..) |*x, c| {
            const at = v.data[i * v.stride + c * v.component.size() ..];
            x.* = if (v.component == .unsigned_byte) at[0] else std.mem.readInt(u16, at[0..2], .little);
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
    name: ?[]const u8 = null,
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
    /// By name, so that every attribute is seen and either read, noted or refused.
    attributes: std.json.ArrayHashMap(u32),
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

const TextureUse = enum { color, normal, data };

const TextureInfo = struct { index: u32, texCoord: u32 = 0, extensions: TextureExtensions = .{} };

const TextureExtensions = struct {
    KHR_texture_transform: ?struct { offset: [2]f32 = .{ 0, 0 }, rotation: f32 = 0, scale: [2]f32 = .{ 1, 1 }, texCoord: ?u32 = null } = null,
};

const Material = struct {
    name: ?[]const u8 = null,
    pbrMetallicRoughness: struct {
        baseColorFactor: [4]f32 = .{ 1, 1, 1, 1 },
        baseColorTexture: ?TextureInfo = null,
        metallicFactor: f32 = 1,
        roughnessFactor: f32 = 1,
        metallicRoughnessTexture: ?TextureInfo = null,
    } = .{},
    normalTexture: ?struct { index: u32, texCoord: u32 = 0, scale: f32 = 1, extensions: TextureExtensions = .{} } = null,
    occlusionTexture: ?std.json.Value = null,
    emissiveTexture: ?std.json.Value = null,
    emissiveFactor: [3]f32 = .{ 0, 0, 0 },
    alphaMode: enum { OPAQUE, MASK, BLEND } = .OPAQUE,
    alphaCutoff: f32 = 0.5,
    doubleSided: bool = false,
    extras: std.json.Value = .null,
    extensions: struct { KHR_materials_diffuse_transmission: ?struct { diffuseTransmissionFactor: f32 = 0, diffuseTransmissionColorFactor: [3]f32 = .{ 1, 1, 1 } } = null } = .{},
};

/// A material's texture coordinates: set `set`, with (u, v) mapped to (a u + c v + e, b u + d v + f) for `map` [a, b, c, d, e, f].
const UvMap = struct { set: u32 = 0, map: [6]f32 = .{ 1, 0, 0, 1, 0, 0 } };

/// The one set of texture coordinates and texture transform of a material's `textures` (none: set 0, the identity).
fn uvMap(textures: []const ?TextureInfo) Error!UvMap {
    var result: ?UvMap = null;
    for (textures) |info| {
        const i = info orelse continue;
        var m: UvMap = .{ .set = i.texCoord };
        if (i.extensions.KHR_texture_transform) |t| {
            // KHR_texture_transform's translation, times rotation (counter-clockwise as the image is seen, v down), times scale.
            const c = @cos(t.rotation);
            const s = @sin(t.rotation);
            m = .{ .set = t.texCoord orelse i.texCoord, .map = .{ c * t.scale[0], -s * t.scale[0], s * t.scale[1], c * t.scale[1], t.offset[0], t.offset[1] } };
        }
        if (result) |r| {
            if (r.set != m.set) return error.TexCoordSetsDiffer;
            if (!std.mem.eql(f32, &r.map, &m.map)) return error.TextureTransformsDiffer;
        }
        result = m;
    }
    return result orelse .{};
}

/// Column-major, as glTF stores it.
const Mat4 = [16]f32;
const identity: Mat4 = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };

fn local(n: Node) Mat4 {
    return n.matrix orelse trs(n.translation, n.rotation, n.scale);
}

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

/// `m` as a scale, a turn and a move; null if it mirrors, or stretches one way more than another.
fn place(m: Mat4) ?baked.Place {
    const x, const y, const z = .{ column(m, 0), column(m, 1), column(m, 2) };
    const scale = @sqrt(@reduce(.Add, x * x));
    const close = 1e-4 * scale * scale;
    for ([_]V{ y, z }) |c| if (!(@abs(@reduce(.Add, c * c) - scale * scale) < close)) return null;
    for ([_]V{ x * y, y * z, z * x }) |c| if (!(@abs(@reduce(.Add, c)) < close)) return null;
    if (!(determinant(m) > 0)) return null;
    // From the largest of its four parts, which keeps the others exact (Shepperd 1978).
    const d = [4]f32{ x[0] - y[1] - z[2], y[1] - x[0] - z[2], z[2] - x[0] - y[1], x[0] + y[1] + z[2] };
    const most = std.mem.findMax(f32, &d);
    var q: [4]f32 = switch (most) {
        0 => .{ scale + d[0], x[1] + y[0], z[0] + x[2], y[2] - z[1] },
        1 => .{ x[1] + y[0], scale + d[1], y[2] + z[1], z[0] - x[2] },
        2 => .{ z[0] + x[2], y[2] + z[1], scale + d[2], x[1] - y[0] },
        else => .{ y[2] - z[1], z[0] - x[2], x[1] - y[0], scale + d[3] },
    };
    const long = @sqrt(@reduce(.Add, @as(@Vector(4, f32), q) * q));
    for (&q) |*c| c.* /= long;
    return .{ .position = m[12..15].*, .scale = scale, .rotation = q, .part = 0 };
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

test "vertices no triangle uses go, with what they go with" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var r: Reader = undefined;
    r.arena = arena.allocator();
    r.vertices = .empty;
    r.follows = .empty;
    r.joints = .empty;
    r.indices = .empty;
    for (0..6) |i| try r.vertices.append(r.arena, .{ .position = .{ @floatFromInt(i), 0, 0 }, .normal = .{ 0, 0, 1 } });
    for (0..4) |i| try r.follows.append(r.arena, followOf(@splat(@intCast(i)), .{ 1, 0, 0, 0 }));
    for (0..6) |i| try r.joints.append(r.arena, .{ .twig = @intCast(i) });
    try r.indices.appendSlice(r.arena, &.{ 5, 1, 3, 3, 1, 5 });
    try r.keepUsed();
    try testing.expectEqualSlices(u32, &.{ 2, 0, 1, 1, 0, 2 }, r.indices.items);
    try testing.expectEqual(@as(usize, 3), r.follows.items.len);
    for ([_]f32{ 1, 3, 5 }, [_]u16{ 1, 3, 0 }, r.vertices.items, r.follows.items, r.joints.items) |x, at, v, f, j| {
        try testing.expectEqual(@as(u32, @intFromFloat(x)), j.twig);
        try testing.expectEqual(x, v.position[0]);
        try testing.expectEqual(at, f.at[0]);
    }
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
    const text = try load(gpa, io, tmp.dir, "model/scene.gltf", .{}, &detail);
    const binary = try load(gpa, io, tmp.dir, "model/scene.glb", .{}, &detail);
    try testing.expectEqual(@as(usize, 3), text.files.len);
    try testing.expectEqual(@as(usize, 2), binary.files.len);
    for ([_]bake.Input{ text.input, binary.input }) |m| {
        try testing.expectEqual(@as(usize, 9), m.vertices.len);
        // Byte indices, then short indices wound the other way, then the mirrored child's ints, flipped back.
        try testing.expectEqualSlices(u32, &.{ 0, 1, 2, 3, 5, 4, 6, 8, 7 }, m.indices);
        // Materials in the order primitives first use them: the first, glTF's default, the second.
        try testing.expectEqualSlices(u32, &.{ 0, 1, 2 }, m.triangle_materials);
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
        try testing.expectEqual(baked.Material{}, m.materials[1]);
        const b = m.materials[2];
        try testing.expectEqual(@as(u32, 2), b.metallic_roughness_texture);
        try testing.expectEqual(@as(u32, baked.no_texture), b.base_color_texture);
        try testing.expectEqual(@as(f32, 0), b.metallic_factor);
        try testing.expectEqual(@as(f32, 0.75), b.roughness_factor);
        try testing.expectEqual(@as(f32, 0), b.alpha_cutoff);
        try testing.expectEqual(@as(u32, 0), b.two_sided);
        // The PNG file as colour, and the PNG in the buffer as a normal map and as metallic-roughness: once for
        // each use, since each is stored in its own format.
        try testing.expectEqual(@as(usize, 3), m.textures.len);
        try testing.expect(m.textures[0].srgb and !m.textures[1].srgb and !m.textures[2].srgb);
        try testing.expectEqual(@as(u32, 5), m.textures[1].image.width);
        try testing.expectEqual(m.textures[1].image.pixels.ptr, m.textures[2].image.pixels.ptr);
    }
    // And it bakes: three materials, three textures.
    const result = try bake.bake(gpa, text.input);
    const mesh = try baked.read(result.blob);
    try testing.expectEqual(@as(usize, 3), mesh.materials.len);
    try testing.expectEqual(@as(usize, 3), mesh.textures.len);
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
    // Materials are read when a primitive uses them.
    const used = "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1}, \"material\": 0}]}], ";
    const textures = "\"textures\": [{\"source\": 0}], \"images\": [{\"bufferView\": 1}]";
    const cases = [_]struct { []const u8, Error, []const u8 }{
        .{ "\"extensionsUsed\": [\"KHR_draco_mesh_compression\"], " ++ plain, error.DracoCompressionUnsupported, "KHR_draco_mesh_compression" },
        .{ "\"extensionsRequired\": [\"EXT_meshopt_compression\"], " ++ plain, error.MeshoptCompressionUnsupported, "EXT_meshopt_compression" },
        .{ "\"extensionsUsed\": [\"KHR_texture_basisu\"], " ++ plain, error.Ktx2Unsupported, "KHR_texture_basisu" },
        .{ "\"extensionsUsed\": [\"KHR_texture_transform\", \"KHR_materials_clearcoat\"], " ++ plain, error.GltfExtensionUnsupported, "KHR_materials_clearcoat" },
        .{ "\"skins\": [{\"joints\": [0]}], " ++ plain, error.SkinsUnsupported, "t.gltf" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1}, \"targets\": [{\"POSITION\": 1}]}]}]", error.MorphTargetsUnsupported, "meshes[0].primitives[0]" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1}, \"mode\": 5}]}]", error.PrimitiveModeUnsupported, "meshes[0].primitives[0]" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0}}]}]", error.MissingNormals, "meshes[0].primitives[0]" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 2}}]}]", error.SparseAccessorsUnsupported, "meshes[0].primitives[0]" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1, \"JOINTS_1\": 0}}]}]", error.SkinsUnsupported, "meshes[0].primitives[0]" },
        .{ "\"meshes\": [{\"primitives\": [{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1, \"COLOUR_0\": 0}}]}]", error.GltfAttributeUnsupported, "COLOUR_0" },
        .{ used ++ "\"materials\": [{\"pbrMetallicRoughness\": {\"baseColorTexture\": {\"index\": 0}}}], " ++ textures, error.MalformedJpeg, "images[0]" },
        .{ used ++ "\"materials\": [{\"emissiveFactor\": [1, 0, 0]}]", error.EmissiveUnsupported, "materials[0]" },
        .{ used ++ "\"materials\": [{\"pbrMetallicRoughness\": {\"baseColorTexture\": {\"index\": 0}}, \"normalTexture\": {\"index\": 0, \"texCoord\": 1}}], " ++ textures, error.TexCoordSetsDiffer, "materials[0]" },
        .{ used ++ "\"materials\": [{\"pbrMetallicRoughness\": {\"baseColorTexture\": {\"index\": 0}}, \"normalTexture\": {\"index\": 0, \"extensions\": {\"KHR_texture_transform\": {\"texCoord\": 1}}}}], " ++ textures, error.TexCoordSetsDiffer, "materials[0]" },
        .{ used ++ "\"materials\": [{\"pbrMetallicRoughness\": {\"baseColorTexture\": {\"index\": 0, \"extensions\": {\"KHR_texture_transform\": {\"scale\": [2, 2]}}}}, \"normalTexture\": {\"index\": 0}}], " ++ textures, error.TextureTransformsDiffer, "materials[0]" },
    };
    for (cases) |c| {
        try tmp.dir.writeFile(io, .{ .sub_path = "t.gltf", .data = try std.mem.concat(gpa, u8, &.{ "{\"asset\": {\"version\": \"2.0\"}, ", triangle, ", ", c[0], "}" }) });
        var detail: []const u8 = "";
        try testing.expectError(c[1], load(gpa, io, tmp.dir, "t.gltf", .{}, &detail));
        try testing.expectEqualStrings(c[2], detail);
    }
}

/// Writes t.gltf, with `body` after one triangle's accessors (0 positions, 1 normals, 2 texture coordinates,
/// 3 indices) and buffer views (2 is `image`), and t.bin.
fn writeTriangle(gpa: std.mem.Allocator, dir: std.Io.Dir, image: []const u8, body: []const u8) !void {
    const io = testing.io;
    const bin = try Bin.make(gpa, image);
    try dir.writeFile(io, .{ .sub_path = "t.bin", .data = bin.bytes });
    try dir.writeFile(io, .{ .sub_path = "t.gltf", .data = try std.fmt.allocPrint(gpa,
        \\{{"asset": {{"version": "2.0"}},
        \\ "accessors": [{{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"}},
        \\               {{"bufferView": 0, "byteOffset": 36, "componentType": 5126, "count": 3, "type": "VEC3"}},
        \\               {{"bufferView": 0, "byteOffset": 72, "componentType": 5126, "count": 3, "type": "VEC2"}},
        \\               {{"bufferView": 1, "componentType": 5121, "count": 3, "type": "SCALAR"}}],
        \\ "bufferViews": [{{"buffer": 0, "byteLength": 96}}, {{"buffer": 0, "byteOffset": 96, "byteLength": 40}},
        \\                 {{"buffer": 0, "byteOffset": 136, "byteLength": {d}}}],
        \\ "buffers": [{{"uri": "t.bin", "byteLength": {d}}}], {s}}}
    , .{ image.len, bin.bytes.len, body }) });
}

const textured_triangle = "{\"attributes\": {\"POSITION\": 0, \"NORMAL\": 1, \"TEXCOORD_0\": 2}, \"indices\": 3";

test "accepted but not drawn: listed, never silent; occlusion ignored; BLEND alpha-tested; texture coordinates as the material reads them" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    // The second material would be refused, but no primitive uses it, so it is never read.
    try writeTriangle(gpa, tmp.dir, @embedFile("testdata/grey8.png"),
        \\"extensionsUsed": ["KHR_texture_transform", "KHR_materials_specular"], "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
        \\"meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 1, "TEXCOORD_1": 2, "COLOR_0": 1, "_WIND": 1}, "indices": 3, "material": 0}]}],
        \\"materials": [{"name": "leaves", "alphaMode": "BLEND", "doubleSided": true, "extensions": {"KHR_materials_specular": {}}, "occlusionTexture": {"index": 0},
        \\               "pbrMetallicRoughness": {"baseColorTexture": {"index": 0, "texCoord": 1, "extensions": {"KHR_texture_transform": {"offset": [0.5, 0.25], "rotation": 1.5707963268, "scale": [2, 3]}}}}},
        \\              {"name": "unused", "emissiveFactor": [1, 0, 0]}],
        \\"textures": [{"source": 0}], "images": [{"bufferView": 2}]
    );
    var detail: []const u8 = "";
    const model = try load(gpa, testing.io, tmp.dir, "t.gltf", .{}, &detail);
    const want = [_][]const u8{
        "ignored: KHR_materials_specular (the material model has no specular or index of refraction terms)",
        "ignored: leaves: occlusionTexture (ambient occlusion is not drawn)",
        "changed: leaves: alphaMode BLEND baked as alpha test at cutoff 0.5",
        "ignored: TEXCOORD_0 (no texture reads it)",
        "ignored: COLOR_0 (vertex colours are not drawn)",
        "ignored: _WIND (an application's own attribute)",
        "warning: leaves is alpha-tested, but its base colour is opaque everywhere (give it an alpha mask)",
    };
    try testing.expectEqual(want.len, model.notes.len);
    for (want, model.notes) |w, n| try testing.expectEqualStrings(w, n);
    try testing.expectEqual(@as(usize, 1), model.input.materials.len);
    try testing.expectEqual(@as(f32, 0.5), model.input.materials[0].alpha_cutoff);
    try testing.expect(bake.dilates(model.input.materials[0]));
    // Scaled by (2, 3), turned a quarter (u to -v, v to u), moved by (0.5, 0.25): (u, v) to (3 v + 0.5, 0.25 - 2 u).
    const v = model.input.vertices;
    try expectClose(&.{ 0.5, 0.25, 0.5, -1.75, 3.5, 0.25 }, &.{ v[0].u, v[0].v, v[1].u, v[1].v, v[2].u, v[2].v });
}

test "a material that passes light on is cloth, or a leaf where it has an alpha test" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const half = "{\"diffuseTransmissionFactor\": 0.5, \"diffuseTransmissionColorFactor\": [1, 0.62, 0.31]}";
    inline for (.{ half, "{}", half }, .{ "", "", "\"alphaMode\": \"MASK\", " }, .{ 2, 1, 1 }, .{ 1, 1, 0.5 }, .{ 1, 1, 0.5 }) |through, mask, want, blue, reflected| {
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        try writeTriangle(gpa, tmp.dir, @embedFile("testdata/grey8.png"),
            \\"extensionsUsed": ["KHR_materials_diffuse_transmission"], "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
            \\"meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1}, "indices": 3, "material": 0}]}],
        ++ "\"materials\": [{\"doubleSided\": true, " ++ mask ++ "\"extensions\": {\"KHR_materials_diffuse_transmission\": " ++ through ++ "}}]");
        var detail: []const u8 = "";
        const model = try load(gpa, testing.io, tmp.dir, "t.gltf", .{}, &detail);
        const m = model.input.materials[0];
        try testing.expectEqual(@as(u32, want), m.two_sided);
        try testing.expectApproxEqAbs(@as(f32, blue), m.through[2], 1e-6);
        try testing.expectEqual(@as(f32, reflected), m.base_color_factor[2]);
    }
}

test "one node, in its own frame" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try writeTriangle(gpa, tmp.dir, "",
        \\"scenes": [{"nodes": [0, 2]}],
        \\"nodes": [{"name": "row", "translation": [10, 2, 5], "children": [1]},
        \\          {"name": "plant", "translation": [3, 1, 4], "rotation": [0, 0.70710678, 0, 0.70710678], "mesh": 0},
        \\          {"name": "other", "translation": [-7, 0, 0], "mesh": 0}, {"name": "twin"}, {"name": "twin"}],
        \\"meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1}, "indices": 3}]}]
    );
    var detail: []const u8 = "";
    const io = testing.io;
    const whole = try load(gpa, io, tmp.dir, "t.gltf", .{}, &detail);
    try testing.expectEqual(@as(usize, 6), whole.input.vertices.len);
    // Turned a quarter about y and lifted 3 with its parent, but moved back over the origin.
    const plant = try load(gpa, io, tmp.dir, "t.gltf", .{ .node = "plant" }, &detail);
    const v = plant.input.vertices;
    try testing.expectEqual(@as(usize, 3), v.len);
    try expectClose(&.{ 0, 3, 0, 0, 3, -1, 0, 4, 0 }, &(v[0].position ++ v[1].position ++ v[2].position));
    try expectClose(&.{ 1, 0, 0 }, &v[0].normal);
    try testing.expectEqualStrings("moved: node plant by (-13.000, 0, -9.000) to stand at the origin", plant.notes[0]);
    try testing.expectError(error.NodeNotFound, load(gpa, io, tmp.dir, "t.gltf", .{ .node = "tree" }, &detail));
    try testing.expectEqualStrings("tree", detail);
    try testing.expectError(error.AmbiguousNodeName, load(gpa, io, tmp.dir, "t.gltf", .{ .node = "twin" }, &detail));
}

test "a mesh that several nodes show is a part, and written out it is what it was" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    // A sheet of 2 x 24 x 24 triangles, waved so that it has a hierarchy; mesh 1 is one triangle of it.
    const n = 24;
    var vertices: [(n + 1) * (n + 1)][3]f32 = undefined;
    for (&vertices, 0..) |*v, i| {
        const x: f32 = @floatFromInt(i % (n + 1));
        const z: f32 = @floatFromInt(i / (n + 1));
        v.* = .{ x / n, 0.1 * @sin(x) * @cos(z), z / n };
    }
    const normals: [vertices.len][3]f32 = @splat(.{ 0, 1, 0 });
    var indices: [n * n][6]u32 = undefined;
    for (&indices, 0..) |*q, i| {
        const a: u32 = @intCast(i / n * (n + 1) + i % n);
        q.* = .{ a, a + n + 1, a + 1, a + 1, a + n + 1, a + n + 2 };
    }
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "t.bin", .data = try std.mem.concat(gpa, u8, &.{ std.mem.sliceAsBytes(&vertices), std.mem.sliceAsBytes(&normals), std.mem.sliceAsBytes(&indices) }) });
    // The first node stretches, the last two are too small to be a part.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "t.gltf", .data = try std.fmt.allocPrint(gpa,
        \\{{"asset": {{"version": "2.0"}}, "scenes": [{{"nodes": [0, 1, 3, 4]}}], "nodes": [{{"mesh": 0, "scale": [1, 2, 1]}},
        \\ {{"mesh": 1, "translation": [5, 0, 0]}}, {{"mesh": 0, "rotation": [0, 0.6, 0, 0.8]}},
        \\ {{"translation": [1, 2, 3], "rotation": [0.6, 0, 0, 0.8], "scale": [2, 2, 2], "children": [2]}}, {{"mesh": 0, "rotation": [0.5, 0.5, 0.5, -0.5], "translation": [-3, 0, 0]}}],
        \\ "meshes": [{{"primitives": [{{"attributes": {{"POSITION": 0, "NORMAL": 1}}, "indices": 2}}]}}, {{"primitives": [{{"attributes": {{"POSITION": 0, "NORMAL": 1}}, "indices": 3}}]}}],
        \\ "accessors": [{{"bufferView": 0, "componentType": 5126, "count": {d}, "type": "VEC3"}}, {{"bufferView": 0, "byteOffset": {d}, "componentType": 5126, "count": {d}, "type": "VEC3"}},
        \\  {{"bufferView": 0, "byteOffset": {d}, "componentType": 5125, "count": {d}, "type": "SCALAR"}}, {{"bufferView": 0, "byteOffset": {d}, "componentType": 5125, "count": 3, "type": "SCALAR"}}],
        \\ "bufferViews": [{{"buffer": 0, "byteLength": {d}}}], "buffers": [{{"uri": "t.bin", "byteLength": {d}}}]}}
    , .{ vertices.len, @sizeOf(@TypeOf(vertices)), vertices.len, 2 * @sizeOf(@TypeOf(vertices)), 6 * indices.len, 2 * @sizeOf(@TypeOf(vertices)), 2 * @sizeOf(@TypeOf(vertices)) + @sizeOf(@TypeOf(indices)), 2 * @sizeOf(@TypeOf(vertices)) + @sizeOf(@TypeOf(indices)) }) });
    var detail: []const u8 = "";
    const flat = (try load(gpa, testing.io, tmp.dir, "t.gltf", .{}, &detail)).input;
    const parted = (try load(gpa, testing.io, tmp.dir, "t.gltf", .{ .parts = true }, &detail)).input;
    try testing.expectEqual(@as(usize, 0), flat.parts.len);
    try testing.expectEqual(@as(usize, 1), parted.parts.len);
    try testing.expectEqual(@as(usize, 2 * n * n), parted.parts[0].triangles);
    try testing.expectEqual(@as(usize, 2), parted.places.len);
    const whole = try bake.unfolded(gpa, parted);
    try testing.expectEqual(flat.indices.len, whole.indices.len);
    for (flat.indices, whole.indices) |i, j| {
        const v, const w = .{ flat.vertices[i], whole.vertices[j] };
        for (v.position ++ v.normal, w.position ++ w.normal) |x, y| try testing.expectApproxEqAbs(x, y, 1e-5);
    }
    // Baked, the sheet's clusters are there once, and at full detail they are all of its triangles; bounds and voxels are of the whole.
    const once = try baked.read((try bake.bake(gpa, parted)).blob);
    const thrice = try baked.read((try bake.bake(gpa, flat)).blob);
    var finest: [2]usize = .{ 0, 0 };
    for (once.clusters) |c| if (c.self_error == 0) {
        finest[0] += c.triangleCount();
    };
    for (once.part_clusters) |c| if (c.self_error == 0) {
        finest[1] += c.triangleCount();
    };
    try testing.expectEqual([2]usize{ 2 * n * n + 1, 2 * n * n }, finest);
    try testing.expectEqual(thrice.voxel_levels.len, once.voxel_levels.len);
    try testing.expectApproxEqAbs(thrice.voxel_levels[0].voxel_size, once.voxel_levels[0].voxel_size, 1e-5);
    for (whole.vertices) |v| {
        const d = @as(V, v.position) - @as(V, once.bounds[0..3].*);
        try testing.expect(@sqrt(@reduce(.Add, d * d)) <= once.bounds[3]);
    }
}

test "an alpha mask becomes the alpha of a material's base colour" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "grey.png", .data = @embedFile("testdata/grey8.png") });
    try tmp.dir.writeFile(io, .{ .sub_path = "colour.png", .data = @embedFile("testdata/rgb8.png") });
    try tmp.dir.writeFile(io, .{ .sub_path = "small.jpg", .data = @embedFile("testdata/jpeg_grey.jpg") });
    // "leaf" reads the same 5x5 image as base colour and as normals; "plain" has no texture; "spare" is unused.
    try writeTriangle(gpa, tmp.dir, @embedFile("testdata/rgb8.png"), "\"scenes\": [{\"nodes\": [0]}], \"nodes\": [{\"mesh\": 0}], " ++
        "\"meshes\": [{\"primitives\": [" ++ textured_triangle ++ ", \"material\": 0}, " ++ textured_triangle ++ ", \"material\": 1}]}], " ++
        \\"materials": [{"name": "leaf", "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}, "normalTexture": {"index": 0}, "extras": {"needles": true}},
        \\              {"name": "plain", "extras": "of any kind"}, {"name": "spare"}, {"name": "twin"}, {"name": "twin"}],
        \\"textures": [{"source": 0}], "images": [{"bufferView": 2}]
    );
    var detail: []const u8 = "";
    const mask: AlphaMask = .{ .material = "leaf", .path = "grey.png" };
    const model = try load(gpa, io, tmp.dir, "t.gltf", .{ .alpha_masks = &.{ mask, .{ .material = "spare", .path = "grey.png" } } }, &detail);
    const leaf = model.input.materials[0];
    try testing.expectEqual(@as(f32, 0.5), leaf.alpha_cutoff);
    try testing.expectEqualSlices(bool, &.{ true, false }, model.input.needles);
    const grey = try png.decode(gpa, @embedFile("testdata/grey8.png"));
    for (0..25) |p| {
        try testing.expectEqual(grey.pixels[p * 4], model.input.textures[leaf.base_color_texture].image.pixels[p * 4 + 3]);
        try testing.expectEqual(@as(u8, 255), model.input.textures[leaf.normal_texture].image.pixels[p * 4 + 3]);
    }
    try testing.expectEqualStrings("changed: leaf: opaque, made alpha-tested at cutoff 0.5 by its alpha mask", model.notes[0]);
    try testing.expectEqualStrings("ignored: the alpha mask of spare (no baked primitive has the material)", model.notes[1]);
    try testing.expectEqualStrings("grey.png", model.files[model.files.len - 1]);

    const cases = [_]struct { AlphaMask, Error, []const u8 }{
        .{ .{ .material = "bark", .path = "grey.png" }, error.MaterialNotFound, "bark" },
        .{ .{ .material = "twin", .path = "grey.png" }, error.AmbiguousMaterialName, "twin" },
        .{ .{ .material = "plain", .path = "grey.png" }, error.AlphaMaskWithoutTexture, "plain" },
        .{ .{ .material = "leaf", .path = "colour.png" }, error.AlphaMaskNotGrey, "colour.png" },
        .{ .{ .material = "leaf", .path = "small.jpg" }, error.AlphaMaskSizeMismatch, "small.jpg" },
    };
    for (cases) |c| {
        try testing.expectError(c[1], load(gpa, io, tmp.dir, "t.gltf", .{ .alpha_masks = &.{c[0]} }, &detail));
        try testing.expectEqualStrings(c[2], detail);
    }
}

test "textures from code take the place of a material's own, which are not read" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDir(io, "bark", .default_dir);
    for ([_][]const u8{ "bark/color.png", "bark/normal.png", "bark/roughness.png" }) |path| try tmp.dir.writeFile(io, .{ .sub_path = path, .data = @embedFile("testdata/rgb8.png") });
    // The file's own image is no PNG: reading it would fail.
    try writeTriangle(gpa, tmp.dir, "none", "\"scenes\": [{\"nodes\": [0]}], \"nodes\": [{\"mesh\": 0}], " ++
        "\"meshes\": [{\"primitives\": [" ++ textured_triangle ++ ", \"material\": 0}]}], " ++
        \\"materials": [{"name": "wood", "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "baseColorFactor": [0.5, 1, 1, 1]}}],
        \\"textures": [{"source": 0}], "images": [{"bufferView": 2}]
    );
    var detail: []const u8 = "";
    const model = try load(gpa, io, tmp.dir, "t.gltf", .{ .made = &.{.{ .material = "wood", .folder = "bark" }} }, &detail);
    const wood = model.input.materials[0];
    try testing.expectEqual([4]f32{ 0.5, 1, 1, 1 }, wood.base_color_factor);
    try testing.expectEqual(@as(f32, 0), wood.metallic_factor);
    try testing.expect(model.input.textures[wood.base_color_texture].srgb);
    try testing.expect(!model.input.textures[wood.normal_texture].srgb);
    try testing.expectEqualStrings("bark/roughness.png", model.files[model.files.len - 1]);
    // Metal goes in beside the roughness, and holes in the colour are cut out, of a leaf then, which lets through what its finish says.
    try tmp.dir.writeFile(io, .{ .sub_path = "bark/metal.png", .data = @embedFile("testdata/grey8.png") });
    try tmp.dir.writeFile(io, .{ .sub_path = "bark/color.png", .data = @embedFile("testdata/rgba8.png") });
    try tmp.dir.writeFile(io, .{ .sub_path = "bark/material.json", .data = "{\"size\": [1, 1], \"finish\": {\"through\": [0.31, 0.62, 0]}}" });
    const plated = try load(gpa, io, tmp.dir, "t.gltf", .{ .made = &.{.{ .material = "wood", .folder = "bark" }} }, &detail);
    const plate = plated.input.materials[0];
    try testing.expectEqual(@as(f32, 1), plate.metallic_factor);
    try testing.expectEqual(@as(f32, 0.5), plate.alpha_cutoff);
    try testing.expectEqual([3]f32{ 0.5, 1, 0 }, plate.through);
    try testing.expectEqual([3]f32{ 0, 0, 0 }, plate.finish.through);
    // Leaves that lie on the ground are lit as cloth, without a crown about them.
    try tmp.dir.writeFile(io, .{ .sub_path = "bark/material.json", .data = "{\"size\": [1, 1], \"lying\": true}" });
    const fallen = try load(gpa, io, tmp.dir, "t.gltf", .{ .made = &.{.{ .material = "wood", .folder = "bark" }} }, &detail);
    try testing.expectEqual(@as(u32, 2), fallen.input.materials[0].two_sided);
    const grey = try png.decode(gpa, @embedFile("testdata/grey8.png"));
    const both = plated.input.textures[plate.metallic_roughness_texture].image;
    for (0..25) |i| try testing.expectEqual(grey.pixels[i * 4], both.pixels[i * 4 + 2]);
    try testing.expectError(error.MaterialNotFound, load(gpa, io, tmp.dir, "t.gltf", .{ .made = &.{.{ .material = "stone", .folder = "bark" }} }, &detail));
    // From a folder that has one for each, by name.
    try testing.expectError(error.FileNotFound, load(gpa, io, tmp.dir, "t.gltf", .{ .made_in = "all" }, &detail));
    try testing.expectEqualStrings("all/wood/color.png", detail);
    // Two materials of one folder share its textures.
    try writeTriangle(gpa, tmp.dir, "none", "\"scenes\": [{\"nodes\": [0]}], \"nodes\": [{\"mesh\": 0}], " ++
        "\"meshes\": [{\"primitives\": [" ++ textured_triangle ++ ", \"material\": 0}, " ++ textured_triangle ++ ", \"material\": 1}]}], " ++
        \\"materials": [{"name": "near"}, {"name": "far"}]
    );
    const shared = try load(gpa, io, tmp.dir, "t.gltf", .{ .made = &.{ .{ .material = "near", .folder = "bark" }, .{ .material = "far", .folder = "bark" } } }, &detail);
    try testing.expectEqual(@as(usize, 3), shared.input.textures.len);
    try testing.expectEqual(shared.input.materials[0], shared.input.materials[1]);
}
