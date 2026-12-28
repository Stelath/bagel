//! WebGPU backend for the browser build. Implements the interface in src/gpu.zig. Every call goes
//! through the thin JavaScript bridge in `web/bagel.js`, which keeps the WebGPU objects in a
//! handle table; all decisions are made here.

const std = @import("std");
const gpu = @import("../../gpu.zig");

const Handle = u32;

const wgpu = struct {
    extern "webgpu" fn device() Handle;
    extern "webgpu" fn destroyDevice(device: Handle) void;
    extern "webgpu" fn hasFeature(device: Handle, name: [*]const u8, name_len: usize) bool;
    extern "webgpu" fn createQuerySet(device: Handle, count: u32) Handle;
    extern "webgpu" fn canvasWidth() u32;
    extern "webgpu" fn canvasHeight() u32;
    extern "webgpu" fn configureCanvas(device: Handle, format: [*]const u8, format_len: usize, usage: u32) Handle;
    extern "webgpu" fn createBuffer(device: Handle, size: u32, usage: u32) Handle;
    extern "webgpu" fn writeBuffer(device: Handle, buffer: Handle, offset: u32, data: [*]const u8, len: usize) void;
    extern "webgpu" fn createTexture(device: Handle, width: u32, height: u32, layers: u32, volume: bool, mip_levels: u32, format: [*]const u8, format_len: usize, usage: u32) Handle;
    /// `dimension` is a GPUTextureViewDimension, such as "2d-array".
    extern "webgpu" fn createView(texture: Handle, dimension: [*]const u8, dimension_len: usize) Handle;
    /// Writes all of mip level `level` of layer `layer`; `data` is that level's tightly packed 4-byte texels.
    extern "webgpu" fn writeTexture(device: Handle, texture: Handle, level: u32, layer: u32, data: [*]const u8, len: usize) void;
    /// Destroys a texture and drops its handle and its view's.
    extern "webgpu" fn destroyTexture(texture: Handle, view: Handle) void;
    /// `desc` is a GPUSamplerDescriptor as JSON.
    extern "webgpu" fn createSampler(device: Handle, desc: [*]const u8, desc_len: usize) Handle;
    extern "webgpu" fn createShaderModule(device: Handle, code: [*]const u8, code_len: usize) Handle;
    /// `desc` is a GPURenderPipelineDescriptor as JSON, without its two `module` fields.
    extern "webgpu" fn createRenderPipeline(device: Handle, module: Handle, desc: [*]const u8, desc_len: usize) Handle;
    extern "webgpu" fn createComputePipeline(device: Handle, module: Handle, entry: [*]const u8, entry_len: usize) Handle;
    /// `resources` are buffers, texture views and samplers, bound at their index.
    extern "webgpu" fn createBindGroup(device: Handle, pipeline: Handle, resources: [*]const Handle, count: usize) Handle;
    /// Gives the canvas `width` x `height` pixels if it has another size, then returns its next texture.
    extern "webgpu" fn currentTexture(context: Handle, width: u32, height: u32) Handle;
    extern "webgpu" fn createCommandEncoder(device: Handle) Handle;
    /// `query_set` 0 leaves the pass untimed; a negative `begin` writes only the pass's end.
    extern "webgpu" fn beginComputePass(encoder: Handle, query_set: Handle, begin: i32, end: i32) Handle;
    /// Draws into level `level` of layer `layer` of `texture` unless it is 0, and into layer `depth_layer` of the
    /// texture `depth` unless it is 0.
    extern "webgpu" fn beginRenderPass(encoder: Handle, texture: Handle, level: u32, layer: u32, load: bool, r: f64, g: f64, b: f64, a: f64, depth: Handle, depth_layer: u32, depth_load: bool, clear_depth: f32, query_set: Handle, begin: i32, end: i32) Handle;
    extern "webgpu" fn setPipeline(pass: Handle, pipeline: Handle) void;
    extern "webgpu" fn setBindGroup(pass: Handle, index: u32, group: Handle) void;
    extern "webgpu" fn dispatchWorkgroups(pass: Handle, x: u32) void;
    extern "webgpu" fn dispatchWorkgroupsIndirect(pass: Handle, buffer: Handle, offset: u32) void;
    extern "webgpu" fn setVertexBuffer(pass: Handle, slot: u32, buffer: Handle) void;
    extern "webgpu" fn setIndexBuffer(pass: Handle, buffer: Handle, format: [*]const u8, format_len: usize) void;
    extern "webgpu" fn draw(pass: Handle, vertex_count: u32, instance_count: u32) void;
    extern "webgpu" fn drawIndexedIndirect(pass: Handle, buffer: Handle, offset: u32) void;
    extern "webgpu" fn end(pass: Handle) void;
    extern "webgpu" fn copyBufferToBuffer(encoder: Handle, src: Handle, src_offset: u32, dst: Handle, size: u32) void;
    extern "webgpu" fn resolveQuerySet(encoder: Handle, query_set: Handle, count: u32, dst: Handle) void;
    extern "webgpu" fn copyTextureToBuffer(encoder: Handle, texture: Handle, buffer: Handle, bytes_per_row: u32, width: u32, height: u32) void;
    /// Finishes `encoder` and submits it.
    extern "webgpu" fn submit(device: Handle, encoder: Handle) void;
    /// Starts mapping `buffer` for reading.
    extern "webgpu" fn mapRead(buffer: Handle) void;
    /// If `buffer` is mapped: copies its first `len` bytes to `dst`, unmaps it and returns true.
    extern "webgpu" fn readMapped(buffer: Handle, dst: [*]u8, len: usize) bool;
    /// Destroys a buffer and drops its handle.
    extern "webgpu" fn destroyBuffer(buffer: Handle) void;
    extern "webgpu" fn release(handle: Handle) void;
};

// GPUBufferUsage and GPUTextureUsage bits.
const buffer_map_read = 0x1;
const buffer_copy_src = 0x4;
const buffer_copy_dst = 0x8;
const buffer_index = 0x10;
const buffer_vertex = 0x20;
const buffer_uniform = 0x40;
const buffer_storage = 0x80;
const buffer_indirect = 0x100;
const buffer_query_resolve = 0x200;
const texture_copy_src = 0x1;
const texture_copy_dst = 0x2;
const texture_binding = 0x4;
const texture_storage = 0x8;
const texture_render_attachment = 0x10;

const max_bindings = 32;

/// texture-to-buffer copies need rows padded to this many bytes.
const row_alignment = 256;

// shortcut: fixed format instead of navigator.gpu.getPreferredCanvasFormat(), costs a copy where rgba8unorm is preferred; query it when that matters.
const color_format: gpu.TextureFormat = .bgra8_unorm;

pub const Buffer = Handle;
/// The texture, the one view of it that shaders use, and what a readback needs.
/// `serial` tells a new texture from one that is gone and had the same handles.
pub const Texture = struct { texture: Handle, view: Handle, width: u32, height: u32, format: gpu.TextureFormat, serial: u32 = 0 };
pub const Sampler = Handle;
pub const ShaderModule = Handle;
pub const RenderPipeline = Handle;
pub const ComputePipeline = Handle;
pub const RayScene = struct {};
pub const BindGroup = Handle;

pub const Device = struct {
    device: Handle,
    context: Handle,
    width: u32,
    height: u32,
    /// The buffer being mapped for the pending readback, or 0.
    staging: Handle = 0,
    staging_len: usize = 0,
    /// Padded bytes per row of a pending texture readback, 0 for a buffer readback.
    staging_row: usize = 0,
    /// Unpadded bytes per row of a pending texture readback.
    staging_tight: usize = 0,
    /// Wasm memory the last readback was copied to.
    result: []u8 = &.{},
    /// Two timestamps, the frame's start and end, resolved to `resolved` and copied to `times`
    /// for mapping; 0 without the `timestamp-query` feature.
    query_set: Handle = 0,
    resolved: Handle = 0,
    times: Handle = 0,
    /// `times` is being mapped, so frames go untimed until `gpuTime` reads it.
    timing: bool = false,
    /// The device has `texture-compression-bc`.
    bc: bool = false,
    textures_made: u32 = 0,

    /// The page has already requested the device; `bagel.js` hands it over.
    pub fn init() !Device {
        const device = wgpu.device();
        if (device == 0) return error.NoWebGpuDevice;
        var self: Device = .{
            .device = device,
            .context = wgpu.configureCanvas(device, formatName(color_format).ptr, formatName(color_format).len, texture_render_attachment | texture_copy_src),
            .width = wgpu.canvasWidth(),
            .height = wgpu.canvasHeight(),
        };
        const feature = "timestamp-query";
        if (wgpu.hasFeature(device, feature, feature.len)) {
            self.query_set = wgpu.createQuerySet(device, 2);
            self.resolved = wgpu.createBuffer(device, 16, buffer_query_resolve | buffer_copy_src);
            self.times = wgpu.createBuffer(device, 16, buffer_map_read | buffer_copy_dst);
        }
        const bc = "texture-compression-bc";
        self.bc = wgpu.hasFeature(device, bc, bc.len);
        return self;
    }

    pub fn deinit(self: *Device) void {
        std.heap.wasm_allocator.free(self.result);
        wgpu.destroyDevice(self.device);
    }

    pub fn size(self: *const Device) [2]u32 {
        return .{ self.width, self.height };
    }

    /// The canvas takes the size in `beginFrame`, so a frame already begun keeps its texture.
    pub fn resize(self: *Device, width: u32, height: u32) void {
        self.width = width;
        self.height = height;
    }

    pub fn colorFormat(self: *const Device) gpu.TextureFormat {
        _ = self;
        return color_format;
    }

    pub fn supports(self: *const Device, format: gpu.TextureFormat) bool {
        return !gpu.compressed(format) or self.bc;
    }

    pub fn supportsRays(_: *const Device) bool {
        return false;
    }

    pub fn createRayScene(_: *Device, _: []const gpu.RayMesh, _: u32) !RayScene {
        return error.Unsupported;
    }

    pub fn supportsMeshShaders(self: *const Device) bool {
        _ = self;
        return false;
    }

    pub fn createBuffer(self: *Device, desc: gpu.BufferDesc) !Buffer {
        const u = desc.usage;
        var usage: u32 = 0;
        if (u.vertex) usage |= buffer_vertex;
        if (u.index) usage |= buffer_index;
        if (u.uniform) usage |= buffer_uniform;
        if (u.storage) usage |= buffer_storage;
        if (u.indirect) usage |= buffer_indirect;
        if (u.copy_src) usage |= buffer_copy_src;
        if (u.copy_dst) usage |= buffer_copy_dst;
        return wgpu.createBuffer(self.device, @intCast(desc.size), usage);
    }

    pub fn writeBuffer(self: *Device, buffer: Buffer, offset: u64, data: []const u8) void {
        wgpu.writeBuffer(self.device, buffer, @intCast(offset), data.ptr, data.len);
    }

    pub fn createTexture(self: *Device, desc: gpu.TextureDesc) !Texture {
        const volume = desc.dimension == .@"3d";
        if (desc.dimension == .@"2d" and desc.layers != 1 or volume and desc.usage.render_target) return error.InvalidTexture;
        var usage: u32 = 0;
        if (desc.usage.sampled) usage |= texture_binding;
        if (desc.usage.storage) usage |= texture_storage;
        if (desc.usage.render_target) usage |= texture_render_attachment;
        if (desc.usage.copy_dst) usage |= texture_copy_dst;
        if (desc.usage.copy_src) usage |= texture_copy_src;
        const name = formatName(desc.format);
        self.textures_made +%= 1;
        const texture = wgpu.createTexture(self.device, desc.width, desc.height, desc.layers, volume, desc.mip_levels, name.ptr, name.len, usage);
        // An array needs a "2d-array" view even with one layer, or it binds as a Texture2D.
        const dimension = switch (desc.dimension) {
            .@"2d" => "2d",
            .@"2d_array" => "2d-array",
            .@"3d" => "3d",
        };
        return .{ .texture = texture, .view = wgpu.createView(texture, dimension.ptr, dimension.len), .width = desc.width, .height = desc.height, .format = desc.format, .serial = self.textures_made };
    }

    pub fn writeTexture(self: *Device, texture: Texture, level: u32, layer: u32, data: []const u8) void {
        wgpu.writeTexture(self.device, texture.texture, level, layer, data.ptr, data.len);
    }

    /// As `destroyTexture`.
    pub fn destroyBuffer(self: *Device, buffer: Buffer) void {
        _ = self;
        wgpu.destroyBuffer(buffer);
    }

    /// WebGPU keeps a destroyed texture until the work already submitted with it is done.
    pub fn destroyTexture(self: *Device, texture: Texture) void {
        _ = self;
        wgpu.destroyTexture(texture.texture, texture.view);
    }

    // shortcut: the browser keeps it all until the page closes; free it when a web game changes scenes.
    pub fn mark(_: *Device) usize {
        return 0;
    }

    pub fn freeSince(_: *Device, _: usize) void {}

    pub fn createSampler(self: *Device, desc: gpu.SamplerDesc) !Sampler {
        const address = switch (desc.address_mode) {
            .repeat => "repeat",
            .mirror_repeat => "mirror-repeat",
            .clamp_to_edge => "clamp-to-edge",
        };
        const json = .{
            .magFilter = desc.mag_filter,
            .minFilter = desc.min_filter,
            .mipmapFilter = desc.mip_filter,
            .addressModeU = address,
            .addressModeV = address,
            .addressModeW = address,
            .maxAnisotropy = desc.max_anisotropy,
            .compare = if (desc.compare) |c| compareName(c) else null,
        };
        var buf: [256]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "{f}", .{std.json.fmt(json, .{ .emit_null_optional_fields = false })});
        return wgpu.createSampler(self.device, text.ptr, text.len);
    }

    /// `code` is WGSL. Compile errors arrive asynchronously as WebGPU errors, which the page records.
    pub fn createShaderModule(self: *Device, code: []const u8) !ShaderModule {
        return wgpu.createShaderModule(self.device, code.ptr, code.len);
    }

    pub fn createRenderPipeline(self: *Device, desc: gpu.RenderPipelineDesc) !RenderPipeline {
        const Attribute = struct { format: gpu.VertexFormat, offset: u32, shaderLocation: u32 };
        const VertexBuffer = struct { arrayStride: u32, attributes: []const Attribute };
        var attributes: [8]Attribute = undefined;
        var buffers: [1]VertexBuffer = undefined;
        var buffer_count: usize = 0;
        if (desc.vertex) |vertex| {
            if (vertex.attributes.len > attributes.len) return error.TooManyVertexAttributes;
            for (vertex.attributes, attributes[0..vertex.attributes.len]) |a, *out|
                out.* = .{ .format = a.format, .offset = a.offset, .shaderLocation = a.location };
            buffers[0] = .{ .arrayStride = vertex.stride, .attributes = attributes[0..vertex.attributes.len] };
            buffer_count = 1;
        }
        const DepthStencil = struct { format: []const u8, depthWriteEnabled: bool, depthCompare: []const u8, depthBias: i32, depthBiasSlopeScale: f32 };
        const depth: ?DepthStencil = if (desc.depth) |d| .{ .format = formatName(d.format), .depthWriteEnabled = d.write, .depthCompare = compareName(d.compare), .depthBias = d.bias, .depthBiasSlopeScale = d.slope_bias } else null;
        const Component = struct { operation: []const u8 = "add", srcFactor: []const u8, dstFactor: []const u8 };
        const Blend = struct { color: Component, alpha: Component };
        var targets: [1]struct { format: []const u8, blend: ?Blend } = undefined;
        if (desc.color_format) |f| targets[0] = .{ .format = formatName(f), .blend = switch (desc.blend) {
            .none => null,
            .over => .{
                .color = .{ .srcFactor = "src-alpha", .dstFactor = "one-minus-src-alpha" },
                .alpha = .{ .srcFactor = "zero", .dstFactor = "one" },
            },
            .add => .{
                .color = .{ .srcFactor = "one", .dstFactor = "one" },
                .alpha = .{ .operation = "max", .srcFactor = "one", .dstFactor = "one" },
            },
        } };
        // Bindings come from the shader through the "auto" layout, so `desc.bindings` is not needed here.
        const json = .{
            .layout = "auto",
            .vertex = .{ .entryPoint = desc.vertex_entry, .buffers = buffers[0..buffer_count] },
            .fragment = .{ .entryPoint = desc.fragment_entry, .targets = targets[0..@intFromBool(desc.color_format != null)] },
            .primitive = .{ .topology = "triangle-list", .frontFace = "ccw", .cullMode = desc.cull_mode },
            .depthStencil = depth,
        };
        var buf: [2048]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "{f}", .{std.json.fmt(json, .{ .emit_null_optional_fields = false })});
        return wgpu.createRenderPipeline(self.device, desc.module, text.ptr, text.len);
    }

    pub fn createMeshPipeline(self: *Device, desc: gpu.MeshPipelineDesc) !RenderPipeline {
        _ = .{ self, desc };
        return error.Unsupported;
    }

    pub fn createComputePipeline(self: *Device, desc: gpu.ComputePipelineDesc) !ComputePipeline {
        return wgpu.createComputePipeline(self.device, desc.module, desc.entry.ptr, desc.entry.len);
    }

    /// Uses the layout WebGPU derived from the pipeline's shader.
    pub fn createBindGroup(self: *Device, pipeline: anytype, resources: []const gpu.Resource) !BindGroup {
        var handles: [max_bindings]Handle = undefined;
        if (resources.len > handles.len) return error.TooManyBindings;
        for (resources, handles[0..resources.len]) |r, *h| h.* = switch (r) {
            .buffer => |b| b,
            .texture => |t| t.view,
            .sampler => |s| s,
            .rays => unreachable, // no scene of them can be made
        };
        return wgpu.createBindGroup(self.device, pipeline, &handles, resources.len);
    }

    /// The browser paces frames itself, so there is nothing to wait for.
    pub fn beginFrame(self: *Device) !?Frame {
        return .{
            .device = self,
            .encoder = wgpu.createCommandEncoder(self.device),
            .texture = wgpu.currentTexture(self.context, self.width, self.height),
            .width = self.width,
            .height = self.height,
            .query_set = if (self.timing) 0 else self.query_set,
        };
    }

    pub fn readback(self: *Device) ?[]const u8 {
        if (self.staging == 0) return null;
        if (self.result.len < self.staging_len)
            self.result = std.heap.wasm_allocator.realloc(self.result, self.staging_len) catch @panic("readback: out of memory");
        if (!wgpu.readMapped(self.staging, self.result.ptr, self.staging_len)) return null;
        wgpu.destroyBuffer(self.staging);
        self.staging = 0;
        if (self.staging_row == 0) return self.result[0..self.staging_len];
        // Strip the row padding in place; each tight row starts at or before its padded source.
        const row = self.staging_tight;
        const height = self.staging_len / self.staging_row;
        for (0..height) |y| std.mem.copyForwards(u8, self.result[y * row ..][0..row], self.result[y * self.staging_row ..][0..row]);
        return self.result[0 .. row * height];
    }

    /// shortcut: passes are not timed one by one; give each pass its own timestamp writes when a browser breakdown
    /// is wanted.
    pub fn timePasses(self: *Device, on: bool) void {
        _ = .{ self, on };
    }

    pub const pass_lag = 0;

    pub fn passTimes(self: *Device) ?[]const f64 {
        _ = self;
        return null;
    }

    pub fn gpuTime(self: *Device) ?f64 {
        var ns: [2]u64 = undefined;
        if (!self.timing or !wgpu.readMapped(self.times, @ptrCast(&ns), @sizeOf(@TypeOf(ns)))) return null;
        self.timing = false;
        return @as(f64, @floatFromInt(ns[1] -| ns[0])) / std.time.ns_per_s;
    }
};

pub const Frame = struct {
    device: *Device,
    encoder: Handle,
    texture: Handle,
    /// The size of `texture`, which a `resize` during the frame does not change.
    width: u32,
    height: u32,
    read: union(enum) { none, pixels, texture: Texture, buffer: struct { buffer: Buffer, offset: u32, size: u32 } } = .none,
    /// The device's query set if this frame is timed, else 0.
    query_set: Handle,
    passes: u32 = 0,

    pub fn buildRayScene(_: *Frame, _: RayScene, _: []const gpu.RayInstance) void {}

    pub fn beginComputePass(self: *Frame) ComputePass {
        return .{ .pass = wgpu.beginComputePass(self.encoder, self.query_set, self.beginIndex(), 1) };
    }

    pub fn beginRenderPass(self: *Frame, desc: gpu.RenderPassDesc) RenderPass {
        const color = desc.color orelse gpu.ColorTarget{};
        const c = color.clear;
        const texture = if (desc.color == null) 0 else if (color.texture) |t| t.texture else self.texture;
        const depth = if (desc.depth) |d| d.texture.texture else 0;
        const d = desc.depth orelse gpu.DepthTarget{ .texture = undefined };
        return .{ .pass = wgpu.beginRenderPass(self.encoder, texture, color.level, color.layer, color.load == .load, c[0], c[1], c[2], c[3], depth, d.layer, d.load == .load, d.clear, self.query_set, self.beginIndex(), 1) };
    }

    /// The first pass writes the frame's start to query 0; every pass writes its end to query 1, so the last one wins.
    fn beginIndex(self: *Frame) i32 {
        self.passes += 1;
        return if (self.passes == 1) 0 else -1;
    }

    pub fn readBuffer(self: *Frame, buffer: Buffer, offset: u64, size: u64) void {
        self.read = .{ .buffer = .{ .buffer = buffer, .offset = @intCast(offset), .size = @intCast(size) } };
    }

    pub fn readPixels(self: *Frame) void {
        self.read = .pixels;
    }

    pub fn readTexture(self: *Frame, texture: Texture) void {
        self.read = .{ .texture = texture };
    }

    pub fn present(self: *Frame) void {
        const d = self.device;
        if (self.read != .none) {
            // A request replaces a pending one; destroying its buffer cancels the mapping.
            if (d.staging != 0) wgpu.destroyBuffer(d.staging);
            switch (self.read) {
                .none => unreachable,
                .buffer => |r| {
                    d.staging_len = r.size;
                    d.staging_row = 0;
                    d.staging = wgpu.createBuffer(d.device, r.size, buffer_map_read | buffer_copy_dst);
                    wgpu.copyBufferToBuffer(self.encoder, r.buffer, r.offset, d.staging, r.size);
                },
                .pixels, .texture => {
                    const t: Texture = if (self.read == .texture) self.read.texture else .{ .texture = self.texture, .view = 0, .width = self.width, .height = self.height, .format = color_format };
                    d.staging_tight = t.width * @as(usize, if (t.format == .rgba16_float) 8 else 4);
                    d.staging_row = std.mem.alignForward(usize, d.staging_tight, row_alignment);
                    d.staging_len = d.staging_row * t.height;
                    d.staging = wgpu.createBuffer(d.device, @intCast(d.staging_len), buffer_map_read | buffer_copy_dst);
                    wgpu.copyTextureToBuffer(self.encoder, t.texture, d.staging, @intCast(d.staging_row), t.width, t.height);
                },
            }
        }
        const timed = self.query_set != 0 and self.passes > 0;
        if (timed) {
            wgpu.resolveQuerySet(self.encoder, self.query_set, 2, d.resolved);
            wgpu.copyBufferToBuffer(self.encoder, d.resolved, 0, d.times, 16);
        }
        wgpu.submit(d.device, self.encoder);
        if (self.read != .none) wgpu.mapRead(d.staging);
        if (timed) {
            wgpu.mapRead(d.times);
            d.timing = true;
        }
        // The browser shows the canvas image when the frame callback returns.
        for ([_]Handle{ self.encoder, self.texture }) |h| wgpu.release(h);
    }
};

pub const ComputePass = struct {
    pass: Handle,

    pub fn setPipeline(self: *ComputePass, pipeline: ComputePipeline) void {
        wgpu.setPipeline(self.pass, pipeline);
    }

    pub fn setBindGroup(self: *ComputePass, group: BindGroup) void {
        wgpu.setBindGroup(self.pass, 0, group);
    }

    pub fn dispatch(self: *ComputePass, groups: u32) void {
        wgpu.dispatchWorkgroups(self.pass, groups);
    }

    pub fn dispatchIndirect(self: *ComputePass, args: Buffer, offset: u64) void {
        wgpu.dispatchWorkgroupsIndirect(self.pass, args, @intCast(offset));
    }

    pub fn end(self: *ComputePass) void {
        wgpu.end(self.pass);
        wgpu.release(self.pass);
    }
};

pub const RenderPass = struct {
    pass: Handle,

    pub fn setPipeline(self: *RenderPass, pipeline: RenderPipeline) void {
        wgpu.setPipeline(self.pass, pipeline);
    }

    pub fn setBindGroup(self: *RenderPass, group: BindGroup) void {
        wgpu.setBindGroup(self.pass, 0, group);
    }

    pub fn setVertexBuffer(self: *RenderPass, buffer: Buffer) void {
        wgpu.setVertexBuffer(self.pass, 0, buffer);
    }

    pub fn setIndexBuffer(self: *RenderPass, buffer: Buffer) void {
        const format = "uint32";
        wgpu.setIndexBuffer(self.pass, buffer, format, format.len);
    }

    pub fn draw(self: *RenderPass, vertex_count: u32, instance_count: u32) void {
        wgpu.draw(self.pass, vertex_count, instance_count);
    }

    pub fn drawIndexedIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        wgpu.drawIndexedIndirect(self.pass, args, @intCast(offset));
    }

    pub fn drawMeshTasksIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        _ = .{ self, args, offset };
        unreachable;
    }

    pub fn end(self: *RenderPass) void {
        wgpu.end(self.pass);
        wgpu.release(self.pass);
    }
};

fn compareName(c: gpu.CompareFunction) []const u8 {
    return switch (c) {
        .greater_equal => "greater-equal",
        .less_equal => "less-equal",
        inline else => |t| @tagName(t),
    };
}

fn formatName(format: gpu.TextureFormat) []const u8 {
    return switch (format) {
        .bgra8_unorm => "bgra8unorm",
        .rgba8_unorm => "rgba8unorm",
        .rgba8_unorm_srgb => "rgba8unorm-srgb",
        .rgba16_float => "rgba16float",
        .rg16_float => "rg16float",
        .r32_float => "r32float",
        .r32_uint => "r32uint",
        .r16_uint => "r16uint",
        .depth32_float => "depth32float",
        .bc7_rgba_unorm => "bc7-rgba-unorm",
        .bc7_rgba_unorm_srgb => "bc7-rgba-unorm-srgb",
        .bc5_rg_unorm => "bc5-rg-unorm",
    };
}
