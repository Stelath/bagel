//! Metal backend, called through the Objective-C runtime. Implements the interface in src/gpu.zig.

const std = @import("std");
const sdl = @import("sdl");
const gpu = @import("../../gpu.zig");

const Id = ?*anyopaque;

extern fn objc_getClass(name: [*:0]const u8) Id;
extern fn sel_registerName(name: [*:0]const u8) Id;
extern fn objc_msgSend() void;
extern fn objc_autoreleasePoolPush() Id;
extern fn objc_autoreleasePoolPop(pool: Id) void;
extern fn MTLCreateSystemDefaultDevice() Id;

// shortcut: arm64 only (no objc_msgSend_stret/_fpret variants), add them if Intel Macs matter.
fn msg(comptime R: type, obj: Id, sel: [*:0]const u8, args: anytype) R {
    const arg_types = @typeInfo(@TypeOf(args)).@"struct".field_types;
    const params = [_]type{ Id, Id } ++ arg_types[0..arg_types.len].*;
    const attrs: [params.len]std.lang.Type.Fn.ParamAttributes = @splat(.{});
    const F = @Fn(&params, &attrs, R, .{ .@"callconv" = .c });
    const f: *const F = @ptrCast(&objc_msgSend);
    return @call(.auto, f, .{ obj, sel_registerName(sel) } ++ args);
}

fn class(name: [*:0]const u8) Id {
    return objc_getClass(name);
}

const MTLClearColor = extern struct { r: f64, g: f64, b: f64, a: f64 };
const MTLOrigin = extern struct { x: usize, y: usize, z: usize };
const MTLSize = extern struct { w: usize, h: usize, d: usize };
const CGSize = extern struct { w: f64, h: f64 };

const pixel_bgra8_unorm: usize = 80;
const pixel_rgba8_unorm: usize = 70;
const pixel_depth32_float: usize = 252;
const load_clear: usize = 2;
const store_store: usize = 1;
const store_dont_care: usize = 0;
const primitive_triangle: usize = 3;
const index_uint32: usize = 1;
const storage_shared: usize = 0;
const storage_private: usize = 2;
const texture_usage_render_target: usize = 4;
const vertex_float3: usize = 30;
const winding_counter_clockwise: usize = 1;
const status_completed: usize = 4;
const utf8: usize = 4;

/// Shader buffers take indices 0..n, so the vertex buffer sits at the top of Metal's 31 slots.
const vertex_buffer_index = 30;
const max_bindings = 8;

pub const Buffer = Id;
pub const Texture = Id;
/// An MTLLibrary.
pub const ShaderModule = Id;
pub const RenderPipeline = struct { state: Id, depth: Id, cull: usize };
pub const ComputePipeline = struct { state: Id, workgroup_size: usize };
pub const BindGroup = struct { buffers: [max_bindings]Id, len: usize };

pub const Device = struct {
    view: sdl.SDL_MetalView,
    layer: Id,
    device: Id,
    queue: Id,
    /// An NSMutableArray holding the one reference to every object created through the interface.
    owned: Id,
    width: u32,
    height: u32,
    /// The last committed frame, retained.
    last: Id = null,
    /// Host-visible copy target for readbacks.
    staging: Id = null,
    staging_size: usize = 0,
    /// The frame whose readback is not yet returned, retained, and its length.
    pending: Id = null,
    pending_len: usize = 0,
    /// GPU seconds of a finished frame not yet returned by `gpuTime`.
    time: ?f64 = null,

    pub fn init(window: *sdl.SDL_Window) !Device {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);

        const view = sdl.SDL_Metal_CreateView(window) orelse return error.MetalView;
        errdefer sdl.SDL_Metal_DestroyView(view);
        const layer: Id = sdl.SDL_Metal_GetLayer(view);
        const device = MTLCreateSystemDefaultDevice() orelse return error.NoMetalDevice;
        var w: c_int = 0;
        var h: c_int = 0;
        _ = sdl.SDL_GetWindowSizeInPixels(window, &w, &h);
        msg(void, layer, "setDevice:", .{device});
        msg(void, layer, "setPixelFormat:", .{pixel_bgra8_unorm});
        msg(void, layer, "setDrawableSize:", .{CGSize{ .w = @floatFromInt(w), .h = @floatFromInt(h) }});
        // The drawable must allow blits so readPixels can copy it.
        msg(void, layer, "setFramebufferOnly:", .{false});
        return .{
            .view = view,
            .layer = layer,
            .device = device,
            .queue = msg(Id, device, "newCommandQueue", .{}),
            .owned = msg(Id, class("NSMutableArray"), "new", .{}),
            .width = @intCast(w),
            .height = @intCast(h),
        };
    }

    pub fn deinit(self: *Device) void {
        self.wait();
        for ([_]Id{ self.last, self.pending, self.staging, self.owned, self.queue, self.device }) |obj| release(obj);
        sdl.SDL_Metal_DestroyView(self.view);
    }

    pub fn size(self: *const Device) [2]u32 {
        return .{ self.width, self.height };
    }

    pub fn colorFormat(self: *const Device) gpu.TextureFormat {
        _ = self;
        return .bgra8_unorm;
    }

    pub fn createBuffer(self: *Device, desc: gpu.BufferDesc) !Buffer {
        // shortcut: every buffer is shared CPU/GPU memory, fine on Apple Silicon; use private buffers and staging copies if Intel Macs matter.
        return self.own(msg(Id, self.device, "newBufferWithLength:options:", .{ @as(usize, @intCast(desc.size)), storage_shared }) orelse return error.MetalBuffer);
    }

    pub fn writeBuffer(self: *Device, buffer: Buffer, offset: u64, data: []const u8) void {
        // shortcut: waits for the GPU instead of staging the copy, so CPU and GPU never overlap; stage writes when frame time matters.
        self.wait();
        const contents = msg([*]u8, buffer, "contents", .{});
        @memcpy(contents[@intCast(offset)..][0..data.len], data);
    }

    pub fn createDepthTexture(self: *Device, width: u32, height: u32) !Texture {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);
        const desc = msg(Id, class("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:", .{ pixel_depth32_float, @as(usize, width), @as(usize, height), false });
        msg(void, desc, "setUsage:", .{texture_usage_render_target});
        msg(void, desc, "setStorageMode:", .{storage_private});
        return self.own(msg(Id, self.device, "newTextureWithDescriptor:", .{desc}) orelse return error.MetalTexture);
    }

    /// `code` is Metal shading language source, compiled here because precompiling needs full Xcode.
    pub fn createShaderModule(self: *Device, code: []const u8) !ShaderModule {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);
        const source = msg(Id, msg(Id, class("NSString"), "alloc", .{}), "initWithBytes:length:encoding:", .{ code.ptr, code.len, utf8 });
        defer release(source);
        var err: Id = null;
        return self.own(try check(msg(Id, self.device, "newLibraryWithSource:options:error:", .{ source, @as(Id, null), &err }), err));
    }

    pub fn createRenderPipeline(self: *Device, desc: gpu.RenderPipelineDesc) !RenderPipeline {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);
        const vs = try function(desc.module, desc.vertex_entry);
        defer release(vs);
        const fs = try function(desc.module, desc.fragment_entry);
        defer release(fs);

        const vertex = msg(Id, class("MTLVertexDescriptor"), "vertexDescriptor", .{});
        for (desc.vertex.attributes) |a| {
            const attribute = msg(Id, msg(Id, vertex, "attributes", .{}), "objectAtIndexedSubscript:", .{@as(usize, a.location)});
            msg(void, attribute, "setFormat:", .{switch (a.format) {
                .float32x3 => vertex_float3,
            }});
            msg(void, attribute, "setOffset:", .{@as(usize, a.offset)});
            msg(void, attribute, "setBufferIndex:", .{@as(usize, vertex_buffer_index)});
        }
        const layout = msg(Id, msg(Id, vertex, "layouts", .{}), "objectAtIndexedSubscript:", .{@as(usize, vertex_buffer_index)});
        msg(void, layout, "setStride:", .{@as(usize, desc.vertex.stride)});

        const pipeline = msg(Id, msg(Id, class("MTLRenderPipelineDescriptor"), "alloc", .{}), "init", .{});
        defer release(pipeline);
        msg(void, pipeline, "setVertexFunction:", .{vs});
        msg(void, pipeline, "setFragmentFunction:", .{fs});
        msg(void, pipeline, "setVertexDescriptor:", .{vertex});
        msg(void, colorAttachment0(pipeline), "setPixelFormat:", .{pixelFormat(desc.color_format)});
        msg(void, pipeline, "setDepthAttachmentPixelFormat:", .{pixelFormat(desc.depth.format)});
        var err: Id = null;
        const state = try check(msg(Id, self.device, "newRenderPipelineStateWithDescriptor:error:", .{ pipeline, &err }), err);

        const depth = msg(Id, msg(Id, class("MTLDepthStencilDescriptor"), "alloc", .{}), "init", .{});
        defer release(depth);
        msg(void, depth, "setDepthCompareFunction:", .{@as(usize, switch (desc.depth.compare) {
            .less => 1,
            .greater => 4,
            .always => 7,
        })});
        msg(void, depth, "setDepthWriteEnabled:", .{desc.depth.write});
        return .{
            .state = self.own(state),
            .depth = self.own(msg(Id, self.device, "newDepthStencilStateWithDescriptor:", .{depth})),
            .cull = switch (desc.cull_mode) {
                .none => 0,
                .front => 1,
                .back => 2,
            },
        };
    }

    pub fn createComputePipeline(self: *Device, desc: gpu.ComputePipelineDesc) !ComputePipeline {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);
        const cs = try function(desc.module, desc.entry);
        defer release(cs);
        var err: Id = null;
        const state = try check(msg(Id, self.device, "newComputePipelineStateWithFunction:error:", .{ cs, &err }), err);
        return .{ .state = self.own(state), .workgroup_size = desc.workgroup_size };
    }

    /// Metal binds buffers straight to indices, so a bind group is only the list.
    pub fn createBindGroup(self: *Device, pipeline: anytype, buffers: []const Buffer) !BindGroup {
        _ = .{ self, pipeline };
        if (buffers.len > max_bindings) return error.TooManyBindings;
        var group: BindGroup = .{ .buffers = undefined, .len = buffers.len };
        @memcpy(group.buffers[0..buffers.len], buffers);
        return group;
    }

    pub fn beginFrame(self: *Device) !?Frame {
        // shortcut: one frame in flight, so writeBuffer and readbacks need no ring of copies; allow more when CPU time matters.
        self.wait();
        const pool = objc_autoreleasePoolPush();
        const drawable = msg(Id, self.layer, "nextDrawable", .{}) orelse {
            objc_autoreleasePoolPop(pool);
            return null; // window hidden or minimised
        };
        return .{ .device = self, .pool = pool, .drawable = drawable, .cmd = msg(Id, self.queue, "commandBuffer", .{}) };
    }

    pub fn readback(self: *Device) ?[]const u8 {
        if (self.pending == null or msg(usize, self.pending, "status", .{}) != status_completed) return null;
        release(self.pending);
        self.pending = null;
        return msg([*]const u8, self.staging, "contents", .{})[0..self.pending_len];
    }

    pub fn gpuTime(self: *Device) ?f64 {
        const time = self.time;
        self.time = null;
        return time;
    }

    fn wait(self: *Device) void {
        if (self.last != null) msg(void, self.last, "waitUntilCompleted", .{});
    }

    fn own(self: *Device, obj: Id) Id {
        msg(void, self.owned, "addObject:", .{obj});
        release(obj);
        return obj;
    }

    /// Returns the staging buffer, grown to at least `len` bytes.
    fn stagingFor(self: *Device, len: usize) Id {
        if (self.staging_size < len) {
            release(self.staging); // a frame still copying into it keeps it alive
            self.staging = msg(Id, self.device, "newBufferWithLength:options:", .{ len, storage_shared });
            self.staging_size = len;
        }
        return self.staging;
    }
};

pub const Frame = struct {
    device: *Device,
    pool: Id,
    drawable: Id,
    cmd: Id,
    read: union(enum) { none, pixels, buffer: struct { buffer: Buffer, offset: usize, size: usize } } = .none,

    pub fn beginComputePass(self: *Frame) ComputePass {
        return .{ .enc = msg(Id, self.cmd, "computeCommandEncoder", .{}) };
    }

    pub fn beginRenderPass(self: *Frame, desc: gpu.RenderPassDesc) RenderPass {
        const pass = msg(Id, class("MTLRenderPassDescriptor"), "renderPassDescriptor", .{});
        const color = colorAttachment0(pass);
        msg(void, color, "setTexture:", .{msg(Id, self.drawable, "texture", .{})});
        msg(void, color, "setLoadAction:", .{load_clear});
        msg(void, color, "setStoreAction:", .{store_store});
        const c = desc.clear_color;
        msg(void, color, "setClearColor:", .{MTLClearColor{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] }});
        const depth = msg(Id, pass, "depthAttachment", .{});
        msg(void, depth, "setTexture:", .{desc.depth});
        msg(void, depth, "setLoadAction:", .{load_clear});
        msg(void, depth, "setStoreAction:", .{store_dont_care});
        msg(void, depth, "setClearDepth:", .{@as(f64, desc.clear_depth)});
        const enc = msg(Id, self.cmd, "renderCommandEncoderWithDescriptor:", .{pass});
        msg(void, enc, "setFrontFacingWinding:", .{winding_counter_clockwise});
        return .{ .enc = enc };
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
            const blit = msg(Id, self.cmd, "blitCommandEncoder", .{});
            d.pending_len = switch (self.read) {
                .none => unreachable,
                .buffer => |r| len: {
                    msg(void, blit, "copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:", .{ r.buffer, r.offset, d.stagingFor(r.size), @as(usize, 0), r.size });
                    break :len r.size;
                },
                .pixels => len: {
                    const texture = msg(Id, self.drawable, "texture", .{});
                    const w = msg(usize, texture, "width", .{});
                    const h = msg(usize, texture, "height", .{});
                    msg(void, blit, "copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:", .{
                        texture, @as(usize, 0), @as(usize, 0), MTLOrigin{ .x = 0, .y = 0, .z = 0 }, MTLSize{ .w = w, .h = h, .d = 1 }, d.stagingFor(w * h * 4), @as(usize, 0), w * 4, w * h * 4,
                    });
                    break :len w * h * 4;
                },
            };
            msg(void, blit, "endEncoding", .{});
            release(d.pending);
            d.pending = msg(Id, self.cmd, "retain", .{});
        }
        msg(void, self.cmd, "presentDrawable:", .{self.drawable});
        msg(void, self.cmd, "commit", .{});
        // beginFrame waited for the last frame, so its GPU times are final.
        if (d.last != null and msg(usize, d.last, "status", .{}) == status_completed)
            d.time = msg(f64, d.last, "GPUEndTime", .{}) - msg(f64, d.last, "GPUStartTime", .{});
        release(d.last);
        d.last = msg(Id, self.cmd, "retain", .{});
        objc_autoreleasePoolPop(self.pool);
    }
};

pub const ComputePass = struct {
    enc: Id,
    workgroup_size: usize = 0,

    pub fn setPipeline(self: *ComputePass, pipeline: ComputePipeline) void {
        msg(void, self.enc, "setComputePipelineState:", .{pipeline.state});
        self.workgroup_size = pipeline.workgroup_size;
    }

    pub fn setBindGroup(self: *ComputePass, group: BindGroup) void {
        for (group.buffers[0..group.len], 0..) |buffer, i| msg(void, self.enc, "setBuffer:offset:atIndex:", .{ buffer, @as(usize, 0), i });
    }

    pub fn dispatch(self: *ComputePass, groups: u32) void {
        msg(void, self.enc, "dispatchThreadgroups:threadsPerThreadgroup:", .{ MTLSize{ .w = groups, .h = 1, .d = 1 }, MTLSize{ .w = self.workgroup_size, .h = 1, .d = 1 } });
    }

    pub fn end(self: *ComputePass) void {
        msg(void, self.enc, "endEncoding", .{});
    }
};

pub const RenderPass = struct {
    enc: Id,
    index_buffer: Id = null,

    pub fn setPipeline(self: *RenderPass, pipeline: RenderPipeline) void {
        msg(void, self.enc, "setRenderPipelineState:", .{pipeline.state});
        msg(void, self.enc, "setDepthStencilState:", .{pipeline.depth});
        msg(void, self.enc, "setCullMode:", .{pipeline.cull});
    }

    pub fn setBindGroup(self: *RenderPass, group: BindGroup) void {
        // Slang's Metal output declares the buffers on the fragment function too.
        for (group.buffers[0..group.len], 0..) |buffer, i| {
            msg(void, self.enc, "setVertexBuffer:offset:atIndex:", .{ buffer, @as(usize, 0), i });
            msg(void, self.enc, "setFragmentBuffer:offset:atIndex:", .{ buffer, @as(usize, 0), i });
        }
    }

    pub fn setVertexBuffer(self: *RenderPass, buffer: Buffer) void {
        msg(void, self.enc, "setVertexBuffer:offset:atIndex:", .{ buffer, @as(usize, 0), @as(usize, vertex_buffer_index) });
    }

    pub fn setIndexBuffer(self: *RenderPass, buffer: Buffer) void {
        self.index_buffer = buffer;
    }

    pub fn drawIndexedIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        msg(void, self.enc, "drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:", .{
            primitive_triangle, index_uint32, self.index_buffer, @as(usize, 0), args, @as(usize, @intCast(offset)),
        });
    }

    pub fn end(self: *RenderPass) void {
        msg(void, self.enc, "endEncoding", .{});
    }
};

fn function(library: Id, name: [:0]const u8) !Id {
    const f = msg(Id, library, "newFunctionWithName:", .{msg(Id, class("NSString"), "stringWithUTF8String:", .{name.ptr})});
    if (f == null) {
        std.log.err("metal: no function `{s}` in the shader", .{name});
        return error.Metal;
    }
    return f;
}

fn pixelFormat(format: gpu.TextureFormat) usize {
    return switch (format) {
        .bgra8_unorm => pixel_bgra8_unorm,
        .rgba8_unorm => pixel_rgba8_unorm,
        .depth32_float => pixel_depth32_float,
    };
}

fn colorAttachment0(descriptor: Id) Id {
    return msg(Id, msg(Id, descriptor, "colorAttachments", .{}), "objectAtIndexedSubscript:", .{@as(usize, 0)});
}

fn release(obj: Id) void {
    if (obj != null) msg(void, obj, "release", .{});
}

fn check(obj: Id, err: Id) !Id {
    if (obj != null) return obj;
    const text = msg([*:0]const u8, msg(Id, err, "localizedDescription", .{}), "UTF8String", .{});
    std.log.err("metal: {s}", .{text});
    return error.Metal;
}
