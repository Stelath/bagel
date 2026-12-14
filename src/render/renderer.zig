//! Culling and drawing, written once on the GPU interface. Each instance set gets one culling
//! dispatch, which appends its visible instances and counts them straight into the instance
//! count of its indirect draw arguments, and one indexed indirect draw. The count never returns
//! to the CPU.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");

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

/// Must match [numthreads] in shaders/cull.slang.
const workgroup_size = 64;

pub const clear_color: [4]f64 = .{ 0.05, 0.05, 0.08, 1 };

pub const Renderer = struct {
    device: *gpu.Device,
    cull_pipeline: gpu.ComputePipeline,
    draw_pipeline: gpu.RenderPipeline,
    depth: gpu.Texture,
    meshes: std.ArrayList(GpuMesh) = .empty,
    sets: std.ArrayList(Set) = .empty,

    const GpuMesh = struct {
        vertices: gpu.Buffer,
        indices: gpu.Buffer,
        index_count: u32,
        bounds: math.Vec4,
    };

    pub const Set = struct {
        mesh: MeshId,
        count: u32,
        camera: gpu.Buffer,
        /// One `shared.DrawArgs`; readable with `Frame.readBuffer`.
        args: gpu.Buffer,
        cull_group: gpu.BindGroup,
        draw_group: gpu.BindGroup,
    };

    pub fn init(device: *gpu.Device) !Renderer {
        const cull_module = try device.createShaderModule(@embedFile("shaders/cull"));
        const mesh_module = try device.createShaderModule(@embedFile("shaders/mesh"));
        const size = device.size();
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
            .depth = try device.createDepthTexture(size[0], size[1]),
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

    /// Copies `instances` to the GPU as one set drawn with `mesh`.
    pub fn addInstances(self: *Renderer, allocator: std.mem.Allocator, mesh: MeshId, instances: []const Instance) !SetId {
        if (instances.len == 0) return error.NoInstances;
        const d = self.device;
        const camera = try d.createBuffer(.{ .size = @sizeOf(shared.Camera), .usage = .{ .uniform = true, .copy_dst = true } });
        const stored = try self.upload(std.mem.sliceAsBytes(instances), .{ .storage = true, .copy_dst = true });
        const visible = try d.createBuffer(.{ .size = 4 * instances.len, .usage = .{ .storage = true } });
        const args = try d.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } });
        try self.sets.append(allocator, .{
            .mesh = mesh,
            .count = @intCast(instances.len),
            .camera = camera,
            .args = args,
            .cull_group = try d.createBindGroup(self.cull_pipeline, &.{ camera, stored, visible, args }),
            .draw_group = try d.createBindGroup(self.draw_pipeline, &.{ camera, stored, visible }),
        });
        return @intCast(self.sets.items.len - 1);
    }

    /// Culls and draws every set into `frame`. With `cull` false every instance is drawn.
    pub fn render(self: *Renderer, frame: *gpu.Frame, view_proj: math.Mat4, cull: bool) void {
        // A plane of (0, 0, 0, 1) keeps everything, so culling off runs the same passes.
        const planes: [6]math.Vec4 = if (cull) math.frustumPlanes(view_proj) else @splat(.{ 0, 0, 0, 1 });
        for (self.sets.items) |set| {
            const mesh = self.meshes.items[set.mesh];
            const camera: shared.Camera = .{
                .view_proj = @bitCast(view_proj),
                .planes = @bitCast(planes),
                .bounds = mesh.bounds,
                .instance_total = set.count,
            };
            self.device.writeBuffer(set.camera, 0, std.mem.asBytes(&camera));
            const args: shared.DrawArgs = .{ .index_count = mesh.index_count, .instance_count = 0 };
            self.device.writeBuffer(set.args, 0, std.mem.asBytes(&args));
        }

        var compute = frame.beginComputePass();
        compute.setPipeline(self.cull_pipeline);
        for (self.sets.items) |set| {
            compute.setBindGroup(set.cull_group);
            compute.dispatch(std.math.divCeil(u32, set.count, workgroup_size) catch unreachable);
        }
        compute.end();

        var pass = frame.beginRenderPass(.{ .clear_color = clear_color, .depth = self.depth, .clear_depth = 0 });
        pass.setPipeline(self.draw_pipeline);
        for (self.sets.items) |set| {
            const mesh = self.meshes.items[set.mesh];
            pass.setBindGroup(set.draw_group);
            pass.setVertexBuffer(mesh.vertices);
            pass.setIndexBuffer(mesh.indices);
            pass.drawIndexedIndirect(set.args, 0);
        }
        pass.end();
    }

    fn upload(self: *Renderer, bytes: []const u8, usage: gpu.BufferUsage) !gpu.Buffer {
        const buffer = try self.device.createBuffer(.{ .size = bytes.len, .usage = usage });
        self.device.writeBuffer(buffer, 0, bytes);
        return buffer;
    }
};
