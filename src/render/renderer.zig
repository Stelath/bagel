//! Culling, clustered LOD selection and drawing, written once on the GPU interface. Each instance set
//! gets one compute dispatch and one indexed indirect draw. For a plain mesh the dispatch appends the
//! visible instances; for a baked mesh it appends (instance, cluster) pairs, each drawn as one instance
//! of a cluster. Either way it counts them straight into the instance count of the indirect draw
//! arguments, so the count never returns to the CPU. Baked meshes' materials share one storage buffer
//! and their textures three texture arrays, one per kind, so one draw reaches every material.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const baked = @import("baked");
const lod = @import("lod.zig");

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
pub const SetId = u32;

/// Must match [numthreads] in shaders/cull.slang and shaders/select.slang.
const workgroup_size = 64;

/// Pairs the draw list of one baked instance set holds, 8 bytes each. Pairs past it are dropped and counted.
pub const pair_capacity = 1 << 20;

/// Every pair draws this many indices, counting from 0; the cluster shader collapses those past its triangles.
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

    /// From `eye` towards `target` with Y up, onto a surface of `size` pixels, at one pixel of error.
    pub fn init(size: [2]u32, eye: math.Vec3, target: math.Vec3, fov_y: f32, near: f32) View {
        const aspect = @as(f32, @floatFromInt(size[0])) / @as(f32, @floatFromInt(size[1]));
        const view_proj = math.mul(math.perspective(fov_y, aspect, near), math.lookAt(eye, target, .{ 0, 1, 0 }));
        return .{ .view_proj = view_proj, .lod = .{
            .planes = math.frustumPlanes(view_proj),
            .eye = eye,
            .proj_px = @as(f32, @floatFromInt(size[1])) / (2 * @tan(fov_y / 2)),
            .threshold_px = 1,
            .near = near,
        } };
    }
};

pub const clear_color: [4]f64 = .{ 0.05, 0.05, 0.08, 1 };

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
    draw_pipeline: gpu.RenderPipeline,
    select_pipeline: gpu.ComputePipeline,
    cluster_pipeline: gpu.RenderPipeline,
    /// `cluster_indices`, the index buffer of every cluster draw.
    cluster_indices: gpu.Buffer,
    depth: gpu.Texture,
    /// The surface size `depth` was made for.
    depth_size: [2]u32,
    meshes: std.ArrayList(GpuMesh) = .empty,
    sets: std.ArrayList(Set) = .empty,
    /// Side in texels of every layer of the material texture arrays, a power of two; read when they are next built.
    /// shortcut: one size for every material texture, so larger ones lose their finest levels and smaller ones
    /// are scaled up; bucket the arrays by size when a material needs more.
    texture_size: u32 = 1024,
    /// Trilinear, repeating, anisotropic: for every material texture.
    sampler: gpu.Sampler,
    /// Every baked mesh's materials and textures; null until the first baked mesh.
    materials: ?Materials = null,

    const Materials = struct {
        /// `baked.Material`s, each mesh's from its `material_base`, with texture indices turned into layers.
        buffer: gpu.Buffer,
        /// One per entry of `kinds`.
        arrays: [kinds.len]gpu.Texture,
    };

    const GpuMesh = struct {
        vertices: gpu.Buffer,
        indices: gpu.Buffer,
        /// Indices per drawn instance.
        index_count: u32,
        bounds: math.Vec4,
        /// Baked meshes only.
        clusters: ?gpu.Buffer = null,
        cluster_count: u32 = 0,
        material_base: u32 = 0,
        /// Copies of the baked mesh's materials, textures and texture data, to build the arrays again; the
        /// other slices are empty.
        source: baked.Mesh = .{ .bounds = @splat(0), .vertices = &.{}, .indices = &.{}, .clusters = &.{}, .materials = &.{}, .textures = &.{}, .texture_data = &.{} },
    };

    pub const Set = struct {
        mesh: MeshId,
        count: u32,
        /// Pairs the draw list holds; 0 for a plain mesh.
        capacity: u32,
        camera: gpu.Buffer,
        instances: gpu.Buffer,
        /// Visible instance indices for a plain mesh; the draw list of pairs for a baked one.
        list: gpu.Buffer,
        /// One `shared.DrawArgs`, or `shared.ClusterArgs` for a baked mesh; readable with `Frame.readBuffer`.
        args: gpu.Buffer,
        cull_group: gpu.BindGroup,
        draw_group: gpu.BindGroup,
    };

    pub fn init(device: *gpu.Device) !Renderer {
        const cull_module = try device.createShaderModule(@embedFile("shaders/cull"));
        const mesh_module = try device.createShaderModule(@embedFile("shaders/mesh"));
        const select_module = try device.createShaderModule(@embedFile("shaders/select"));
        const cluster_module = try device.createShaderModule(@embedFile("shaders/cluster"));
        const size = device.size();
        const indices = try device.createBuffer(.{ .size = @sizeOf(@TypeOf(cluster_indices)), .usage = .{ .index = true, .copy_dst = true } });
        device.writeBuffer(indices, 0, std.mem.asBytes(&cluster_indices));
        return .{
            .device = device,
            .cull_pipeline = try device.createComputePipeline(.{
                .module = cull_module,
                .entry = "cs_main",
                .workgroup_size = workgroup_size,
                .bindings = &.{ .uniform, .storage, .storage, .storage },
            }),
            .draw_pipeline = try device.createRenderPipeline(.{
                .module = mesh_module,
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .vertex = .{ .stride = @sizeOf(Vertex), .attributes = &.{
                    .{ .format = .float32x3, .offset = @offsetOf(Vertex, "position"), .location = 0 },
                    .{ .format = .float32x3, .offset = @offsetOf(Vertex, "normal"), .location = 1 },
                } },
                .color_format = device.colorFormat(),
                // Reversed depth: near is 1, so nearer means greater.
                .depth = .{ .compare = .greater, .write = true },
                .cull_mode = .back,
                .bindings = &.{ .uniform, .storage, .storage },
            }),
            .select_pipeline = try device.createComputePipeline(.{
                .module = select_module,
                .entry = "cs_main",
                .workgroup_size = workgroup_size,
                .bindings = &.{ .uniform, .storage, .storage, .storage, .storage },
            }),
            .cluster_pipeline = try device.createRenderPipeline(.{
                .module = cluster_module,
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                // No attributes: the shader pulls vertices from storage. WebGPU still wants a buffer in slot 0.
                .vertex = .{ .stride = @sizeOf(baked.Vertex), .attributes = &.{} },
                .color_format = device.colorFormat(),
                .depth = .{ .compare = .greater, .write = true },
                // shortcut: no back-face culling, so one-sided materials draw back faces they could skip; cull
                // them in part 2, when the visibility buffer splits draws, or with milestone 4's cone test.
                .cull_mode = .none,
                .bindings = &.{ .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .sampler },
            }),
            .cluster_indices = indices,
            .sampler = try device.createSampler(.{ .max_anisotropy = 8 }),
            .depth = try createDepth(device, size),
            .depth_size = size,
        };
    }

    /// GPU objects belong to the device and go with `Device.deinit`.
    pub fn deinit(self: *Renderer, allocator: std.mem.Allocator) void {
        for (self.meshes.items) |m| {
            // Allocated aligned by `dupe`.
            allocator.free(@as([]const baked.Material, @alignCast(m.source.materials)));
            allocator.free(@as([]const baked.Texture, @alignCast(m.source.textures)));
            allocator.free(m.source.texture_data);
        }
        self.meshes.deinit(allocator);
        self.sets.deinit(allocator);
    }

    pub fn addMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: Mesh) !MeshId {
        const vertices = try self.upload(std.mem.sliceAsBytes(mesh.vertices), .{ .vertex = true, .copy_dst = true });
        const indices = try self.upload(std.mem.sliceAsBytes(mesh.indices), .{ .index = true, .copy_dst = true });
        try self.meshes.append(allocator, .{ .vertices = vertices, .indices = indices, .index_count = @intCast(mesh.indices.len), .bounds = mesh.bounds });
        return @intCast(self.meshes.items.len - 1);
    }

    /// Copies a baked mesh's vertices, indices and clusters to the GPU, and builds the material buffer and
    /// texture arrays again with its materials and textures added. `mesh` may be freed afterwards.
    pub fn addBakedMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: baked.Mesh) !MeshId {
        if (unsupportedTexture(mesh) != null) return error.TextureNotSquarePowerOfTwo;
        const materials = try dupe(allocator, baked.Material, mesh.materials);
        errdefer allocator.free(materials);
        const textures = try dupe(allocator, baked.Texture, mesh.textures);
        errdefer allocator.free(textures);
        const texture_data = try dupe(allocator, u8, mesh.texture_data);
        errdefer allocator.free(texture_data);
        var material_base: u32 = 0;
        for (self.meshes.items) |m| material_base += @intCast(m.source.materials.len);
        // Also a vertex buffer, for the slot 0 the cluster pipeline declares.
        const vertices = try self.upload(std.mem.sliceAsBytes(mesh.vertices), .{ .vertex = true, .storage = true, .copy_dst = true });
        const indices = try self.upload(std.mem.sliceAsBytes(mesh.indices), .{ .storage = true, .copy_dst = true });
        const clusters = try self.upload(std.mem.sliceAsBytes(mesh.clusters), .{ .storage = true, .copy_dst = true });
        try self.meshes.append(allocator, .{
            .vertices = vertices,
            .indices = indices,
            .index_count = cluster_indices.len,
            .bounds = mesh.bounds,
            .clusters = clusters,
            .cluster_count = @intCast(mesh.clusters.len),
            .material_base = material_base,
            .source = .{ .bounds = mesh.bounds, .vertices = &.{}, .indices = &.{}, .clusters = &.{}, .materials = materials, .textures = textures, .texture_data = texture_data },
        });
        errdefer _ = self.meshes.pop();
        // shortcut: each baked mesh builds every array again, so n meshes upload O(n^2) layers; build once
        // before the next frame instead when games add many meshes.
        try self.buildMaterials(allocator);
        return @intCast(self.meshes.items.len - 1);
    }

    /// Builds the material buffer and the texture arrays from every baked mesh, replacing the old ones,
    /// and points every baked set's bind group at them.
    fn buildMaterials(self: *Renderer, allocator: std.mem.Allocator) !void {
        const d = self.device;
        const size = self.texture_size;
        if (!std.math.isPowerOfTwo(size)) return error.InvalidTextureSize;
        const levels = baked.mipCount(size, size);
        var materials: std.ArrayList(baked.Material) = .empty;
        defer materials.deinit(allocator);
        for (self.meshes.items) |m| for (m.source.materials) |material| try materials.append(allocator, material);
        if (materials.items.len == 0) try materials.append(allocator, .{}); // no empty buffers
        const scratch = try allocator.alloc([4]u8, size * size);
        defer allocator.free(scratch);

        var arrays: [kinds.len]gpu.Texture = undefined;
        inline for (kinds, &arrays) |kind, *array| {
            const field = kind[0];
            // Layer 0 is the default; then each mesh's textures of this kind, in order, each once.
            var layers: u32 = 1;
            for (self.meshes.items) |m| for (0..m.source.textures.len) |t| {
                var used = false;
                for (m.source.materials, materials.items[m.material_base..][0..m.source.materials.len]) |source, *gpu_material| {
                    if (@field(source, field) != t) continue;
                    @field(gpu_material, field) = layers;
                    used = true;
                }
                layers += @intFromBool(used);
            };
            for (materials.items) |*m| if (@field(m, field) == baked.no_texture) {
                @field(m, field) = 0;
            };
            array.* = try d.createTexture(.{ .width = size, .height = size, .dimension = .@"2d_array", .layers = layers, .mip_levels = levels, .format = kind[1], .usage = .{ .sampled = true, .copy_dst = true } });
            @memset(scratch, kind[2]);
            for (0..levels) |level| d.writeTexture(array.*, @intCast(level), 0, std.mem.sliceAsBytes(scratch[0 .. (size >> @intCast(level)) * (size >> @intCast(level))]));
            var layer: u32 = 1;
            for (self.meshes.items) |m| for (m.source.textures, 0..) |t, i| {
                for (m.source.materials) |source| {
                    if (@field(source, field) == i) break;
                } else continue;
                const texture: u32 = @intCast(i);
                for (0..levels) |level| {
                    const side = size >> @intCast(level);
                    if (side <= t.width) {
                        // Square with a power-of-two side, so this baked level is exactly `side` wide.
                        d.writeTexture(array.*, @intCast(level), layer, m.source.textureLevel(texture, std.math.log2_int(u32, t.width / side)));
                    } else {
                        upscale(m.source.textureLevel(texture, 0), t.width, scratch[0 .. side * side], side);
                        d.writeTexture(array.*, @intCast(level), layer, std.mem.sliceAsBytes(scratch[0 .. side * side]));
                    }
                }
                layer += 1;
            };
        }
        // The old buffer stays until the device goes: the GPU interface frees only textures one by one.
        const buffer = try self.upload(std.mem.sliceAsBytes(materials.items), .{ .storage = true, .copy_dst = true });
        if (self.materials) |old| for (old.arrays) |a| d.destroyTexture(a);
        self.materials = .{ .buffer = buffer, .arrays = arrays };
        for (self.sets.items) |*set| if (self.meshes.items[set.mesh].clusters != null) {
            set.draw_group = try self.clusterGroup(set.*);
        };
    }

    fn clusterGroup(self: *Renderer, set: Set) !gpu.BindGroup {
        const m = self.meshes.items[set.mesh];
        const t = self.materials.?;
        return self.device.createBindGroup(self.cluster_pipeline, &.{
            .{ .buffer = set.camera },   .{ .buffer = set.instances }, .{ .buffer = m.clusters.? },  .{ .buffer = set.list },
            .{ .buffer = m.indices },    .{ .buffer = m.vertices },    .{ .buffer = t.buffer },      .{ .texture = t.arrays[0] },
            .{ .texture = t.arrays[1] }, .{ .texture = t.arrays[2] },  .{ .sampler = self.sampler },
        });
    }

    /// Copies `instances` to the GPU as one set drawn with `mesh`.
    pub fn addInstances(self: *Renderer, allocator: std.mem.Allocator, mesh: MeshId, instances: []const Instance) !SetId {
        if (instances.len == 0) return error.NoInstances;
        const d = self.device;
        const m = self.meshes.items[mesh];
        const camera = try d.createBuffer(.{ .size = @sizeOf(shared.Camera), .usage = .{ .uniform = true, .copy_dst = true } });
        const stored = try self.upload(std.mem.sliceAsBytes(instances), .{ .storage = true, .copy_dst = true });
        // Visible instance indices for a plain mesh; the draw list of pairs for a baked one.
        const list = try d.createBuffer(.{ .size = if (m.clusters == null) 4 * instances.len else @sizeOf(shared.Pair) * pair_capacity, .usage = .{ .storage = true } });
        const args = try d.createBuffer(.{
            .size = if (m.clusters == null) @sizeOf(shared.DrawArgs) else @sizeOf(shared.ClusterArgs),
            .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true },
        });
        var set: Set = .{
            .mesh = mesh,
            .count = @intCast(instances.len),
            .capacity = if (m.clusters == null) 0 else pair_capacity,
            .camera = camera,
            .instances = stored,
            .list = list,
            .args = args,
            .cull_group = if (m.clusters) |clusters|
                try d.createBindGroup(self.select_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = clusters }, .{ .buffer = list }, .{ .buffer = args } })
            else
                try d.createBindGroup(self.cull_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list }, .{ .buffer = args } }),
            .draw_group = undefined,
        };
        set.draw_group = if (m.clusters == null)
            try d.createBindGroup(self.draw_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list } })
        else
            try self.clusterGroup(set);
        try self.sets.append(allocator, set);
        return @intCast(self.sets.items.len - 1);
    }

    /// Culls, selects and draws every set into `frame`, first rebuilding the depth texture if the surface changed size.
    pub fn render(self: *Renderer, frame: *gpu.Frame, view: View) !void {
        const size = self.device.size();
        if (!std.meta.eql(size, self.depth_size)) {
            self.device.destroyTexture(self.depth);
            self.depth = try createDepth(self.device, size);
            self.depth_size = size;
        }
        for (self.sets.items) |set| {
            const mesh = self.meshes.items[set.mesh];
            const v = view.lod;
            const camera: shared.Camera = .{
                .view_proj = @bitCast(view.view_proj),
                .planes = @bitCast(v.planes),
                .bounds = mesh.bounds,
                .eye = .{ v.eye[0], v.eye[1], v.eye[2], 0 },
                .proj_px = v.proj_px,
                .threshold_px = v.threshold_px,
                .near = v.near,
                .instance_total = set.count,
                .cluster_count = mesh.cluster_count,
                .capacity = set.capacity,
                .material_base = mesh.material_base,
            };
            self.device.writeBuffer(set.camera, 0, std.mem.asBytes(&camera));
            const draw: shared.DrawArgs = .{ .index_count = mesh.index_count, .instance_count = 0 };
            if (mesh.clusters == null)
                self.device.writeBuffer(set.args, 0, std.mem.asBytes(&draw))
            else
                self.device.writeBuffer(set.args, 0, std.mem.asBytes(&shared.ClusterArgs{ .draw = draw }));
        }

        var compute = frame.beginComputePass();
        for (self.sets.items) |set| {
            compute.setPipeline(if (self.meshes.items[set.mesh].clusters == null) self.cull_pipeline else self.select_pipeline);
            compute.setBindGroup(set.cull_group);
            compute.dispatch(std.math.divCeil(u32, set.count, workgroup_size) catch unreachable);
        }
        compute.end();

        var pass = frame.beginRenderPass(.{ .clear_color = clear_color, .depth = self.depth, .clear_depth = 0 });
        for (self.sets.items) |set| {
            const mesh = self.meshes.items[set.mesh];
            pass.setPipeline(if (mesh.clusters == null) self.draw_pipeline else self.cluster_pipeline);
            pass.setBindGroup(set.draw_group);
            pass.setVertexBuffer(mesh.vertices);
            pass.setIndexBuffer(if (mesh.clusters == null) mesh.indices else self.cluster_indices);
            pass.drawIndexedIndirect(set.args, 0);
        }
        pass.end();
    }

    fn createDepth(device: *gpu.Device, size: [2]u32) !gpu.Texture {
        return device.createTexture(.{ .width = size[0], .height = size[1], .format = .depth32_float, .usage = .{ .render_target = true } });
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

    fn upload(self: *Renderer, bytes: []const u8, usage: gpu.BufferUsage) !gpu.Buffer {
        const buffer = try self.device.createBuffer(.{ .size = bytes.len, .usage = usage });
        self.device.writeBuffer(buffer, 0, bytes);
        return buffer;
    }
};
