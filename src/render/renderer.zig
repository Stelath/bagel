//! Culling, clustered LOD selection and shading, written once on the GPU interface. A frame is the sky's tables
//! that have gone stale (src/render/sky.zig), then these passes:
//!
//! 1. Compute. Each plain mesh's instance set is culled into its own indexed indirect draw. Every baked mesh
//!    shares one geometry stream (vertices, indices, clusters, materials and three texture arrays), and one
//!    dispatch selects (instance, cluster) pairs for every baked instance, appending each to one of four pair
//!    lists by its material: alpha-tested or not, two-sided or not. Counts go straight into the draw arguments
//!    and never return to the CPU. This is pass one of two-pass occlusion culling (Haar and Aaltonen 2015;
//!    Nanite): what last frame's depth pyramid, seen from last frame's camera, hides is left for pass two.
//! 2. Visibility. The terrain's depth and id, then one indexed indirect draw per list writes depth and a 32-bit
//!    id per pixel: the pair in the upper 25 bits, the triangle in its cluster in the lower 7. One-sided lists
//!    are back-face culled, and only the alpha-tested lists read a texture and discard.
//! 3. Occlusion, while any of it is on: a compute pass per level builds the depth pyramid from that depth; pass
//!    two of selection tests what pass one left against it and appends what it does not hide to the far end of
//!    the same lists; a second visibility pass draws those. Pass two's pyramid is the next frame's pass one's.
//!    Nothing visible is missed: whatever pass one did not draw is tested against this frame's own depth.
//! 4. Shading, into a 16-bit float target in linear scene-referred light: the resolve shades every pixel once
//!    from its id, or gives it the sky; then plain meshes and the terrain draw forward into the same colour and
//!    depth targets.
//! 5. Tone: exposure and the tone curve, into the surface.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const baked = @import("baked");
const lod = @import("lod.zig");
const Environment = @import("environment.zig").Environment;
const Sky = @import("sky.zig").Sky;
const sky_bindings = @import("sky.zig").bindings;
const Terrain = @import("terrain.zig").Terrain;
const streamed = @import("streamed.zig");
const world = @import("../world/world.zig");

pub const Instance = shared.Instance;

pub const Vertex = @import("mesh.zig").Vertex;

pub const Mesh = struct {
    vertices: []const Vertex,
    /// Triangle list, counter-clockwise seen from outside.
    indices: []const u32,
    /// Bounding sphere in the mesh's own space: xyz centre, w radius.
    bounds: math.Vec4,
};

pub const MeshId = u32;

/// Must match [numthreads] in shaders/cull.slang, shaders/select.slang and shaders/pyramid.slang.
const workgroup_size = 64;
/// shaders/shared.slang's RETEST_THREADS: selection's pass two is this many threads, whatever it has to test.
const retest_threads = 65536;
/// shaders/shared.slang's WALK_LANES: threads of selection's pass one per instance.
const walk_lanes = 32;
/// Depth pyramid levels at most: enough for a surface 65536 pixels wide.
const max_levels = 16;

/// The four pair lists, by the bits of shaders/shared.slang's `listOf`: alpha-tested 2, two-sided 1.
pub const list_count = 4;

/// Pairs each list holds, 8 bytes each. Pairs past `Renderer.capacity` are dropped and counted. Ids keep 25
/// bits for the pair's index in the four lists.
pub const pair_capacity = 1 << 20;

comptime {
    std.debug.assert(list_count * pair_capacity <= 1 << 25);
}

/// What a pixel of the id target holds where nothing was drawn.
pub const no_id = 0xffff_ffff;

/// Every pair draws this many indices, counting from 0; the visibility shader collapses those past its triangles.
const cluster_indices = blk: {
    var indices: [baked.max_triangles * 3]u32 = undefined;
    for (&indices, 0..) |*index, i| index.* = i;
    break :blk indices;
};

/// What a frame is drawn from.
pub const View = struct {
    view_proj: math.Mat4,
    /// Frustum planes, eye and error threshold, in the form the CPU reference takes them.
    lod: lod.View,
    /// The view ray through normalised device coordinates (x, y) is ray[2] + x ray[0] + y ray[1].
    ray: [3]math.Vec3,

    /// From `eye` towards `target` with Y up, onto a surface of `size` pixels, at one pixel of error.
    pub fn init(size: [2]u32, eye: math.Vec3, target: math.Vec3, fov_y: f32, near: f32) View {
        const aspect = @as(f32, @floatFromInt(size[0])) / @as(f32, @floatFromInt(size[1]));
        const view_proj = math.mul(math.perspective(fov_y, aspect, near), math.lookAt(eye, target, .{ 0, 1, 0 }));
        // The camera's axes, as `math.lookAt` builds them.
        const forward = math.normalize(target - eye);
        const right = math.normalize(math.cross(forward, .{ 0, 1, 0 }));
        const up = math.cross(right, forward);
        const t = @tan(fov_y / 2);
        return .{
            .view_proj = view_proj,
            .lod = .{
                .planes = math.frustumPlanes(view_proj),
                .eye = eye,
                .proj_px = @as(f32, @floatFromInt(size[1])) / (2 * t),
                .threshold_px = 1,
                .near = near,
            },
            .ray = .{ right * splat(t * aspect), up * splat(t), forward },
        };
    }
};

/// Shaders take light in units of this many lux (and lux per steradian), so a sunlit white surface reads about
/// 40 and the scene's 16-bit float target holds highlights a thousand times brighter before it overflows.
pub const light_unit = 1024;

/// The material fields that name a texture, each with its arrays' format uncompressed, and its compressed format
/// on the GPU and as baked; arrays are compressed where the device samples it and every texture in them is.
const kinds = .{
    .{ "base_color_texture", gpu.TextureFormat.rgba8_unorm_srgb, gpu.TextureFormat.bc7_rgba_unorm_srgb, baked.Format.bc7_srgb },
    .{ "normal_texture", gpu.TextureFormat.rgba8_unorm, gpu.TextureFormat.bc5_rg_unorm, baked.Format.bc5_unorm },
    .{ "metallic_roughness_texture", gpu.TextureFormat.rgba8_unorm, gpu.TextureFormat.bc7_rgba_unorm, baked.Format.bc7_unorm },
};

/// Texture arrays per kind, one per size class, so a texture keeps its own size without padding to the largest.
/// Four, since WebGPU lets a stage sample 16 textures: the resolve's ids, 3 kinds of 4 and the sky's 2.
const size_classes = 4;

/// The first texture of `mesh` the material arrays cannot hold, if any.
pub fn unsupportedTexture(mesh: baked.Mesh) ?u32 {
    for (mesh.textures, 0..) |t, i| if (t.width != t.height or !std.math.isPowerOfTwo(t.width)) return @intCast(i);
    return null;
}

pub const Renderer = struct {
    device: *gpu.Device,
    cull_pipeline: gpu.ComputePipeline,
    forward_pipeline: gpu.RenderPipeline,
    /// Selection's pass one, then pass two.
    select_pipelines: [2]gpu.ComputePipeline,
    /// The depth pyramid's first level, from the depth, then each further level.
    pyramid_pipelines: [2]gpu.ComputePipeline,
    /// One per pair list.
    visibility_pipelines: [list_count]gpu.RenderPipeline,
    resolve_pipeline: gpu.RenderPipeline,
    tone_pipeline: gpu.RenderPipeline,
    /// The self-test's forward reference for the resolve: back-face culled, then not.
    reference_pipelines: [2]gpu.RenderPipeline,
    /// `cluster_indices`, the index buffer of every pair list's draw.
    cluster_indices: gpu.Buffer,
    /// Trilinear, repeating, anisotropic: for every material texture.
    sampler: gpu.Sampler,
    /// `shared.View` and `shared.Tone`, rewritten each frame; one `shared.List` per list, pass one's then pass two's.
    view_buffer: gpu.Buffer,
    tone_buffer: gpu.Buffer,
    list_buffers: [2 * list_count]gpu.Buffer,
    /// `shared.Occlusion` for selection's pass one (last frame's pyramid) and pass two (this frame's), rewritten
    /// each frame; one `shared.PyramidLevel` per level of the pyramid.
    occlusion_buffers: [2]gpu.Buffer,
    level_buffers: [max_levels]gpu.Buffer,
    /// Every level of the depth pyramid, grown with the surface; `pyramid_texels` it holds.
    pyramid: ?gpu.Buffer = null,
    pyramid_texels: usize = 0,
    /// The pyramid's view once a frame has built it, until the surface changes size; pass one tests against it.
    history: ?shared.Occlusion = null,
    /// The parts of culling switched on.
    culling: shared.Culling = .{},
    /// What each pass of the last frame did, after the sky's, for `Device.passTimes`.
    pass_labels: [64][]const u8 = undefined,
    pass_count: usize = 0,
    sky: Sky,
    /// Null until the first frame, then rebuilt whenever the surface changes size.
    targets: ?Targets = null,
    meshes: std.ArrayList(GpuMesh) = .empty,
    /// Plain meshes' instance sets.
    sets: std.ArrayList(Set) = .empty,
    /// Copies of every baked mesh, to build the stream from; and every baked instance with its mesh's index in `baked`.
    baked: std.ArrayList(baked.Mesh) = .empty,
    baked_instances: std.ArrayList(Instance) = .empty,
    instance_meshes: std.ArrayList(u32) = .empty,
    /// `lod.clusterBounds` of each mesh in `baked`.
    bounds: std.ArrayList([]lod.Bounds) = .empty,
    /// Built before the first frame and again before the frame after any baked mesh or instance is added.
    stream: ?Stream = null,
    stale: bool = true,
    /// The largest side in texels a material texture is drawn at, a power of two; larger ones lose their finest
    /// levels. Read when the stream is built.
    texture_size: u32 = 4096,
    /// Pairs each list keeps this frame, at most `pair_capacity`.
    capacity: u32 = pair_capacity,
    /// Keeps the pair lists of the last frame instead of selecting again, so frames read back one after the
    /// other see the same lists, which selection fills in no fixed order.
    freeze: bool = false,
    /// Shades the pair lists forward, as each fragment is rasterised, instead of through the visibility buffer;
    /// the self-test's reference for the resolve.
    reference: bool = false,
    /// A baked world's ground and streamed instances, from `drawWorld` on.
    terrain: ?Terrain = null,
    streamed: ?streamed.Streamed = null,

    const GpuMesh = union(enum) {
        plain: struct { vertices: gpu.Buffer, indices: gpu.Buffer, index_count: u32, bounds: math.Vec4 },
        /// Into `baked`.
        baked: u32,
    };

    pub const Set = struct {
        mesh: MeshId,
        count: u32,
        camera: gpu.Buffer,
        instances: gpu.Buffer,
        /// Visible instance indices.
        list: gpu.Buffer,
        /// One `shared.DrawArgs`, readable with `Frame.readBuffer`.
        args: gpu.Buffer,
        cull_group: gpu.BindGroup,
        draw_group: gpu.BindGroup,
    };

    /// The geometry stream of every baked mesh, and the pair lists. Its buffers stay until the device goes,
    /// since the GPU interface frees only textures one by one.
    pub const Stream = struct {
        vertices: gpu.Buffer,
        /// Each mesh's, counting from its first vertex in `vertices`.
        indices: gpu.Buffer,
        /// Each mesh's, pointing into `indices` and at materials in `materials`.
        clusters: gpu.Buffer,
        /// `shared.Selectable` per cluster, in the same order.
        selectables: gpu.Buffer,
        /// `shared.BakedMesh` per baked mesh.
        meshes: gpu.Buffer,
        instances: gpu.Buffer,
        instance_meshes: gpu.Buffer,
        instance_count: u32,
        /// `baked.Material`s, each mesh's in turn, with texture indices turned into size classes and layers.
        materials: gpu.Buffer,
        /// One per size class of each entry of `kinds`; a class no texture is in gets a 1x1 array.
        arrays: [kinds.len][size_classes]gpu.Texture,
        /// The four lists, `pair_capacity` pairs apart.
        draws: gpu.Buffer,
        /// One `shared.Counts`: a `shared.ClusterArgs` per list, pass one's then pass two's, readable with
        /// `Frame.readBuffer`, then what pass one left for pass two.
        args: gpu.Buffer,
        /// What pass one left for pass two: `instance_count` instances, then `list_count * pair_capacity` pairs.
        retest: gpu.Buffer,
        /// Pass one's lists, then pass two's.
        visibility_groups: [2 * list_count]gpu.BindGroup,
        reference_groups: [2 * list_count]gpu.BindGroup,
    };

    pub const Targets = struct {
        size: [2]u32,
        /// Sampled by the pyramid's first level.
        depth: gpu.Texture,
        /// `r32_uint`: the visibility pass's ids.
        ids: gpu.Texture,
        /// `rgba16_float`: linear scene-referred light, before exposure.
        scene: gpu.Texture,
        resolve_group: gpu.BindGroup,
        tone_group: gpu.BindGroup,
        /// Selection's pass one and pass two, which read the stream and the pyramid.
        select_groups: [2]gpu.BindGroup,
        /// The pyramid's levels at this size: what each level's pass gets, and its pass's group.
        levels: [max_levels]shared.PyramidLevel,
        level_count: usize,
        pyramid_groups: [max_levels]gpu.BindGroup,
    };

    pub fn init(device: *gpu.Device) !Renderer {
        const d = device;
        const indices = try d.createBuffer(.{ .size = @sizeOf(@TypeOf(cluster_indices)), .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(indices, 0, std.mem.asBytes(&cluster_indices));
        const visibility = try d.createShaderModule(@embedFile("shaders/visibility"));
        const reference = try d.createShaderModule(@embedFile("shaders/reference"));
        const select = try d.createShaderModule(@embedFile("shaders/select"));
        const pyramid = try d.createShaderModule(@embedFile("shaders/pyramid"));
        // Reversed depth: near is 1, so nearer means greater.
        const depth: gpu.DepthState = .{ .compare = .greater, .write = true };
        var self: Renderer = .{
            .device = d,
            .cull_pipeline = try d.createComputePipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/cull")),
                .entry = "cs_main",
                .workgroup_size = workgroup_size,
                .bindings = &.{ .uniform, .storage, .storage, .storage },
            }),
            .forward_pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/mesh")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .vertex = .{ .stride = @sizeOf(Vertex), .attributes = &.{
                    .{ .format = .float32x3, .offset = @offsetOf(Vertex, "position"), .location = 0 },
                    .{ .format = .float32x3, .offset = @offsetOf(Vertex, "normal"), .location = 1 },
                } },
                .color_format = .rgba16_float,
                .depth = depth,
                .cull_mode = .back,
                .bindings = &([_]gpu.Binding{ .uniform, .storage, .storage } ++ sky_bindings),
            }),
            .select_pipelines = undefined,
            .pyramid_pipelines = undefined,
            .visibility_pipelines = undefined,
            .resolve_pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/resolve")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                // Drawn in the pass that keeps the visibility pass's depth for the forward draws.
                .depth = .{ .compare = .always, .write = false },
                .cull_mode = .none,
                .bindings = &(resolve_bindings ++ sky_bindings),
            }),
            .tone_pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/tone")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = d.colorFormat(),
                .cull_mode = .none,
                .bindings = &.{ .uniform, .texture },
            }),
            .reference_pipelines = undefined,
            .cluster_indices = indices,
            .sampler = try d.createSampler(.{ .max_anisotropy = 8 }),
            .view_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.View), .usage = .{ .uniform = true, .copy_dst = true } }),
            .tone_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.Tone), .usage = .{ .uniform = true, .copy_dst = true } }),
            .list_buffers = undefined,
            .occlusion_buffers = undefined,
            .level_buffers = undefined,
            .sky = try .init(d),
        };
        for (&self.select_pipelines, [_][:0]const u8{ "cs_first", "cs_second" }) |*pipeline, entry| pipeline.* = try d.createComputePipeline(.{
            .module = select,
            .entry = entry,
            .workgroup_size = workgroup_size,
            .bindings = &.{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .storage },
        });
        for (&self.pyramid_pipelines, [_][:0]const u8{ "cs_first", "cs_down" }, [_][]const gpu.Binding{ &.{ .uniform, .storage, .texture }, &.{ .uniform, .storage } }) |*pipeline, entry, bindings|
            pipeline.* = try d.createComputePipeline(.{ .module = pyramid, .entry = entry, .workgroup_size = workgroup_size, .bindings = bindings });
        for (&self.occlusion_buffers) |*b| b.* = try d.createBuffer(.{ .size = @sizeOf(shared.Occlusion), .usage = .{ .uniform = true, .copy_dst = true } });
        for (&self.level_buffers) |*b| b.* = try d.createBuffer(.{ .size = @sizeOf(shared.PyramidLevel), .usage = .{ .uniform = true, .copy_dst = true } });
        for (&self.visibility_pipelines, 0..) |*pipeline, i| {
            const alpha_tested = i & 2 != 0;
            pipeline.* = try d.createRenderPipeline(.{
                .module = visibility,
                .vertex_entry = "vs_main",
                .fragment_entry = if (alpha_tested) "fs_alpha" else "fs_opaque",
                .color_format = .r32_uint,
                .depth = depth,
                .cull_mode = if (i & 1 != 0) .none else .back,
                .bindings = if (alpha_tested) &visibility_alpha_bindings else visibility_alpha_bindings[0..visibility_opaque_bindings],
            });
        }
        for (&self.list_buffers, 0..) |*buffer, i|
            buffer.* = try self.upload(std.mem.asBytes(&shared.List{ .index = @intCast(i % list_count), .top = @intFromBool(i >= list_count) }), .{ .uniform = true, .copy_dst = true });
        for (&self.reference_pipelines, [_]gpu.CullMode{ .back, .none }) |*pipeline, cull| pipeline.* = try d.createRenderPipeline(.{
            .module = reference,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = depth,
            .cull_mode = cull,
            .bindings = &(reference_bindings ++ sky_bindings),
        });
        return self;
    }

    /// Bindings of shaders/visibility.slang; the opaque lists' pipelines take only the first ones.
    const visibility_alpha_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage } ++ @as([size_classes]gpu.Binding, @splat(.texture)) ++ [_]gpu.Binding{.sampler};
    const visibility_opaque_bindings = 7;
    const material_bindings = @as([kinds.len * size_classes]gpu.Binding, @splat(.texture)) ++ [_]gpu.Binding{.sampler};
    const resolve_bindings = [_]gpu.Binding{ .uniform, .texture, .storage, .storage, .storage, .storage, .storage, .storage } ++ material_bindings;
    const reference_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage } ++ material_bindings;

    /// GPU objects belong to the device and go with `Device.deinit`.
    pub fn deinit(self: *Renderer, allocator: std.mem.Allocator) void {
        for (self.baked.items) |m| freeMesh(allocator, m);
        self.baked.deinit(allocator);
        for (self.bounds.items) |b| allocator.free(b);
        self.bounds.deinit(allocator);
        self.baked_instances.deinit(allocator);
        self.instance_meshes.deinit(allocator);
        self.meshes.deinit(allocator);
        self.sets.deinit(allocator);
        if (self.terrain) |*t| t.deinit(allocator);
        if (self.streamed) |*s| s.deinit(allocator);
    }

    /// Draws `w`'s terrain, coloured by four of its maps (see shaders/terrain.slang), and its streamed instances
    /// with a baked mesh per kind, from the next frame on. `w` must outlive the renderer; its changes reach the
    /// GPU through `applyWorld`.
    pub fn drawWorld(self: *Renderer, allocator: std.mem.Allocator, w: *const world.World, world_kinds: []const streamed.Kind, maps: [4][]const u8) !void {
        self.terrain = try .init(self.device, allocator, w.index, w.ground, maps, sky_bindings, self.sky.resources());
        self.streamed = try .init(allocator, w, world_kinds);
        self.stale = true;
    }

    /// Uploads what one `World.update` changed, before the frame that should show it.
    pub fn applyWorld(self: *Renderer, changes: []const world.Change) void {
        const s = if (self.streamed) |*s| s else return;
        s.apply(self.device, if (self.stale) null else self.worldTarget(), changes);
    }

    fn worldTarget(self: *const Renderer) streamed.Target {
        const st = self.stream.?;
        return .{ .instances = st.instances, .instance_meshes = st.instance_meshes, .base = @intCast(self.baked_instances.items.len), .empty = @intCast(self.baked.items.len) };
    }

    pub fn addMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: Mesh) !MeshId {
        const vertices = try self.upload(std.mem.sliceAsBytes(mesh.vertices), .{ .vertex = true, .copy_dst = true });
        const indices = try self.upload(std.mem.sliceAsBytes(mesh.indices), .{ .index = true, .copy_dst = true });
        try self.meshes.append(allocator, .{ .plain = .{ .vertices = vertices, .indices = indices, .index_count = @intCast(mesh.indices.len), .bounds = mesh.bounds } });
        return @intCast(self.meshes.items.len - 1);
    }

    /// Copies a baked mesh into the geometry stream, which is built again before the next frame. `mesh` may be
    /// freed afterwards.
    /// shortcut: keeps a copy of every baked mesh in memory and builds the whole stream again whenever one is
    /// added, leaving the old buffers to the device; append into buffers with room to spare once games add
    /// meshes while running or memory matters.
    pub fn addBakedMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: baked.Mesh) !MeshId {
        if (unsupportedTexture(mesh) != null) return error.TextureNotSquarePowerOfTwo;
        var copy: baked.Mesh = .{ .bounds = mesh.bounds, .vertices = &.{}, .indices = &.{}, .clusters = &.{}, .materials = &.{}, .textures = &.{}, .texture_data = &.{} };
        errdefer freeMesh(allocator, copy);
        copy.vertices = try dupe(allocator, baked.Vertex, mesh.vertices);
        copy.indices = try dupe(allocator, u32, mesh.indices);
        copy.clusters = try dupe(allocator, baked.Cluster, mesh.clusters);
        copy.materials = try dupe(allocator, baked.Material, mesh.materials);
        copy.textures = try dupe(allocator, baked.Texture, mesh.textures);
        copy.texture_data = try dupe(allocator, u8, mesh.texture_data);
        try self.meshes.ensureUnusedCapacity(allocator, 1);
        try self.bounds.ensureUnusedCapacity(allocator, 1);
        const bounds = try lod.clusterBounds(allocator, mesh);
        errdefer allocator.free(bounds);
        try self.baked.append(allocator, copy);
        self.bounds.appendAssumeCapacity(bounds);
        self.meshes.appendAssumeCapacity(.{ .baked = @intCast(self.baked.items.len - 1) });
        self.stale = true;
        return @intCast(self.meshes.items.len - 1);
    }

    /// Copies `instances` to the GPU, to be drawn with `mesh` every frame from the next one on.
    pub fn addInstances(self: *Renderer, allocator: std.mem.Allocator, mesh: MeshId, instances: []const Instance) !void {
        if (instances.len == 0) return error.NoInstances;
        if (self.meshes.items[mesh] == .baked) {
            try self.instance_meshes.appendNTimes(allocator, self.meshes.items[mesh].baked, instances.len);
            errdefer self.instance_meshes.shrinkRetainingCapacity(self.instance_meshes.items.len - instances.len);
            try self.baked_instances.appendSlice(allocator, instances);
            self.stale = true;
            return;
        }
        const d = self.device;
        const camera = try d.createBuffer(.{ .size = @sizeOf(shared.Camera), .usage = .{ .uniform = true, .copy_dst = true } });
        const stored = try self.upload(std.mem.sliceAsBytes(instances), .{ .storage = true, .copy_dst = true });
        const list = try d.createBuffer(.{ .size = 4 * instances.len, .usage = .{ .storage = true } });
        const args = try d.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } });
        try self.sets.append(allocator, .{
            .mesh = mesh,
            .count = @intCast(instances.len),
            .camera = camera,
            .instances = stored,
            .list = list,
            .args = args,
            .cull_group = try d.createBindGroup(self.cull_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list }, .{ .buffer = args } }),
            .draw_group = try d.createBindGroup(self.forward_pipeline, &([_]gpu.Resource{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list } } ++ self.sky.resources())),
        });
    }

    /// Culls, selects and draws everything into `frame`, lit by `environment`. First builds the stream if a
    /// baked mesh or instance was added, and the targets if the surface changed size.
    pub fn render(self: *Renderer, allocator: std.mem.Allocator, frame: *gpu.Frame, view: View, environment: Environment) !void {
        const d = self.device;
        const size = d.size();
        if (self.stale) {
            try self.buildStream(allocator);
            if (self.targets) |*t| {
                t.resolve_group = try self.resolveGroup(t.ids);
                t.select_groups = try self.selectGroups();
            }
        }
        if (self.targets == null or !std.meta.eql(self.targets.?.size, size)) try self.buildTargets(size);
        const stream = self.stream.?;
        const targets = self.targets.?;
        self.pass_count = 0;

        const v = view.lod;
        d.writeBuffer(self.view_buffer, 0, std.mem.asBytes(&shared.View{
            .view_proj = @bitCast(view.view_proj),
            .planes = @bitCast(v.planes),
            .eye = vec4(v.eye),
            .ray_x = vec4(view.ray[0]),
            .ray_y = vec4(view.ray[1]),
            .ray_z = vec4(view.ray[2]),
            .size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .proj_px = v.proj_px,
            .threshold_px = v.threshold_px,
            .near = v.near,
            .instance_total = stream.instance_count,
            .capacity = @min(self.capacity, pair_capacity),
            .stride = pair_capacity,
        }));
        d.writeBuffer(self.tone_buffer, 0, std.mem.asBytes(&shared.Tone{ .exposure = environment.exposureScale() * light_unit, .curve = @backingInt(environment.tone_curve) }));
        if (self.terrain) |*t| t.prepare(d, view.view_proj, v, size);
        for (self.sets.items) |set| {
            const plain = self.meshes.items[set.mesh].plain;
            d.writeBuffer(set.camera, 0, std.mem.asBytes(&shared.Camera{
                .view_proj = @bitCast(view.view_proj),
                .planes = @bitCast(v.planes),
                .bounds = plain.bounds,
                .eye = vec4(v.eye),
                .instance_total = set.count,
            }));
            d.writeBuffer(set.args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = plain.index_count, .instance_count = 0 }));
        }
        const select = !self.freeze and stream.instance_count > 0;
        const occluding = select and self.culling.occludes();
        const levels = targets.levels[0..targets.level_count];
        const current = self.occlusionOf(view, size, levels);
        var last = self.history orelse current;
        last.valid = @intFromBool(self.history != null);
        last.flags = self.culling;
        d.writeBuffer(self.occlusion_buffers[0], 0, std.mem.asBytes(&last));
        d.writeBuffer(self.occlusion_buffers[1], 0, std.mem.asBytes(&current));
        if (select) {
            const args: shared.Counts = .{ .lists = @splat(.{ .draw = .{ .index_count = cluster_indices.len, .instance_count = 0 } }) };
            d.writeBuffer(stream.args, 0, std.mem.asBytes(&args));
        }

        self.sky.update(frame, environment, view);
        var compute = frame.beginComputePass();
        self.label("select 1");
        for (self.sets.items) |set| {
            compute.setPipeline(self.cull_pipeline);
            compute.setBindGroup(set.cull_group);
            compute.dispatch(std.math.divCeil(u32, set.count, workgroup_size) catch unreachable);
        }
        if (select) {
            compute.setPipeline(self.select_pipelines[0]);
            compute.setBindGroup(targets.select_groups[0]);
            compute.dispatch(std.math.divCeil(u32, stream.instance_count * walk_lanes, workgroup_size) catch unreachable);
        }
        compute.end();

        var pass = frame.beginRenderPass(.{
            .color = .{ .texture = targets.ids, .clear = @splat(no_id) },
            .depth = .{ .texture = targets.depth },
        });
        self.label("visibility 1");
        if (self.terrain) |*t| t.draw(&pass, t.id_pipeline, t.id_group);
        // Without pass two its lists are empty, or frozen; either way they draw here.
        self.drawLists(&pass, 0, if (occluding) list_count else 2 * list_count);
        pass.end();

        if (occluding) {
            for (levels, 0..) |level, k| {
                compute = frame.beginComputePass();
                self.label("pyramid");
                compute.setPipeline(self.pyramid_pipelines[@intFromBool(k > 0)]);
                compute.setBindGroup(targets.pyramid_groups[k]);
                compute.dispatch(std.math.divCeil(u32, level.dst_size[0] * level.dst_size[1], workgroup_size) catch unreachable);
                compute.end();
            }
            compute = frame.beginComputePass();
            self.label("select 2");
            compute.setPipeline(self.select_pipelines[1]);
            compute.setBindGroup(targets.select_groups[1]);
            compute.dispatch(retest_threads / workgroup_size);
            compute.end();
            pass = frame.beginRenderPass(.{
                .color = .{ .texture = targets.ids, .load = .load },
                .depth = .{ .texture = targets.depth, .load = .load },
            });
            self.label("visibility 2");
            self.drawLists(&pass, list_count, 2 * list_count);
            pass.end();
            self.history = current;
        }

        pass = frame.beginRenderPass(.{
            .color = .{ .texture = targets.scene },
            .depth = .{ .texture = targets.depth, .load = .load },
        });
        self.label("resolve and forward");
        pass.setPipeline(self.resolve_pipeline);
        pass.setBindGroup(targets.resolve_group);
        pass.draw(3, 1);
        if (self.reference and stream.instance_count > 0) {
            pass.setIndexBuffer(self.cluster_indices);
            for (stream.reference_groups, 0..) |group, i| {
                pass.setPipeline(self.reference_pipelines[i & 1]);
                pass.setBindGroup(group);
                pass.drawIndexedIndirect(stream.args, i * @sizeOf(shared.ClusterArgs));
            }
        }
        for (self.sets.items) |set| {
            const plain = self.meshes.items[set.mesh].plain;
            pass.setPipeline(self.forward_pipeline);
            pass.setBindGroup(set.draw_group);
            pass.setVertexBuffer(plain.vertices);
            pass.setIndexBuffer(plain.indices);
            pass.drawIndexedIndirect(set.args, 0);
        }
        if (self.terrain) |*t| t.draw(&pass, t.pipeline, t.group);
        pass.end();

        pass = frame.beginRenderPass(.{});
        self.label("tone");
        pass.setPipeline(self.tone_pipeline);
        pass.setBindGroup(targets.tone_group);
        pass.draw(3, 1);
        pass.end();
    }

    /// Pass labels of the last `render`, one per pass it began after the sky's, for `Device.passTimes`.
    pub fn passLabels(self: *const Renderer) []const []const u8 {
        return self.pass_labels[0..self.pass_count];
    }

    fn label(self: *Renderer, name: []const u8) void {
        if (self.pass_count == self.pass_labels.len) return;
        self.pass_labels[self.pass_count] = name;
        self.pass_count += 1;
    }

    /// Visibility draws of lists `from` to `to`, pass one's then pass two's. The reference path leaves the ids
    /// empty, so the resolve gives those pixels the sky and the reference draws them forward instead.
    fn drawLists(self: *Renderer, pass: *gpu.RenderPass, from: usize, to: usize) void {
        const stream = self.stream.?;
        if (self.reference or stream.instance_count == 0) return;
        pass.setIndexBuffer(self.cluster_indices);
        for (from..to) |i| {
            pass.setPipeline(self.visibility_pipelines[i % list_count]);
            pass.setBindGroup(stream.visibility_groups[i]);
            pass.drawIndexedIndirect(stream.args, i * @sizeOf(shared.ClusterArgs));
        }
    }

    /// What selection's occlusion tests need of `view`, with this frame's pyramid.
    fn occlusionOf(self: *const Renderer, view: View, size: [2]u32, levels: []const shared.PyramidLevel) shared.Occlusion {
        const m = view.view_proj;
        var o: shared.Occlusion = .{
            .view_proj = @bitCast(m),
            .size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .scale = .{ math.length(.{ m[0][0], m[1][0], m[2][0] }), math.length(.{ m[0][1], m[1][1], m[2][1] }) },
            .near = view.lod.near,
            .valid = 1,
            .flags = self.culling,
            .levels = @intCast(levels.len),
            .level = @splat(@splat(0)),
        };
        for (levels, o.level[0..levels.len]) |l, *to| to.* = .{ l.dst_size[0], l.dst_size[1], l.dst_offset, 0 };
        return o;
    }

    fn buildTargets(self: *Renderer, size: [2]u32) !void {
        const d = self.device;
        if (self.targets) |t| for ([_]gpu.Texture{ t.depth, t.ids, t.scene }) |texture| d.destroyTexture(texture);
        self.targets = null;
        self.history = null;
        // Level k is ceil(size / 2^(k+1)), down to one texel.
        var levels: [max_levels]shared.PyramidLevel = undefined;
        var count: usize = 0;
        var src = size;
        var texels: u32 = 0;
        while (true) {
            if (count == max_levels) return error.SurfaceTooLarge;
            const dst: [2]u32 = .{ (src[0] + 1) / 2, (src[1] + 1) / 2 };
            levels[count] = .{ .src_size = src, .dst_size = dst, .src_offset = if (count > 0) levels[count - 1].dst_offset else 0, .dst_offset = texels };
            texels += dst[0] * dst[1];
            count += 1;
            if (dst[0] == 1 and dst[1] == 1) break;
            src = dst;
        }
        // shortcut: the pyramid only grows, and a larger one leaves the old buffer to the device, as the stream does.
        if (texels > self.pyramid_texels) {
            self.pyramid = try d.createBuffer(.{ .size = @as(u64, texels) * 4, .usage = .{ .storage = true } });
            self.pyramid_texels = texels;
        }
        const depth = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .depth32_float, .usage = .{ .render_target = true, .sampled = true } });
        const ids = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .r32_uint, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
        const scene = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
        var t: Targets = .{
            .size = size,
            .depth = depth,
            .ids = ids,
            .scene = scene,
            .resolve_group = try self.resolveGroup(ids),
            .tone_group = try d.createBindGroup(self.tone_pipeline, &.{ .{ .buffer = self.tone_buffer }, .{ .texture = scene } }),
            .select_groups = try self.selectGroups(),
            .levels = levels,
            .level_count = count,
            .pyramid_groups = undefined,
        };
        for (levels[0..count], 0..) |l, k| {
            d.writeBuffer(self.level_buffers[k], 0, std.mem.asBytes(&l));
            const own = [_]gpu.Resource{ .{ .buffer = self.level_buffers[k] }, .{ .buffer = self.pyramid.? }, .{ .texture = depth } };
            t.pyramid_groups[k] = try d.createBindGroup(self.pyramid_pipelines[@intFromBool(k > 0)], if (k == 0) &own else own[0..2]);
        }
        self.targets = t;
    }

    /// Selection's pass one and pass two, which differ in the pyramid they test against. Needs the pyramid.
    fn selectGroups(self: *Renderer) ![2]gpu.BindGroup {
        const s = self.stream.?;
        var groups: [2]gpu.BindGroup = undefined;
        const pyramid = self.pyramid.?;
        for (&groups, self.select_pipelines, self.occlusion_buffers) |*g, pipeline, occlusion| g.* = try self.device.createBindGroup(pipeline, &.{
            .{ .buffer = self.view_buffer }, .{ .buffer = occlusion }, .{ .buffer = s.instances }, .{ .buffer = s.instance_meshes }, .{ .buffer = s.meshes },
            .{ .buffer = s.selectables },    .{ .buffer = s.draws },   .{ .buffer = s.args },      .{ .buffer = pyramid },           .{ .buffer = s.retest },
        });
        return groups;
    }

    fn resolveGroup(self: *Renderer, ids: gpu.Texture) !gpu.BindGroup {
        const s = self.stream.?;
        return self.device.createBindGroup(self.resolve_pipeline, &([_]gpu.Resource{
            .{ .buffer = self.view_buffer }, .{ .texture = ids },      .{ .buffer = s.instances }, .{ .buffer = s.clusters },
            .{ .buffer = s.draws },          .{ .buffer = s.indices }, .{ .buffer = s.vertices },  .{ .buffer = s.materials },
        } ++ self.materialResources(s) ++ self.sky.resources()));
    }

    /// Every material texture array, kind by kind, and the sampler: `material_bindings`.
    fn materialResources(self: *const Renderer, s: Stream) [kinds.len * size_classes + 1]gpu.Resource {
        var r: [kinds.len * size_classes + 1]gpu.Resource = undefined;
        for (0..kinds.len * size_classes) |i| r[i] = .{ .texture = s.arrays[i / size_classes][i % size_classes] };
        r[r.len - 1] = .{ .sampler = self.sampler };
        return r;
    }

    /// Builds the geometry stream, its pair lists and their bind groups from every baked mesh and instance,
    /// replacing the old ones. Empty buffers get one unused element, as the GPU interface needs.
    fn buildStream(self: *Renderer, allocator: std.mem.Allocator) !void {
        const d = self.device;
        var totals: @Vector(3, usize) = @splat(0);
        for (self.baked.items) |m| totals += @Vector(3, usize){ m.vertices.len, m.indices.len, m.clusters.len };
        const storage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true };
        const vertices = try d.createBuffer(.{ .size = @max(1, totals[0]) * @sizeOf(baked.Vertex), .usage = storage });
        const indices = try d.createBuffer(.{ .size = @max(1, totals[1]) * 4, .usage = storage });
        const clusters = try d.createBuffer(.{ .size = @max(1, totals[2]) * @sizeOf(baked.Cluster), .usage = storage });
        const selectables = try d.createBuffer(.{ .size = @max(1, totals[2]) * @sizeOf(shared.Selectable), .usage = storage });
        // One more, with no clusters, for the world's entries that draw nothing (see `worldTarget`).
        const meshes = try allocator.alloc(shared.BakedMesh, self.baked.items.len + 1);
        defer allocator.free(meshes);
        meshes[self.baked.items.len] = .{ .bounds = @splat(0), .cluster_base = 0, .cluster_count = 0 };
        // Where each mesh starts in the vertices, indices, clusters and materials.
        var base: @Vector(4, u32) = @splat(0);
        for (self.baked.items, self.bounds.items, meshes[0..self.baked.items.len]) |m, bounds, *gpu_mesh| {
            if (m.vertices.len > 0) d.writeBuffer(vertices, base[0] * @sizeOf(baked.Vertex), std.mem.sliceAsBytes(m.vertices));
            const moved_indices = try allocator.alloc(u32, m.indices.len);
            defer allocator.free(moved_indices);
            for (moved_indices, m.indices) |*to, from| to.* = from + base[0];
            if (m.indices.len > 0) d.writeBuffer(indices, base[1] * 4, std.mem.sliceAsBytes(moved_indices));
            const moved_clusters = try allocator.alloc(baked.Cluster, m.clusters.len);
            defer allocator.free(moved_clusters);
            for (moved_clusters, m.clusters) |*to, from| {
                to.* = from;
                to.index_offset += base[1];
                to.triangle_count_material = baked.Cluster.pack(from.triangleCount(), from.material() + base[3]);
            }
            if (m.clusters.len > 0) d.writeBuffer(clusters, base[2] * @sizeOf(baked.Cluster), std.mem.sliceAsBytes(moved_clusters));
            const select = try allocator.alloc(shared.Selectable, m.clusters.len);
            defer allocator.free(select);
            for (select, m.clusters, bounds) |*to, c, b| {
                const material = m.materials[c.material()];
                to.* = .{
                    .self_sphere = c.self_sphere,
                    .parent_sphere = c.parent_sphere,
                    .self_error = c.self_error,
                    .parent_error = c.parent_error,
                    .triangles = c.triangleCount(),
                    // shaders/shared.slang's `listOf`.
                    .list = @as(u32, if (material.alpha_cutoff > 0) 2 else 0) + @intFromBool(material.two_sided != 0),
                    .sphere = b.sphere,
                    .cone = b.cone,
                };
            }
            if (m.clusters.len > 0) d.writeBuffer(selectables, base[2] * @sizeOf(shared.Selectable), std.mem.sliceAsBytes(select));
            gpu_mesh.* = .{ .bounds = m.bounds, .cluster_base = base[2], .cluster_count = @intCast(m.clusters.len) };
            base += @Vector(4, u32){ @intCast(m.vertices.len), @intCast(m.indices.len), @intCast(m.clusters.len), @intCast(m.materials.len) };
        }
        const materials = try self.buildMaterials(allocator);
        const own: u32 = @intCast(self.baked_instances.items.len);
        // The world's slots follow the renderer's own instances.
        const count = own + if (self.streamed) |w| w.capacity() else 0;
        const instances = try d.createBuffer(.{ .size = @max(1, count) * @sizeOf(Instance), .usage = storage });
        const instance_meshes = try d.createBuffer(.{ .size = @max(1, count) * 4, .usage = storage });
        if (own > 0) {
            d.writeBuffer(instances, 0, std.mem.sliceAsBytes(self.baked_instances.items));
            d.writeBuffer(instance_meshes, 0, std.mem.sliceAsBytes(self.instance_meshes.items));
        }
        const draws = try d.createBuffer(.{ .size = list_count * pair_capacity * @sizeOf(shared.Pair), .usage = .{ .storage = true, .copy_src = true } });
        const args = try d.createBuffer(.{ .size = @sizeOf(shared.Counts), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } });
        if (self.stream) |old| for (old.arrays) |kind| for (kind) |a| d.destroyTexture(a);
        var s: Stream = .{
            .vertices = vertices,
            .indices = indices,
            .clusters = clusters,
            .selectables = selectables,
            .meshes = try self.upload(std.mem.sliceAsBytes(meshes), storage),
            .instances = instances,
            .instance_meshes = instance_meshes,
            .instance_count = count,
            .materials = materials.buffer,
            .arrays = materials.arrays,
            .draws = draws,
            .args = args,
            .retest = try d.createBuffer(.{ .size = (@as(u64, count) + list_count * pair_capacity) * @sizeOf(shared.Pair), .usage = .{ .storage = true } }),
            .visibility_groups = undefined,
            .reference_groups = undefined,
        };
        const material = self.materialResources(s);
        for (&s.visibility_groups, &s.reference_groups, self.list_buffers, 0..) |*visibility, *reference, list, i| {
            const all = [_]gpu.Resource{
                .{ .buffer = self.view_buffer }, .{ .buffer = list },    .{ .buffer = instances }, .{ .buffer = clusters },
                .{ .buffer = draws },            .{ .buffer = indices }, .{ .buffer = vertices },  .{ .buffer = s.materials },
            } ++ material ++ self.sky.resources();
            // The base colour arrays and the sampler.
            const alpha = material[0..size_classes].* ++ [_]gpu.Resource{.{ .sampler = self.sampler }};
            visibility.* = try d.createBindGroup(self.visibility_pipelines[i % list_count], if (i & 2 != 0) &(all[0..8].* ++ alpha) else all[0..visibility_opaque_bindings]);
            reference.* = try d.createBindGroup(self.reference_pipelines[i & 1], &all);
        }
        self.stream = s;
        self.stale = false;
        if (self.streamed) |*w| w.uploadAll(d, self.worldTarget());
    }

    /// The material buffer and the texture arrays of every baked mesh, materials in mesh order. Each kind's
    /// textures go into size classes by their side, at most `texture_size`; a material names its texture as
    /// ((layer << 2) | class) + 1, or 0 for none, as shaders/shared.slang's `materialTexel` reads it.
    fn buildMaterials(self: *Renderer, allocator: std.mem.Allocator) !struct { buffer: gpu.Buffer, arrays: [kinds.len][size_classes]gpu.Texture } {
        const d = self.device;
        const cap = self.texture_size;
        if (!std.math.isPowerOfTwo(cap)) return error.InvalidTextureSize;
        var materials: std.ArrayList(baked.Material) = .empty;
        defer materials.deinit(allocator);
        for (self.baked.items) |m| try materials.appendSlice(allocator, @alignCast(m.materials));
        if (materials.items.len == 0) try materials.append(allocator, .{}); // no empty buffers

        var arrays: [kinds.len][size_classes]gpu.Texture = undefined;
        inline for (kinds, &arrays) |kind, *class_arrays| {
            const field = kind[0];
            // Each power-of-two side a texture of this kind is drawn at, as a bit.
            var sides: u32 = 0;
            for (self.baked.items) |m| for (m.textures, 0..) |t, i| if (usedAs(m, field, i)) {
                sides |= @min(t.width, cap);
            };
            // Largest first, 0 for none. shortcut: past four sides, the classes are the largest three and the
            // smallest, and a texture between loses its finest levels to the class below; add classes if a game
            // mixes more sizes.
            var class_sides: [size_classes]u32 = @splat(0);
            for (&class_sides, 0..) |*side, c| {
                if (sides == 0) break;
                side.* = if (c + 1 < size_classes) std.math.floorPowerOfTwo(u32, sides) else sides & (~sides + 1);
                sides &= side.* - 1;
            }
            // Each class's layers, and whether every texture in it is baked compressed for the device to sample.
            var layers: [size_classes]u32 = @splat(0);
            var compressed: [size_classes]bool = @splat(d.supports(kind[2]));
            var material_base: usize = 0;
            for (self.baked.items) |m| {
                for (m.textures, 0..) |t, i| if (usedAs(m, field, i)) {
                    const c = classOf(class_sides, @min(t.width, cap));
                    for (m.materials, materials.items[material_base..][0..m.materials.len]) |source, *gpu_material| {
                        if (@field(source, field) == i) @field(gpu_material, field) = (layers[c] << 2 | c) + 1;
                    }
                    layers[c] += 1;
                    if (t.format != kind[3] or class_sides[c] < 4) compressed[c] = false;
                };
                material_base += m.materials.len;
            }
            for (materials.items) |*m| if (@field(m, field) == baked.no_texture) {
                @field(m, field) = 0;
            };
            var largest_decoded: u32 = 0;
            for (class_arrays, class_sides, layers, compressed) |*array, side, n, bc| {
                if (n > 0 and !bc) largest_decoded = @max(largest_decoded, side);
                array.* = try d.createTexture(if (n == 0)
                    .{ .width = 1, .height = 1, .dimension = .@"2d_array", .format = kind[1], .usage = .{ .sampled = true } }
                else
                    .{ .width = side, .height = side, .dimension = .@"2d_array", .layers = n, .mip_levels = baked.mipCount(side, side), .format = if (bc) kind[2] else kind[1], .usage = .{ .sampled = true, .copy_dst = true } });
            }
            // For compressed textures in uncompressed arrays: where the device has no BC, as WebGPU may not.
            const scratch = try allocator.alloc(u8, @as(usize, largest_decoded) * largest_decoded * 4);
            defer allocator.free(scratch);
            var next: [size_classes]u32 = @splat(0);
            for (self.baked.items) |m| for (m.textures, 0..) |t, i| if (usedAs(m, field, i)) {
                const c = classOf(class_sides, @min(t.width, cap));
                const side = class_sides[c];
                const skipped = std.math.log2_int(u32, t.width / side);
                for (0..baked.mipCount(side, side)) |level| {
                    const data = m.textureLevel(@intCast(i), @intCast(level + skipped));
                    const s = side >> @intCast(level);
                    if (t.format.compressed() and !compressed[c]) {
                        baked.decodeLevel(t.format, data, s, s, scratch[0 .. s * s * 4]);
                        d.writeTexture(class_arrays[c], @intCast(level), next[c], scratch[0 .. s * s * 4]);
                    } else d.writeTexture(class_arrays[c], @intCast(level), next[c], data);
                }
                next[c] += 1;
            };
        }
        return .{ .buffer = try self.upload(std.mem.sliceAsBytes(materials.items), .{ .storage = true, .copy_dst = true }), .arrays = arrays };
    }

    /// Whether a material of `m` reads texture `i` as `field`.
    fn usedAs(m: baked.Mesh, comptime field: []const u8, i: usize) bool {
        for (m.materials) |source| if (@field(source, field) == i) return true;
        return false;
    }

    /// The class of a texture drawn at `side`: the largest no larger.
    fn classOf(class_sides: [size_classes]u32, side: u32) u32 {
        for (class_sides, 0..) |s, c| if (s <= side) return @intCast(c);
        unreachable; // the smallest side is a class
    }

    /// `allocator.dupe` for the unaligned views of a baked blob.
    fn dupe(allocator: std.mem.Allocator, comptime T: type, items: []align(1) const T) ![]T {
        const copy = try allocator.alloc(T, items.len);
        @memcpy(copy, items);
        return copy;
    }

    /// Frees a copy made by `addBakedMesh`, whose slices `dupe` allocated aligned.
    fn freeMesh(allocator: std.mem.Allocator, m: baked.Mesh) void {
        allocator.free(@as([]const baked.Vertex, @alignCast(m.vertices)));
        allocator.free(@as([]const u32, @alignCast(m.indices)));
        allocator.free(@as([]const baked.Cluster, @alignCast(m.clusters)));
        allocator.free(@as([]const baked.Material, @alignCast(m.materials)));
        allocator.free(@as([]const baked.Texture, @alignCast(m.textures)));
        allocator.free(m.texture_data);
    }

    fn upload(self: *Renderer, bytes: []const u8, usage: gpu.BufferUsage) !gpu.Buffer {
        const buffer = try self.device.createBuffer(.{ .size = bytes.len, .usage = usage });
        self.device.writeBuffer(buffer, 0, bytes);
        return buffer;
    }
};

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}
