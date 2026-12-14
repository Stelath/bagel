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
    extern "webgpu" fn createTexture(device: Handle, width: u32, height: u32, format: [*]const u8, format_len: usize, usage: u32) Handle;
    extern "webgpu" fn createView(texture: Handle) Handle;
    extern "webgpu" fn createShaderModule(device: Handle, code: [*]const u8, code_len: usize) Handle;
    /// `desc` is a GPURenderPipelineDescriptor as JSON, without its two `module` fields.
    extern "webgpu" fn createRenderPipeline(device: Handle, module: Handle, desc: [*]const u8, desc_len: usize) Handle;
    extern "webgpu" fn createComputePipeline(device: Handle, module: Handle, entry: [*]const u8, entry_len: usize) Handle;
    extern "webgpu" fn createBindGroup(device: Handle, pipeline: Handle, buffers: [*]const Handle, count: usize) Handle;
    extern "webgpu" fn currentTexture(context: Handle) Handle;
    extern "webgpu" fn createCommandEncoder(device: Handle) Handle;
    /// `query_set` 0 leaves the pass untimed; a negative `begin` writes only the pass's end.
    extern "webgpu" fn beginComputePass(encoder: Handle, query_set: Handle, begin: i32, end: i32) Handle;
    extern "webgpu" fn beginRenderPass(encoder: Handle, view: Handle, r: f64, g: f64, b: f64, a: f64, depth: Handle, clear_depth: f32, query_set: Handle, begin: i32, end: i32) Handle;
    extern "webgpu" fn setPipeline(pass: Handle, pipeline: Handle) void;
    extern "webgpu" fn setBindGroup(pass: Handle, index: u32, group: Handle) void;
    extern "webgpu" fn dispatchWorkgroups(pass: Handle, x: u32) void;
    extern "webgpu" fn setVertexBuffer(pass: Handle, slot: u32, buffer: Handle) void;
    extern "webgpu" fn setIndexBuffer(pass: Handle, buffer: Handle, format: [*]const u8, format_len: usize) void;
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
const texture_render_attachment = 0x10;

/// texture-to-buffer copies need rows padded to this many bytes.
const row_alignment = 256;

// shortcut: fixed format instead of navigator.gpu.getPreferredCanvasFormat(), costs a copy where rgba8unorm is preferred; query it when that matters.
const color_format: gpu.TextureFormat = .bgra8_unorm;

pub const Buffer = Handle;
/// A texture view.
pub const Texture = Handle;
pub const ShaderModule = Handle;
pub const RenderPipeline = Handle;
pub const ComputePipeline = Handle;
pub const BindGroup = Handle;

pub const Device = struct {
    device: Handle,
    context: Handle,
    width: u32,
    height: u32,
    /// The buffer being mapped for the pending readback, or 0.
    staging: Handle = 0,
    staging_len: usize = 0,
    /// Padded bytes per row of a pending pixel readback, 0 for a buffer readback.
    staging_row: usize = 0,
    /// Wasm memory the last readback was copied to.
    result: []u8 = &.{},
    /// Two timestamps, the frame's start and end, resolved to `resolved` and copied to `times`
    /// for mapping; 0 without the `timestamp-query` feature.
    query_set: Handle = 0,
    resolved: Handle = 0,
    times: Handle = 0,
    /// `times` is being mapped, so frames go untimed until `gpuTime` reads it.
    timing: bool = false,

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
        return self;
    }

    pub fn deinit(self: *Device) void {
        std.heap.wasm_allocator.free(self.result);
        wgpu.destroyDevice(self.device);
    }

    pub fn size(self: *const Device) [2]u32 {
        return .{ self.width, self.height };
    }

    pub fn colorFormat(self: *const Device) gpu.TextureFormat {
        _ = self;
        return color_format;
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

    pub fn createDepthTexture(self: *Device, width: u32, height: u32) !Texture {
        const name = formatName(.depth32_float);
        const texture = wgpu.createTexture(self.device, width, height, name.ptr, name.len, texture_render_attachment);
        defer wgpu.release(texture);
        return wgpu.createView(texture);
    }

    /// `code` is WGSL. Compile errors arrive asynchronously as WebGPU errors, which the page records.
    pub fn createShaderModule(self: *Device, code: []const u8) !ShaderModule {
        return wgpu.createShaderModule(self.device, code.ptr, code.len);
    }

    pub fn createRenderPipeline(self: *Device, desc: gpu.RenderPipelineDesc) !RenderPipeline {
        var attributes: [8]struct { format: gpu.VertexFormat, offset: u32, shaderLocation: u32 } = undefined;
        if (desc.vertex.attributes.len > attributes.len) return error.TooManyVertexAttributes;
        for (desc.vertex.attributes, attributes[0..desc.vertex.attributes.len]) |a, *out|
            out.* = .{ .format = a.format, .offset = a.offset, .shaderLocation = a.location };
        // Bindings come from the shader through the "auto" layout, so `desc.bindings` is not needed here.
        const json = .{
            .layout = "auto",
            .vertex = .{ .entryPoint = desc.vertex_entry, .buffers = .{.{ .arrayStride = desc.vertex.stride, .attributes = attributes[0..desc.vertex.attributes.len] }} },
            .fragment = .{ .entryPoint = desc.fragment_entry, .targets = .{.{ .format = formatName(desc.color_format) }} },
            .primitive = .{ .topology = "triangle-list", .frontFace = "ccw", .cullMode = desc.cull_mode },
            .depthStencil = .{ .format = formatName(desc.depth.format), .depthWriteEnabled = desc.depth.write, .depthCompare = desc.depth.compare },
        };
        var buf: [2048]u8 = undefined;
        const text = try std.fmt.bufPrint(&buf, "{f}", .{std.json.fmt(json, .{})});
        return wgpu.createRenderPipeline(self.device, desc.module, text.ptr, text.len);
    }

    pub fn createComputePipeline(self: *Device, desc: gpu.ComputePipelineDesc) !ComputePipeline {
        return wgpu.createComputePipeline(self.device, desc.module, desc.entry.ptr, desc.entry.len);
    }

    /// Uses the layout WebGPU derived from the pipeline's shader.
    pub fn createBindGroup(self: *Device, pipeline: anytype, buffers: []const Buffer) !BindGroup {
        return wgpu.createBindGroup(self.device, pipeline, buffers.ptr, buffers.len);
    }

    /// The browser paces frames itself, so there is nothing to wait for.
    pub fn beginFrame(self: *Device) !?Frame {
        const texture = wgpu.currentTexture(self.context);
        return .{
            .device = self,
            .encoder = wgpu.createCommandEncoder(self.device),
            .texture = texture,
            .view = wgpu.createView(texture),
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
        const row = self.width * 4;
        for (0..self.height) |y| std.mem.copyForwards(u8, self.result[y * row ..][0..row], self.result[y * self.staging_row ..][0..row]);
        return self.result[0 .. row * self.height];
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
    view: Handle,
    read: union(enum) { none, pixels, buffer: struct { buffer: Buffer, offset: u32, size: u32 } } = .none,
    /// The device's query set if this frame is timed, else 0.
    query_set: Handle,
    passes: u32 = 0,

    pub fn beginComputePass(self: *Frame) ComputePass {
        return .{ .pass = wgpu.beginComputePass(self.encoder, self.query_set, self.beginIndex(), 1) };
    }

    pub fn beginRenderPass(self: *Frame, desc: gpu.RenderPassDesc) RenderPass {
        const c = desc.clear_color;
        return .{ .pass = wgpu.beginRenderPass(self.encoder, self.view, c[0], c[1], c[2], c[3], desc.depth, desc.clear_depth, self.query_set, self.beginIndex(), 1) };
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
                .pixels => {
                    d.staging_row = std.mem.alignForward(usize, d.width * 4, row_alignment);
                    d.staging_len = d.staging_row * d.height;
                    d.staging = wgpu.createBuffer(d.device, @intCast(d.staging_len), buffer_map_read | buffer_copy_dst);
                    wgpu.copyTextureToBuffer(self.encoder, self.texture, d.staging, @intCast(d.staging_row), d.width, d.height);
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
        for ([_]Handle{ self.encoder, self.view, self.texture }) |h| wgpu.release(h);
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

    pub fn drawIndexedIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        wgpu.drawIndexedIndirect(self.pass, args, @intCast(offset));
    }

    pub fn end(self: *RenderPass) void {
        wgpu.end(self.pass);
        wgpu.release(self.pass);
    }
};

fn formatName(format: gpu.TextureFormat) []const u8 {
    return switch (format) {
        .bgra8_unorm => "bgra8unorm",
        .rgba8_unorm => "rgba8unorm",
        .depth32_float => "depth32float",
    };
}
