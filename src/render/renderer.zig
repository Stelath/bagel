//! Culling, clustered LOD selection and shading, written once on the GPU interface. A frame is four passes:
//!
//! 1. Compute. Each plain mesh's instance set is culled into its own indexed indirect draw. Every baked mesh
//!    shares one geometry stream (vertices, indices, clusters, materials and three texture arrays), and one
//!    dispatch selects (instance, cluster) pairs for every baked instance, appending each to one of four pair
//!    lists by its material: alpha-tested or not, two-sided or not. Counts go straight into the draw arguments
//!    and never return to the CPU.
//! 2. Visibility. One indexed indirect draw per list writes depth and a 32-bit id per pixel: the pair in the
//!    upper 25 bits, the triangle in its cluster in the lower 7. One-sided lists are back-face culled, and only
//!    the alpha-tested lists read a texture and discard.
//! 3. Shading, into a 16-bit float target in linear scene-referred light: the resolve shades every pixel once
//!    from its id, or gives it the sky; then plain meshes draw forward into the same colour and depth targets.
//! 4. Tone: exposure and the tone curve, into the surface.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const baked = @import("baked");
const lod = @import("lod.zig");
const Environment = @import("environment.zig").Environment;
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

/// Must match [numthreads] in shaders/cull.slang and shaders/select.slang.
const workgroup_size = 64;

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

/// The flat sky of shaders/sky.slang, from the environment, in `light_unit`s: a blue of luminance 1 whose irradiance on the ground
/// follows the sun's height, from 15% of the sun's light outside the air at noon to nothing when the sun is 6
/// degrees below the horizon; the ground reflects sun and sky by its albedo.
/// shortcut: a flat sky; the atmosphere of Hillaire 2020 replaces it, with this function, in the next writer's part.
pub fn skyUniform(e: Environment) shared.Sky {
    const sun = e.sunDirection();
    const light = e.sunLight(0);
    const blue: math.Vec3 = .{ 0.76, 1.03, 1.38 };
    const sky = blue * splat(std.math.clamp(sun[1] + 0.1, 0, 1.1) * 0.15 * e.sun_illuminance);
    const ground = e.ground_albedo * (sky + light * splat(@max(sun[1], 0)));
    const unit = splat(1.0 / @as(f32, light_unit));
    return .{ .sun_direction = vec4(sun), .sun_illuminance = vec4(light * unit), .sky_irradiance = vec4(sky * unit), .ground_irradiance = vec4(ground * unit) };
}

/// The bindings of shaders/sky.slang, which come last in every pipeline that imports it, and what fills them.
const sky_bindings = [_]gpu.Binding{.uniform};

/// The material fields that name a texture, one texture array each, with that array's format and the
/// texel of its default layer 0, which materials without such a texture sample.
const kinds = .{
    .{ "base_color_texture", gpu.TextureFormat.rgba8_unorm_srgb, [4]u8{ 255, 255, 255, 255 } },
    .{ "normal_texture", gpu.TextureFormat.rgba8_unorm, [4]u8{ 128, 128, 255, 255 } }, // flat
    .{ "metallic_roughness_texture", gpu.TextureFormat.rgba8_unorm, [4]u8{ 255, 255, 255, 255 } }, // roughness 1, metallic as its factor
};

/// The first texture of `mesh` the material arrays cannot hold, if any.
pub fn unsupportedTexture(mesh: baked.Mesh) ?u32 {
    for (mesh.textures, 0..) |t, i| if (t.width != t.height or !std.math.isPowerOfTwo(t.width)) return @intCast(i);
    return null;
}

pub const Renderer = struct {
    device: *gpu.Device,
    cull_pipeline: gpu.ComputePipeline,
    forward_pipeline: gpu.RenderPipeline,
    select_pipeline: gpu.ComputePipeline,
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
    /// `shared.View`, `shared.Sky` and `shared.Tone`, rewritten each frame; one `shared.List` per list.
    view_buffer: gpu.Buffer,
    sky_buffer: gpu.Buffer,
    tone_buffer: gpu.Buffer,
    list_buffers: [list_count]gpu.Buffer,
    /// Null until the first frame, then rebuilt whenever the surface changes size.
    targets: ?Targets = null,
    meshes: std.ArrayList(GpuMesh) = .empty,
    /// Plain meshes' instance sets.
    sets: std.ArrayList(Set) = .empty,
    /// Copies of every baked mesh, to build the stream from; and every baked instance with its mesh's index in `baked`.
    baked: std.ArrayList(baked.Mesh) = .empty,
    baked_instances: std.ArrayList(Instance) = .empty,
    instance_meshes: std.ArrayList(u32) = .empty,
    /// Built before the first frame and again before the frame after any baked mesh or instance is added.
    stream: ?Stream = null,
    stale: bool = true,
    /// Side in texels of every layer of the material texture arrays, a power of two; read when the stream is built.
    /// shortcut: one size for every material texture, so larger ones lose their finest levels and smaller ones
    /// are scaled up; bucket the arrays by size when a material needs more.
    texture_size: u32 = 1024,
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
        /// `shared.BakedMesh` per baked mesh.
        meshes: gpu.Buffer,
        instances: gpu.Buffer,
        instance_meshes: gpu.Buffer,
        instance_count: u32,
        /// `baked.Material`s, each mesh's in turn, with texture indices turned into layers.
        materials: gpu.Buffer,
        /// One per entry of `kinds`.
        arrays: [kinds.len]gpu.Texture,
        /// The four lists, `pair_capacity` pairs apart.
        draws: gpu.Buffer,
        /// One `shared.ClusterArgs` per list, readable with `Frame.readBuffer`.
        args: gpu.Buffer,
        select_group: gpu.BindGroup,
        visibility_groups: [list_count]gpu.BindGroup,
        reference_groups: [list_count]gpu.BindGroup,
    };

    pub const Targets = struct {
        size: [2]u32,
        depth: gpu.Texture,
        /// `r32_uint`: the visibility pass's ids.
        ids: gpu.Texture,
        /// `rgba16_float`: linear scene-referred light, before exposure.
        scene: gpu.Texture,
        resolve_group: gpu.BindGroup,
        tone_group: gpu.BindGroup,
    };

    pub fn init(device: *gpu.Device) !Renderer {
        const d = device;
        const indices = try d.createBuffer(.{ .size = @sizeOf(@TypeOf(cluster_indices)), .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(indices, 0, std.mem.asBytes(&cluster_indices));
        const visibility = try d.createShaderModule(@embedFile("shaders/visibility"));
        const reference = try d.createShaderModule(@embedFile("shaders/reference"));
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
            .select_pipeline = try d.createComputePipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/select")),
                .entry = "cs_main",
                .workgroup_size = workgroup_size,
                .bindings = &.{ .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .storage },
            }),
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
            .sky_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.Sky), .usage = .{ .uniform = true, .copy_dst = true } }),
            .tone_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.Tone), .usage = .{ .uniform = true, .copy_dst = true } }),
            .list_buffers = undefined,
        };
        for (&self.visibility_pipelines, &self.list_buffers, 0..) |*pipeline, *buffer, i| {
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
            buffer.* = try self.upload(std.mem.asBytes(&shared.List{ .index = @intCast(i) }), .{ .uniform = true, .copy_dst = true });
        }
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
    const visibility_alpha_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .sampler };
    const visibility_opaque_bindings = 7;
    const resolve_bindings = [_]gpu.Binding{ .uniform, .texture, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .sampler };
    const reference_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .sampler };

    /// GPU objects belong to the device and go with `Device.deinit`.
    pub fn deinit(self: *Renderer, allocator: std.mem.Allocator) void {
        for (self.baked.items) |m| freeMesh(allocator, m);
        self.baked.deinit(allocator);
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
        self.terrain = try .init(self.device, allocator, w.index, w.ground, maps, sky_bindings, .{.{ .buffer = self.sky_buffer }});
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
        try self.baked.append(allocator, copy);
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
            .draw_group = try d.createBindGroup(self.forward_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list }, .{ .buffer = self.sky_buffer } }),
        });
    }

    /// Culls, selects and draws everything into `frame`, lit by `environment`. First builds the stream if a
    /// baked mesh or instance was added, and the targets if the surface changed size.
    pub fn render(self: *Renderer, allocator: std.mem.Allocator, frame: *gpu.Frame, view: View, environment: Environment) !void {
        const d = self.device;
        const size = d.size();
        if (self.stale) {
            try self.buildStream(allocator);
            if (self.targets) |*t| t.resolve_group = try self.resolveGroup(t.ids);
        }
        if (self.targets == null or !std.meta.eql(self.targets.?.size, size)) try self.buildTargets(size);
        const stream = self.stream.?;
        const targets = self.targets.?;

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
        d.writeBuffer(self.sky_buffer, 0, std.mem.asBytes(&skyUniform(environment)));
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
        if (select) {
            const args: [list_count]shared.ClusterArgs = @splat(.{ .draw = .{ .index_count = cluster_indices.len, .instance_count = 0 } });
            d.writeBuffer(stream.args, 0, std.mem.asBytes(&args));
        }

        var compute = frame.beginComputePass();
        for (self.sets.items) |set| {
            compute.setPipeline(self.cull_pipeline);
            compute.setBindGroup(set.cull_group);
            compute.dispatch(std.math.divCeil(u32, set.count, workgroup_size) catch unreachable);
        }
        if (select) {
            compute.setPipeline(self.select_pipeline);
            compute.setBindGroup(stream.select_group);
            compute.dispatch(std.math.divCeil(u32, stream.instance_count, workgroup_size) catch unreachable);
        }
        compute.end();

        var pass = frame.beginRenderPass(.{
            .color = .{ .texture = targets.ids, .clear = @splat(no_id) },
            .depth = .{ .texture = targets.depth },
        });
        // The reference path leaves the ids empty, so the resolve below gives every pixel the sky.
        if (!self.reference and stream.instance_count > 0) {
            pass.setIndexBuffer(self.cluster_indices);
            for (self.visibility_pipelines, stream.visibility_groups, 0..) |pipeline, group, i| {
                pass.setPipeline(pipeline);
                pass.setBindGroup(group);
                pass.drawIndexedIndirect(stream.args, i * @sizeOf(shared.ClusterArgs));
            }
        }
        pass.end();

        pass = frame.beginRenderPass(.{
            .color = .{ .texture = targets.scene },
            .depth = .{ .texture = targets.depth, .load = .load },
        });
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
        pass.setPipeline(self.tone_pipeline);
        pass.setBindGroup(targets.tone_group);
        pass.draw(3, 1);
        pass.end();
    }

    fn buildTargets(self: *Renderer, size: [2]u32) !void {
        const d = self.device;
        if (self.targets) |t| for ([_]gpu.Texture{ t.depth, t.ids, t.scene }) |texture| d.destroyTexture(texture);
        self.targets = null;
        const ids = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .r32_uint, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
        const scene = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
        self.targets = .{
            .size = size,
            .depth = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .depth32_float, .usage = .{ .render_target = true } }),
            .ids = ids,
            .scene = scene,
            .resolve_group = try self.resolveGroup(ids),
            .tone_group = try d.createBindGroup(self.tone_pipeline, &.{ .{ .buffer = self.tone_buffer }, .{ .texture = scene } }),
        };
    }

    fn resolveGroup(self: *Renderer, ids: gpu.Texture) !gpu.BindGroup {
        const s = self.stream.?;
        return self.device.createBindGroup(self.resolve_pipeline, &.{
            .{ .buffer = self.view_buffer }, .{ .texture = ids },         .{ .buffer = s.instances },  .{ .buffer = s.clusters },
            .{ .buffer = s.draws },          .{ .buffer = s.indices },    .{ .buffer = s.vertices },   .{ .buffer = s.materials },
            .{ .texture = s.arrays[0] },     .{ .texture = s.arrays[1] }, .{ .texture = s.arrays[2] }, .{ .sampler = self.sampler },
            .{ .buffer = self.sky_buffer },
        });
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
        // One more, with no clusters, for the world's entries that draw nothing (see `worldTarget`).
        const meshes = try allocator.alloc(shared.BakedMesh, self.baked.items.len + 1);
        defer allocator.free(meshes);
        meshes[self.baked.items.len] = .{ .bounds = @splat(0), .cluster_base = 0, .cluster_count = 0 };
        // Where each mesh starts in the vertices, indices, clusters and materials.
        var base: @Vector(4, u32) = @splat(0);
        for (self.baked.items, meshes[0..self.baked.items.len]) |m, *gpu_mesh| {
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
        const args = try d.createBuffer(.{ .size = list_count * @sizeOf(shared.ClusterArgs), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } });
        if (self.stream) |old| for (old.arrays) |a| d.destroyTexture(a);
        var s: Stream = .{
            .vertices = vertices,
            .indices = indices,
            .clusters = clusters,
            .meshes = try self.upload(std.mem.sliceAsBytes(meshes), storage),
            .instances = instances,
            .instance_meshes = instance_meshes,
            .instance_count = count,
            .materials = materials.buffer,
            .arrays = materials.arrays,
            .draws = draws,
            .args = args,
            .select_group = undefined,
            .visibility_groups = undefined,
            .reference_groups = undefined,
        };
        s.select_group = try d.createBindGroup(self.select_pipeline, &.{
            .{ .buffer = self.view_buffer }, .{ .buffer = instances },   .{ .buffer = instance_meshes }, .{ .buffer = s.meshes },
            .{ .buffer = clusters },         .{ .buffer = s.materials }, .{ .buffer = draws },           .{ .buffer = args },
        });
        for (&s.visibility_groups, &s.reference_groups, self.list_buffers, 0..) |*visibility, *reference, list, i| {
            const all = [_]gpu.Resource{
                .{ .buffer = self.view_buffer }, .{ .buffer = list },         .{ .buffer = instances },    .{ .buffer = clusters },
                .{ .buffer = draws },            .{ .buffer = indices },      .{ .buffer = vertices },     .{ .buffer = s.materials },
                .{ .texture = s.arrays[0] },     .{ .texture = s.arrays[1] }, .{ .texture = s.arrays[2] }, .{ .sampler = self.sampler },
                .{ .buffer = self.sky_buffer },
            };
            const alpha = [_]gpu.Resource{ .{ .texture = s.arrays[0] }, .{ .sampler = self.sampler } };
            visibility.* = try d.createBindGroup(self.visibility_pipelines[i], if (i & 2 != 0) &(all[0..8].* ++ alpha) else all[0..visibility_opaque_bindings]);
            reference.* = try d.createBindGroup(self.reference_pipelines[i & 1], &all);
        }
        self.stream = s;
        self.stale = false;
        if (self.streamed) |*w| w.uploadAll(d, self.worldTarget());
    }

    /// The material buffer and the texture arrays of every baked mesh, materials in mesh order.
    fn buildMaterials(self: *Renderer, allocator: std.mem.Allocator) !struct { buffer: gpu.Buffer, arrays: [kinds.len]gpu.Texture } {
        const d = self.device;
        const size = self.texture_size;
        if (!std.math.isPowerOfTwo(size)) return error.InvalidTextureSize;
        const levels = baked.mipCount(size, size);
        var materials: std.ArrayList(baked.Material) = .empty;
        defer materials.deinit(allocator);
        for (self.baked.items) |m| try materials.appendSlice(allocator, @alignCast(m.materials));
        if (materials.items.len == 0) try materials.append(allocator, .{}); // no empty buffers
        const scratch = try allocator.alloc([4]u8, size * size);
        defer allocator.free(scratch);

        var arrays: [kinds.len]gpu.Texture = undefined;
        inline for (kinds, &arrays) |kind, *array| {
            const field = kind[0];
            // Layer 0 is the default; then each mesh's textures of this kind, in order, each once.
            var layers: u32 = 1;
            var material_base: usize = 0;
            for (self.baked.items) |m| {
                for (0..m.textures.len) |t| {
                    var used = false;
                    for (m.materials, materials.items[material_base..][0..m.materials.len]) |source, *gpu_material| {
                        if (@field(source, field) != t) continue;
                        @field(gpu_material, field) = layers;
                        used = true;
                    }
                    layers += @intFromBool(used);
                }
                material_base += m.materials.len;
            }
            for (materials.items) |*m| if (@field(m, field) == baked.no_texture) {
                @field(m, field) = 0;
            };
            array.* = try d.createTexture(.{ .width = size, .height = size, .dimension = .@"2d_array", .layers = layers, .mip_levels = levels, .format = kind[1], .usage = .{ .sampled = true, .copy_dst = true } });
            @memset(scratch, kind[2]);
            for (0..levels) |level| d.writeTexture(array.*, @intCast(level), 0, std.mem.sliceAsBytes(scratch[0 .. (size >> @intCast(level)) * (size >> @intCast(level))]));
            var layer: u32 = 1;
            for (self.baked.items) |m| for (m.textures, 0..) |t, i| {
                for (m.materials) |source| {
                    if (@field(source, field) == i) break;
                } else continue;
                const texture: u32 = @intCast(i);
                for (0..levels) |level| {
                    const side = size >> @intCast(level);
                    if (side <= t.width) {
                        // Square with a power-of-two side, so this baked level is exactly `side` wide.
                        d.writeTexture(array.*, @intCast(level), layer, m.textureLevel(texture, std.math.log2_int(u32, t.width / side)));
                    } else {
                        upscale(m.textureLevel(texture, 0), t.width, scratch[0 .. side * side], side);
                        d.writeTexture(array.*, @intCast(level), layer, std.mem.sliceAsBytes(scratch[0 .. side * side]));
                    }
                }
                layer += 1;
            };
        }
        return .{ .buffer = try self.upload(std.mem.sliceAsBytes(materials.items), .{ .storage = true, .copy_dst = true }), .arrays = arrays };
    }

    /// `src`, `n` texels square, scaled up to `dst`, `side` texels square, bilinearly between texel centres
    /// and wrapping as the sampler's repeat does. Filters the stored values, sRGB or not, not linear light.
    fn upscale(src: []const u8, n: u32, dst: [][4]u8, side: u32) void {
        const scale = @as(f32, @floatFromInt(n)) / @as(f32, @floatFromInt(side));
        for (0..side) |y| for (0..side) |x| {
            const fx = (@as(f32, @floatFromInt(x)) + 0.5) * scale - 0.5;
            const fy = (@as(f32, @floatFromInt(y)) + 0.5) * scale - 0.5;
            const x0 = @floor(fx);
            const y0 = @floor(fy);
            const tx = fx - x0;
            const ty = fy - y0;
            const ix: i64 = @intFromFloat(x0);
            const iy: i64 = @intFromFloat(y0);
            // Texel offsets of the four neighbours: left and right columns, top and bottom rows.
            const left: usize = @intCast(@mod(ix, n) * 4);
            const right: usize = @intCast(@mod(ix + 1, n) * 4);
            const top: usize = @intCast(@mod(iy, n) * n * 4);
            const bottom: usize = @intCast(@mod(iy + 1, n) * n * 4);
            for (&dst[y * side + x], 0..) |*c, k| {
                const tl: f32 = @floatFromInt(src[top + left + k]);
                const tr: f32 = @floatFromInt(src[top + right + k]);
                const bl: f32 = @floatFromInt(src[bottom + left + k]);
                const br: f32 = @floatFromInt(src[bottom + right + k]);
                c.* = @intFromFloat(@round(std.math.lerp(std.math.lerp(tl, tr, tx), std.math.lerp(bl, br, tx), ty)));
            }
        };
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
