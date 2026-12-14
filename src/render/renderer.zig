//! Culling, clustered LOD selection and drawing, written once on the GPU interface. Each instance set
//! gets one compute dispatch and one indexed indirect draw. For a plain mesh the dispatch appends the
//! visible instances; for a baked mesh it appends (instance, cluster) pairs, each drawn as one instance
//! of a cluster. Either way it counts them straight into the instance count of the indirect draw
//! arguments, so the count never returns to the CPU.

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

    const GpuMesh = struct {
        vertices: gpu.Buffer,
        indices: gpu.Buffer,
        /// Indices per drawn instance.
        index_count: u32,
        bounds: math.Vec4,
        /// Baked meshes only.
        clusters: ?gpu.Buffer = null,
        cluster_count: u32 = 0,
    };

    pub const Set = struct {
        mesh: MeshId,
        count: u32,
        /// Pairs the draw list holds; 0 for a plain mesh.
        capacity: u32,
        camera: gpu.Buffer,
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
                // shortcut: every baked mesh is drawn two-sided, make it per material at milestone 5
                .cull_mode = .none,
                .bindings = &.{ .uniform, .storage, .storage, .storage, .storage, .storage },
            }),
            .cluster_indices = indices,
            .depth = try createDepth(device, size),
            .depth_size = size,
        };
    }

    /// GPU objects belong to the device and go with `Device.deinit`.
    pub fn deinit(self: *Renderer, allocator: std.mem.Allocator) void {
        self.meshes.deinit(allocator);
        self.sets.deinit(allocator);
    }

    pub fn addMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: Mesh) !MeshId {
        const vertices = try self.upload(std.mem.sliceAsBytes(mesh.vertices), .{ .vertex = true, .copy_dst = true });
        const indices = try self.upload(std.mem.sliceAsBytes(mesh.indices), .{ .index = true, .copy_dst = true });
        try self.meshes.append(allocator, .{ .vertices = vertices, .indices = indices, .index_count = @intCast(mesh.indices.len), .bounds = mesh.bounds });
        return @intCast(self.meshes.items.len - 1);
    }

    /// Copies a baked mesh's vertices, indices and clusters to the GPU.
    pub fn addBakedMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: baked.Mesh) !MeshId {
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
        });
        return @intCast(self.meshes.items.len - 1);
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
        try self.sets.append(allocator, .{
            .mesh = mesh,
            .count = @intCast(instances.len),
            .capacity = if (m.clusters == null) 0 else pair_capacity,
            .camera = camera,
            .args = args,
            .cull_group = if (m.clusters) |clusters|
                try d.createBindGroup(self.select_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = clusters }, .{ .buffer = list }, .{ .buffer = args } })
            else
                try d.createBindGroup(self.cull_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list }, .{ .buffer = args } }),
            .draw_group = if (m.clusters) |clusters|
                try d.createBindGroup(self.cluster_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = clusters }, .{ .buffer = list }, .{ .buffer = m.indices }, .{ .buffer = m.vertices } })
            else
                try d.createBindGroup(self.draw_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list } }),
        });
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

    fn upload(self: *Renderer, bytes: []const u8, usage: gpu.BufferUsage) !gpu.Buffer {
        const buffer = try self.device.createBuffer(.{ .size = bytes.len, .usage = usage });
        self.device.writeBuffer(buffer, 0, bytes);
        return buffer;
    }
};
