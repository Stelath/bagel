//! Metal backend, called through the Objective-C runtime. Implements the interface in src/gpu.zig.

const std = @import("std");
const sdl = @import("sdl");
const gpu = @import("../../gpu.zig");

pub const Id = ?*anyopaque;

extern fn objc_getClass(name: [*:0]const u8) Id;
extern fn sel_registerName(name: [*:0]const u8) Id;
extern fn objc_msgSend() void;
extern fn objc_autoreleasePoolPush() Id;
extern fn objc_autoreleasePoolPop(pool: Id) void;
extern fn MTLCreateSystemDefaultDevice() Id;

fn Sel(comptime name: [:0]const u8) type {
    return struct {
        const key = name;
        var id: Id = null;
        fn get() Id {
            if (id == null) id = sel_registerName(key.ptr);
            return id;
        }
    };
}

fn Cls(comptime name: [:0]const u8) type {
    return struct {
        const key = name;
        var id: Id = null;
        fn get() Id {
            if (id == null) id = objc_getClass(key.ptr);
            return id;
        }
    };
}

// shortcut: arm64 only (no objc_msgSend_stret/_fpret variants), add them if Intel Macs matter.
pub fn msg(comptime R: type, obj: Id, comptime sel: [:0]const u8, args: anytype) R {
    const arg_types = @typeInfo(@TypeOf(args)).@"struct".field_types;
    const params = [_]type{ Id, Id } ++ arg_types[0..arg_types.len].*;
    const attrs: [params.len]std.lang.Type.Fn.ParamAttributes = @splat(.{});
    const F = @Fn(&params, &attrs, R, .{ .@"callconv" = .c });
    const f: *const F = @ptrCast(&objc_msgSend);
    return @call(.auto, f, .{ obj, Sel(sel).get() } ++ args);
}

pub fn selector(comptime name: [:0]const u8) Id {
    return Sel(name).get();
}

pub fn class(comptime name: [:0]const u8) Id {
    return Cls(name).get();
}

const MTLClearColor = extern struct { r: f64, g: f64, b: f64, a: f64 };
const MTLOrigin = extern struct { x: usize, y: usize, z: usize };
const MTLSize = extern struct { w: usize, h: usize, d: usize };
const CGSize = extern struct { w: f64, h: f64 };

const pixel_bgra8_unorm: usize = 80;
const pixel_rgba8_unorm: usize = 70;
const pixel_rgba8_unorm_srgb: usize = 71;
const pixel_rgba16_float: usize = 115;
const pixel_rg16_float: usize = 65;
const pixel_r32_uint: usize = 53;
const pixel_r32_float: usize = 55;
const pixel_r16_uint: usize = 23;
const pixel_depth32_float: usize = 252;
const pixel_bc5_rg_unorm: usize = 142;
const pixel_bc7_rgba_unorm: usize = 152;
const pixel_bc7_rgba_unorm_srgb: usize = 153;
const load_load: usize = 1;
const load_clear: usize = 2;
const store_store: usize = 1;
const primitive_triangle: usize = 3;
const index_uint32: usize = 1;
const storage_shared: usize = 0;
const storage_private: usize = 2;
const resource_storage_private: usize = 2 << 4;
const texture_usage_shader_read: usize = 1;
const texture_usage_render_target: usize = 4;
const texture_type_2d: usize = 2;
const texture_type_2d_array: usize = 3;
const texture_type_3d: usize = 7;
const vertex_float3: usize = 30;
const winding_counter_clockwise: usize = 1;
const status_completed: usize = 4;
const status_error: usize = 5;
const utf8: usize = 4;

/// Shader buffers take indices 0..n, so the vertex buffer sits at the top of Metal's 31 slots.
const vertex_buffer_index = 30;
const max_bindings = 40;
/// Passes a frame is timed by, one command buffer each; the rest share the last one.
const max_timed_passes = 128;
/// Frames overlapped between CPU and GPU.
const max_frames = 2;
/// Per-frame staging ring for dynamic `writeBuffer` copies (4 MB).
const frame_staging_size = 4 * 1024 * 1024;
const max_pending_copies = 64;

pub const Buffer = Id;
pub const Texture = Id;
/// An MTLSamplerState.
pub const Sampler = Id;
/// An MTLLibrary.
pub const ShaderModule = Id;
/// `depth` always tests and writes nothing for a pipeline without depth state. Depth bias is encoder state, so
/// `setPipeline` sets it.
pub const RenderPipeline = struct { state: Id, depth: Id, cull: usize, bias: f32, slope_bias: f32, mesh: bool = false, workgroup_size: usize = 64 };
pub const ComputePipeline = struct { state: Id, workgroup_size: usize };
pub const RayScene = struct {};
pub const BindGroup = struct { resources: [max_bindings]gpu.Resource, len: usize };

const FrameSlot = struct {
    cmd: Id = null,
    staging: Id = null,
    staging_ptr: [*]u8 = undefined,
    staging_size: usize = 0,
    staging_head: usize = 0,
};

const PendingCopy = struct {
    dst: Buffer,
    dst_offset: usize,
    src_offset: usize,
    len: usize,
};

pub const Device = struct {
    /// Both null on an offscreen device.
    view: sdl.SDL_MetalView,
    layer: Id,
    /// Offscreen, the texture frames are drawn into, rebuilt by `beginFrame` when the size changes.
    target: Texture = null,
    /// Whether the last frame was shown by `Frame.presentAfter`: the next is drawn into `target` too, since the layer has three
    /// images in all, and one held from the frame's beginning would keep the card waiting for the screen.
    pairs: bool = false,
    device: Id,
    queue: Id,
    /// An NSMutableArray holding the one reference to every object created through the interface.
    owned: Id,
    width: u32,
    height: u32,
    /// Ring of in-flight frames and their staging buffers.
    slots: [max_frames]FrameSlot = @splat(.{}),
    slot_index: usize = 0,
    /// True once `slots[slot_index]` has been waited on and reset for the upcoming frame.
    slot_ready: bool = false,
    /// Command buffer of the frame currently being recorded, and any open blit encoder batching `writeBuffer`.
    active_cmd: Id = null,
    active_blit: Id = null,
    /// Small `writeBuffer` copies recorded between frames, flushed at the start of `beginFrame`.
    pending_copies: [max_pending_copies]PendingCopy = undefined,
    pending_copy_count: usize = 0,
    /// Shared upload staging buffer for `writeTexture` and large one-shot `writeBuffer` uploads.
    upload_staging: Id = null,
    upload_staging_size: usize = 0,
    /// Host-visible copy target for readbacks.
    staging: Id = null,
    staging_size: usize = 0,
    /// The frame whose readback is not yet returned, retained, and its length.
    pending: Id = null,
    pending_len: usize = 0,
    /// GPU seconds of a finished frame not yet returned by `gpuTime`.
    time: ?f64 = null,
    /// While `timePasses` is on, each pass is its own command buffer: the frame in flight's, retained, and the
    /// times of the last finished one not yet returned by `passTimes`.
    timing: bool = false,
    pass_cmds: [max_timed_passes]Id = undefined,
    pass_count: usize = 0,
    pass_times: [max_timed_passes]f64 = undefined,
    pass_times_len: ?usize = null,

    // No errdefer cleanup: a failed init ends the program.
    pub fn init(window: ?*sdl.SDL_Window) !Device {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);

        const device = MTLCreateSystemDefaultDevice() orelse return error.NoMetalDevice;
        var self: Device = .{
            .view = null,
            .layer = null,
            .device = device,
            .queue = msg(Id, device, "newCommandQueue", .{}),
            .owned = msg(Id, class("NSMutableArray"), "new", .{}),
            .width = gpu.offscreen_size[0],
            .height = gpu.offscreen_size[1],
        };
        const win = window orelse return self;
        self.view = sdl.SDL_Metal_CreateView(win) orelse return error.MetalView;
        self.layer = sdl.SDL_Metal_GetLayer(self.view);
        var w: c_int = 0;
        var h: c_int = 0;
        _ = sdl.SDL_GetWindowSizeInPixels(win, &w, &h);
        msg(void, self.layer, "setDevice:", .{device});
        msg(void, self.layer, "setPixelFormat:", .{pixel_bgra8_unorm});
        msg(void, self.layer, "setDrawableSize:", .{CGSize{ .w = @floatFromInt(w), .h = @floatFromInt(h) }});
        // The drawable must allow blits so readPixels can copy it.
        msg(void, self.layer, "setFramebufferOnly:", .{false});
        self.width = @intCast(w);
        self.height = @intCast(h);
        return self;
    }

    pub fn deinit(self: *Device) void {
        self.waitAll();
        for (&self.slots) |*slot| {
            release(slot.cmd);
            release(slot.staging);
        }
        for (self.pass_cmds[0..self.pass_count]) |cmd| release(cmd);
        for ([_]Id{ self.pending, self.staging, self.upload_staging, self.owned, self.queue, self.device }) |obj| release(obj);
        if (self.view != null) sdl.SDL_Metal_DestroyView(self.view);
    }

    pub const Raw = struct { device: Id };

    pub fn raw(self: *const Device) Raw {
        return .{ .device = self.device };
    }

    pub fn wait(self: *Device) void {
        self.waitAll();
    }

    pub fn size(self: *const Device) [2]u32 {
        return .{ self.width, self.height };
    }

    /// The layer takes the size in `beginFrame`, which also restores it whenever SDL resets the layer to the window's size.
    pub fn resize(self: *Device, width: u32, height: u32) void {
        self.width = width;
        self.height = height;
    }

    pub fn colorFormat(self: *const Device) gpu.TextureFormat {
        _ = self;
        return .bgra8_unorm;
    }

    pub fn supports(self: *const Device, format: gpu.TextureFormat) bool {
        return !gpu.compressed(format) or msg(bool, self.device, "supportsBCTextureCompression", .{});
    }

    /// shortcut: Metal's own ray tracing is not used yet; add it for the chips that have it in hardware, from Apple9 on.
    pub fn supportsRays(_: *const Device) bool {
        return false;
    }

    pub fn createRayScene(_: *Device, _: []const gpu.RayMesh, _: u32) !RayScene {
        return error.Unsupported;
    }

    pub fn supportsMeshShaders(self: *const Device) bool {
        // MTLGPUFamilyApple9 = 1009 (M3+): Apple7/8 (M1/M2) emulate mesh shaders via TBDR ring buffers
        // that are slower than the vertex path and can exhaust parameter memory on large scenes.
        return class("MTLMeshRenderPipelineDescriptor") != null and msg(bool, self.device, "supportsFamily:", .{@as(usize, 1009)});
    }

    pub fn createBuffer(self: *Device, desc: gpu.BufferDesc) !Buffer {
        return self.own(msg(Id, self.device, "newBufferWithLength:options:", .{ @as(usize, @intCast(desc.size)), resource_storage_private }) orelse return error.MetalBuffer);
    }

    pub fn writeBuffer(self: *Device, buffer: Buffer, offset: u64, data: []const u8) void {
        if (data.len == 0) return;
        const dst_off: usize = @intCast(offset);
        if (self.active_cmd != null) {
            const slot = &self.slots[self.slot_index];
            if (self.stageOffset(slot, data.len, 4)) |head| {
                @memcpy(slot.staging_ptr[head..][0..data.len], data);
                slot.staging_head = head + data.len;
                const blit = self.openBlit();
                msg(void, blit, "copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:", .{ slot.staging, head, buffer, dst_off, data.len });
                return;
            }
            // Large upload (e.g. buildStream inside frame 0): run synchronously before active_cmd commits.
            self.uploadBufferSync(buffer, dst_off, data);
            return;
        }
        // Outside a frame: batch small writes (such as applyWorld) into the upcoming frame's staging ring.
        if (data.len <= 512 * 1024 and self.pending_copy_count < max_pending_copies) {
            self.ensureSlotReady();
            const slot = &self.slots[self.slot_index];
            const head = std.mem.alignForward(usize, slot.staging_head, 4);
            if (self.ensureFrameStaging(slot, head + data.len)) {
                @memcpy(slot.staging_ptr[head..][0..data.len], data);
                slot.staging_head = head + data.len;
                self.pending_copies[self.pending_copy_count] = .{ .dst = buffer, .dst_offset = dst_off, .src_offset = head, .len = data.len };
                self.pending_copy_count += 1;
                return;
            }
        }
        self.flushPendingSync();
        self.waitAll();
        self.uploadBufferSync(buffer, dst_off, data);
    }

    pub fn createTexture(self: *Device, desc: gpu.TextureDesc) !Texture {
        const volume = desc.dimension == .@"3d";
        if (desc.dimension == .@"2d" and desc.layers != 1 or volume and desc.usage.render_target) return error.InvalidTexture;
        const d = msg(Id, class("MTLTextureDescriptor"), "new", .{});
        defer release(d);
        msg(void, d, "setTextureType:", .{switch (desc.dimension) {
            .@"2d" => texture_type_2d,
            .@"2d_array" => texture_type_2d_array,
            .@"3d" => texture_type_3d,
        }});
        msg(void, d, "setPixelFormat:", .{pixelFormat(desc.format)});
        msg(void, d, "setWidth:", .{@as(usize, desc.width)});
        msg(void, d, "setHeight:", .{@as(usize, desc.height)});
        msg(void, d, "setDepth:", .{@as(usize, if (volume) desc.layers else 1)});
        msg(void, d, "setArrayLength:", .{@as(usize, if (volume) 1 else desc.layers)});
        msg(void, d, "setMipmapLevelCount:", .{@as(usize, desc.mip_levels)});
        var usage: usize = 0;
        if (desc.usage.sampled) usage |= texture_usage_shader_read;
        if (desc.usage.storage) usage |= 2; // MTLTextureUsageShaderWrite
        if (desc.usage.render_target) usage |= texture_usage_render_target;
        msg(void, d, "setUsage:", .{usage});
        // Every texture is private so Apple GPUs can use optimal tiling and lossless compression.
        msg(void, d, "setStorageMode:", .{storage_private});
        return self.own(msg(Id, self.device, "newTextureWithDescriptor:", .{d}) orelse return error.MetalTexture);
    }

    pub fn writeTexture(self: *Device, texture: Texture, level: u32, layer: u32, data: []const u8) void {
        // The active blit encoder must outlive this call, so use the frame's pool.
        const pool = if (self.active_cmd == null) objc_autoreleasePoolPush() else null;
        defer if (pool != null) objc_autoreleasePoolPop(pool);
        const w = @max(1, msg(usize, texture, "width", .{}) >> @intCast(level));
        const h = @max(1, msg(usize, texture, "height", .{}) >> @intCast(level));
        const format = msg(usize, texture, "pixelFormat", .{});
        // A compressed level is copied a row of 4x4 blocks at a time.
        const compressed = format >= pixel_bc5_rg_unorm and format <= pixel_bc7_rgba_unorm_srgb;
        const rows = if (compressed) (h + 3) / 4 else h;
        const row = data.len / rows;
        std.debug.assert(data.len == rows * row and row % (if (compressed) (w + 3) / 4 else w) == 0);
        // Batch in-frame mip uploads with geometry. Metal retains their sources through completion.
        const slot = &self.slots[self.slot_index];
        const offset = if (self.active_cmd != null) self.stageOffset(slot, data.len, 256) else null;
        const staged = offset != null;
        const head = offset orelse 0;
        const src = if (staged) slot.staging else self.uploadStagingFor(data.len);
        if (staged) slot.staging_head = head + data.len;
        @memcpy(msg([*]u8, src, "contents", .{})[head..][0..data.len], data);
        const cmd = if (staged) self.active_cmd else msg(Id, self.queue, "commandBuffer", .{});
        const blit = if (staged) self.openBlit() else msg(Id, cmd, "blitCommandEncoder", .{});
        msg(void, blit, "copyFromBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:", .{
            src,
            head,
            row,
            data.len,
            MTLSize{ .w = w, .h = h, .d = 1 },
            texture,
            @as(usize, layer),
            @as(usize, level),
            MTLOrigin{ .x = 0, .y = 0, .z = 0 },
        });
        if (staged) return;
        msg(void, blit, "endEncoding", .{});
        msg(void, cmd, "commit", .{});
        msg(void, cmd, "waitUntilCompleted", .{});
    }

    /// As `destroyTexture`.
    pub fn destroyBuffer(self: *Device, buffer: Buffer) void {
        self.flushPendingSync();
        msg(void, self.owned, "removeObjectIdenticalTo:", .{buffer});
    }

    /// Command buffers retain what they use, so a frame in flight keeps the texture alive.
    pub fn destroyTexture(self: *Device, texture: Texture) void {
        msg(void, self.owned, "removeObjectIdenticalTo:", .{texture});
    }

    pub fn mark(self: *Device) usize {
        return msg(usize, self.owned, "count", .{});
    }

    /// As `destroyTexture`.
    pub fn freeSince(self: *Device, place: usize) void {
        self.flushPendingSync();
        while (self.mark() > place) msg(void, self.owned, "removeLastObject", .{});
    }

    pub fn createSampler(self: *Device, desc: gpu.SamplerDesc) !Sampler {
        const d = msg(Id, class("MTLSamplerDescriptor"), "new", .{});
        defer release(d);
        msg(void, d, "setMinFilter:", .{filter(desc.min_filter)});
        msg(void, d, "setMagFilter:", .{filter(desc.mag_filter)});
        // MTLSamplerMipFilter: 1 nearest, 2 linear (0 would ignore the mip chain).
        msg(void, d, "setMipFilter:", .{filter(desc.mip_filter) + 1});
        const address: usize = switch (desc.address_mode) {
            .clamp_to_edge => 0,
            .repeat => 2,
            .mirror_repeat => 3,
        };
        msg(void, d, "setSAddressMode:", .{address});
        msg(void, d, "setTAddressMode:", .{address});
        msg(void, d, "setRAddressMode:", .{address});
        msg(void, d, "setMaxAnisotropy:", .{@as(usize, desc.max_anisotropy)});
        if (desc.compare) |c| msg(void, d, "setCompareFunction:", .{compareFunction(c)});
        return self.own(msg(Id, self.device, "newSamplerStateWithDescriptor:", .{d}) orelse return error.MetalSampler);
    }

    /// `code` is Metal shading language source, compiled here because precompiling needs full Xcode.
    pub fn createShaderModule(self: *Device, embedded: []const u8) !ShaderModule {
        const code = try gpu.shaderCode(embedded);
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

        const pipeline = msg(Id, msg(Id, class("MTLRenderPipelineDescriptor"), "alloc", .{}), "init", .{});
        defer release(pipeline);
        msg(void, pipeline, "setVertexFunction:", .{vs});
        msg(void, pipeline, "setFragmentFunction:", .{fs});
        if (desc.vertex) |v| {
            const vertex = msg(Id, class("MTLVertexDescriptor"), "vertexDescriptor", .{});
            for (v.attributes) |a| {
                const attribute = msg(Id, msg(Id, vertex, "attributes", .{}), "objectAtIndexedSubscript:", .{@as(usize, a.location)});
                msg(void, attribute, "setFormat:", .{switch (a.format) {
                    .float32x3 => vertex_float3,
                }});
                msg(void, attribute, "setOffset:", .{@as(usize, a.offset)});
                msg(void, attribute, "setBufferIndex:", .{@as(usize, vertex_buffer_index)});
            }
            const layout = msg(Id, msg(Id, vertex, "layouts", .{}), "objectAtIndexedSubscript:", .{@as(usize, vertex_buffer_index)});
            msg(void, layout, "setStride:", .{@as(usize, v.stride)});
            msg(void, pipeline, "setVertexDescriptor:", .{vertex});
        }
        if (desc.color_format) |f| msg(void, colorAttachment0(pipeline), "setPixelFormat:", .{pixelFormat(f)});
        setBlend(colorAttachment0(pipeline), desc.blend);
        if (desc.depth) |d| msg(void, pipeline, "setDepthAttachmentPixelFormat:", .{pixelFormat(d.format)});
        var err: Id = null;
        const state = try check(msg(Id, self.device, "newRenderPipelineStateWithDescriptor:error:", .{ pipeline, &err }), err);

        const d = desc.depth orelse gpu.DepthState{ .compare = .always, .write = false };
        const depth = msg(Id, msg(Id, class("MTLDepthStencilDescriptor"), "alloc", .{}), "init", .{});
        defer release(depth);
        msg(void, depth, "setDepthCompareFunction:", .{compareFunction(d.compare)});
        msg(void, depth, "setDepthWriteEnabled:", .{d.write});
        return .{
            .state = self.own(state),
            .depth = self.own(msg(Id, self.device, "newDepthStencilStateWithDescriptor:", .{depth})),
            .cull = switch (desc.cull_mode) {
                .none => 0,
                .front => 1,
                .back => 2,
            },
            .bias = @floatFromInt(d.bias),
            .slope_bias = d.slope_bias,
        };
    }

    pub fn createMeshPipeline(self: *Device, desc: gpu.MeshPipelineDesc) !RenderPipeline {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);
        const ms = try function(desc.module, desc.mesh_entry);
        defer release(ms);
        const fs = try function(desc.module, desc.fragment_entry);
        defer release(fs);

        const pipeline = msg(Id, msg(Id, class("MTLMeshRenderPipelineDescriptor"), "alloc", .{}), "init", .{});
        defer release(pipeline);
        msg(void, pipeline, "setMeshFunction:", .{ms});
        msg(void, pipeline, "setFragmentFunction:", .{fs});
        msg(void, pipeline, "setMaxTotalThreadsPerMeshThreadgroup:", .{@as(usize, desc.workgroup_size)});
        if (desc.color_format) |f| msg(void, colorAttachment0(pipeline), "setPixelFormat:", .{pixelFormat(f)});
        setBlend(colorAttachment0(pipeline), desc.blend);
        if (desc.depth) |d| msg(void, pipeline, "setDepthAttachmentPixelFormat:", .{pixelFormat(d.format)});
        var err: Id = null;
        var reflection: Id = null;
        const state = try check(msg(Id, self.device, "newRenderPipelineStateWithMeshDescriptor:options:reflection:error:", .{ pipeline, @as(usize, 0), &reflection, &err }), err);

        const d = desc.depth orelse gpu.DepthState{ .compare = .always, .write = false };
        const depth = msg(Id, msg(Id, class("MTLDepthStencilDescriptor"), "alloc", .{}), "init", .{});
        defer release(depth);
        msg(void, depth, "setDepthCompareFunction:", .{compareFunction(d.compare)});
        msg(void, depth, "setDepthWriteEnabled:", .{d.write});
        return .{
            .state = self.own(state),
            .depth = self.own(msg(Id, self.device, "newDepthStencilStateWithDescriptor:", .{depth})),
            .cull = switch (desc.cull_mode) {
                .none => 0,
                .front => 1,
                .back => 2,
            },
            .bias = @floatFromInt(d.bias),
            .slope_bias = d.slope_bias,
            .mesh = true,
            .workgroup_size = desc.workgroup_size,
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

    /// Metal binds resources straight to indices, so a bind group is only the list.
    pub fn createBindGroup(self: *Device, pipeline: anytype, resources: []const gpu.Resource) !BindGroup {
        _ = .{ self, pipeline };
        if (resources.len > max_bindings) return error.TooManyBindings;
        var group: BindGroup = .{ .resources = undefined, .len = resources.len };
        @memcpy(group.resources[0..resources.len], resources);
        return group;
    }

    pub fn beginFrame(self: *Device) !?Frame {
        if (self.timing) {
            self.waitAll();
            self.collectPassTimes();
            if (!self.slot_ready) {
                self.slots[self.slot_index].staging_head = 0;
                self.slot_ready = true;
            }
        } else {
            self.ensureSlotReady();
        }
        const window: CGSize = .{ .w = @floatFromInt(self.width), .h = @floatFromInt(self.height) };
        if (self.layer != null and !std.meta.eql(msg(CGSize, self.layer, "drawableSize", .{}), window)) msg(void, self.layer, "setDrawableSize:", .{window});
        if (self.layer == null or self.pairs) {
            if (self.target == null or msg(usize, self.target, "width", .{}) != self.width or msg(usize, self.target, "height", .{}) != self.height) {
                if (self.target != null) self.destroyTexture(self.target);
                self.target = try self.createTexture(.{ .width = self.width, .height = self.height, .format = .bgra8_unorm, .usage = .{ .render_target = true } });
            }
            const pool = objc_autoreleasePoolPush();
            const cmd = msg(Id, self.queue, "commandBuffer", .{});
            self.active_cmd = cmd;
            self.flushPendingToActive();
            return .{ .device = self, .pool = pool, .drawable = null, .texture = self.target, .cmd = cmd };
        }
        const pool = objc_autoreleasePoolPush();
        const drawable = msg(Id, self.layer, "nextDrawable", .{}) orelse {
            objc_autoreleasePoolPop(pool);
            return null; // window hidden or minimised
        };
        const cmd = msg(Id, self.queue, "commandBuffer", .{});
        self.active_cmd = cmd;
        self.flushPendingToActive();
        return .{ .device = self, .pool = pool, .drawable = drawable, .texture = msg(Id, drawable, "texture", .{}), .cmd = cmd };
    }

    /// Copies `texture` onto the window's next image, to be shown once that is done and the image before it has been up for `seconds`.
    fn show(self: *Device, texture: Texture, seconds: f64) void {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);
        const drawable = msg(Id, self.layer, "nextDrawable", .{}) orelse {
            self.pairs = false; // hidden or minimised, which `beginFrame` has to notice
            return;
        };
        const cmd = msg(Id, self.queue, "commandBuffer", .{});
        const blit = msg(Id, cmd, "blitCommandEncoder", .{});
        msg(void, blit, "copyFromTexture:toTexture:", .{ texture, msg(Id, drawable, "texture", .{}) });
        msg(void, blit, "endEncoding", .{});
        if (seconds > 0) msg(void, cmd, "presentDrawable:afterMinimumDuration:", .{ drawable, seconds }) else msg(void, cmd, "presentDrawable:", .{drawable});
        msg(void, cmd, "commit", .{});
    }

    pub fn readback(self: *Device) ?[]const u8 {
        if (self.pending == null) return null;
        const st = msg(usize, self.pending, "status", .{});
        if (st == status_error) {
            logCommandError(self.pending);
            release(self.pending);
            self.pending = null;
            return null;
        }
        if (st != status_completed) return null;
        release(self.pending);
        self.pending = null;
        return msg([*]const u8, self.staging, "contents", .{})[0..self.pending_len];
    }

    pub fn gpuTime(self: *Device) ?f64 {
        const time = self.time;
        self.time = null;
        return time;
    }

    pub fn timePasses(self: *Device, on: bool) void {
        self.timing = on;
    }

    /// How many frames before the last one begun `passTimes` tells of.
    pub const pass_lag = 1;

    pub fn passTimes(self: *Device) ?[]const f64 {
        const len = self.pass_times_len orelse return null;
        self.pass_times_len = null;
        return self.pass_times[0..len];
    }

    /// The last frame's pass times, once `waitAll` has seen its last command buffer finish, so all of them have.
    fn collectPassTimes(self: *Device) void {
        if (self.pass_count == 0) return;
        const cmds = self.pass_cmds[0..self.pass_count];
        for (cmds, self.pass_times[0..cmds.len]) |cmd, *t| t.* = msg(f64, cmd, "GPUEndTime", .{}) - msg(f64, cmd, "GPUStartTime", .{});
        self.time = msg(f64, cmds[cmds.len - 1], "GPUEndTime", .{}) - msg(f64, cmds[0], "GPUStartTime", .{});
        for (cmds) |cmd| release(cmd);
        self.pass_times_len = cmds.len;
        self.pass_count = 0;
    }

    /// Waits for `slots[slot_index]` (the frame from `max_frames` ago) to finish and collects its GPU time.
    fn ensureSlotReady(self: *Device) void {
        if (self.slot_ready) return;
        // Timed frames all use this slot and leave it no `cmd`: the last one may still be copying from the page begun again here.
        if (self.timing) self.waitAll();
        const slot = &self.slots[self.slot_index];
        if (slot.cmd != null) {
            msg(void, slot.cmd, "waitUntilCompleted", .{});
            const st = msg(usize, slot.cmd, "status", .{});
            if (st == status_error) logCommandError(slot.cmd);
            if (!self.timing and st == status_completed)
                self.time = msg(f64, slot.cmd, "GPUEndTime", .{}) - msg(f64, slot.cmd, "GPUStartTime", .{});
            release(slot.cmd);
            slot.cmd = null;
        }
        slot.staging_head = 0;
        self.slot_ready = true;
    }

    fn waitAll(self: *Device) void {
        for (&self.slots) |*slot| {
            if (slot.cmd != null) {
                msg(void, slot.cmd, "waitUntilCompleted", .{});
                if (!self.timing and msg(usize, slot.cmd, "status", .{}) == status_completed)
                    self.time = msg(f64, slot.cmd, "GPUEndTime", .{}) - msg(f64, slot.cmd, "GPUStartTime", .{});
                release(slot.cmd);
                slot.cmd = null;
            }
        }
        if (self.pass_count > 0) msg(void, self.pass_cmds[self.pass_count - 1], "waitUntilCompleted", .{});
    }

    // A full staging page used to force a synchronous submission per remaining mip.
    // The active command buffer retains previous pages until the copies complete.
    fn stageOffset(self: *Device, slot: *FrameSlot, len: usize, alignment: usize) ?usize {
        if (len > frame_staging_size / 2) return null;
        const head = std.mem.alignForward(usize, slot.staging_head, alignment);
        if (self.ensureFrameStaging(slot, head + len)) return head;
        std.debug.assert(self.active_cmd != null and self.pending_copy_count == 0);
        const next = msg(Id, self.device, "newBufferWithLength:options:", .{ @as(usize, frame_staging_size), storage_shared }) orelse return null;
        release(slot.staging);
        slot.staging = next;
        slot.staging_size = frame_staging_size;
        slot.staging_ptr = msg([*]u8, next, "contents", .{});
        return 0;
    }

    fn ensureFrameStaging(self: *Device, slot: *FrameSlot, needed: usize) bool {
        if (needed <= slot.staging_size) return true;
        if (slot.staging != null) return false;
        const alloc_size = @max(frame_staging_size, needed);
        slot.staging = msg(Id, self.device, "newBufferWithLength:options:", .{ alloc_size, storage_shared }) orelse return false;
        slot.staging_ptr = msg([*]u8, slot.staging, "contents", .{});
        slot.staging_size = alloc_size;
        return true;
    }

    fn openBlit(self: *Device) Id {
        if (self.active_blit == null) self.active_blit = msg(Id, self.active_cmd, "blitCommandEncoder", .{});
        return self.active_blit;
    }

    fn flushBlit(self: *Device) void {
        if (self.active_blit != null) {
            msg(void, self.active_blit, "endEncoding", .{});
            self.active_blit = null;
        }
    }

    fn flushPendingToActive(self: *Device) void {
        if (self.pending_copy_count == 0) return;
        const slot = &self.slots[self.slot_index];
        const blit = self.openBlit();
        for (self.pending_copies[0..self.pending_copy_count]) |c| {
            msg(void, blit, "copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:", .{ slot.staging, c.src_offset, c.dst, c.dst_offset, c.len });
        }
        self.pending_copy_count = 0;
    }

    fn flushPendingSync(self: *Device) void {
        if (self.pending_copy_count == 0) return;
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);
        self.waitAll();
        const slot = &self.slots[self.slot_index];
        const cmd = msg(Id, self.queue, "commandBuffer", .{});
        const blit = msg(Id, cmd, "blitCommandEncoder", .{});
        for (self.pending_copies[0..self.pending_copy_count]) |c| {
            msg(void, blit, "copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:", .{ slot.staging, c.src_offset, c.dst, c.dst_offset, c.len });
        }
        msg(void, blit, "endEncoding", .{});
        msg(void, cmd, "commit", .{});
        msg(void, cmd, "waitUntilCompleted", .{});
        self.pending_copy_count = 0;
        slot.staging_head = 0;
    }

    fn uploadBufferSync(self: *Device, buffer: Buffer, dst_off: usize, data: []const u8) void {
        const pool = objc_autoreleasePoolPush();
        defer objc_autoreleasePoolPop(pool);
        const src = self.uploadStagingFor(data.len);
        @memcpy(msg([*]u8, src, "contents", .{})[0..data.len], data);
        const cmd = msg(Id, self.queue, "commandBuffer", .{});
        const blit = msg(Id, cmd, "blitCommandEncoder", .{});
        msg(void, blit, "copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:", .{ src, @as(usize, 0), buffer, dst_off, data.len });
        msg(void, blit, "endEncoding", .{});
        msg(void, cmd, "commit", .{});
        msg(void, cmd, "waitUntilCompleted", .{});
    }

    fn own(self: *Device, obj: Id) Id {
        msg(void, self.owned, "addObject:", .{obj});
        release(obj);
        return obj;
    }

    /// Returns the readback staging buffer, grown to at least `len` bytes.
    fn stagingFor(self: *Device, len: usize) Id {
        if (self.staging_size < len) {
            release(self.staging); // a frame still copying into it keeps it alive
            self.staging = msg(Id, self.device, "newBufferWithLength:options:", .{ len, storage_shared });
            self.staging_size = len;
        }
        return self.staging;
    }

    /// Returns the upload staging buffer, grown to at least `len` bytes.
    fn uploadStagingFor(self: *Device, len: usize) Id {
        if (self.upload_staging_size < len) {
            release(self.upload_staging);
            self.upload_staging = msg(Id, self.device, "newBufferWithLength:options:", .{ len, storage_shared });
            self.upload_staging_size = len;
        }
        return self.upload_staging;
    }
};

pub const Frame = struct {
    device: *Device,
    pool: Id,
    /// Null on an offscreen device.
    drawable: Id,
    /// The image this frame draws to: the drawable's texture, or `Device.target`.
    texture: Id,
    cmd: Id,
    read: union(enum) { none, pixels, texture: Texture, buffer: struct { buffer: Buffer, offset: usize, size: usize } } = .none,
    /// Whether `cmd` holds a pass yet.
    begun: bool = false,

    pub fn beginRaw(self: *Frame) RawPass {
        self.device.flushBlit();
        self.split();
        return .{ .commands = self.cmd };
    }

    pub fn buildRayScene(_: *Frame, _: RayScene, _: []const gpu.RayInstance) void {}

    pub fn beginComputePass(self: *Frame) ComputePass {
        self.device.flushBlit();
        self.split();
        return .{ .enc = msg(Id, self.cmd, "computeCommandEncoder", .{}) };
    }

    /// While the device times passes, commits the command buffer holding the last pass and starts another.
    fn split(self: *Frame) void {
        const d = self.device;
        defer self.begun = true;
        if (!d.timing or !self.begun or d.pass_count + 1 >= max_timed_passes) return;
        self.commitTimed();
        self.cmd = msg(Id, d.queue, "commandBuffer", .{});
        d.active_cmd = self.cmd;
    }

    fn commitTimed(self: *Frame) void {
        const d = self.device;
        msg(void, self.cmd, "commit", .{});
        d.pass_cmds[d.pass_count] = msg(Id, self.cmd, "retain", .{});
        d.pass_count += 1;
    }

    /// Metal orders passes of one command buffer and tracks the textures and buffers they share.
    pub fn beginRenderPass(self: *Frame, desc: gpu.RenderPassDesc) RenderPass {
        self.device.flushBlit();
        self.split();
        const pass = msg(Id, class("MTLRenderPassDescriptor"), "renderPassDescriptor", .{});
        if (desc.color) |target| {
            const color = colorAttachment0(pass);
            msg(void, color, "setTexture:", .{target.texture orelse self.texture});
            msg(void, color, "setLevel:", .{@as(usize, target.level)});
            msg(void, color, "setSlice:", .{@as(usize, target.layer)});
            msg(void, color, "setLoadAction:", .{loadAction(target.load)});
            msg(void, color, "setStoreAction:", .{store_store});
            const c = target.clear;
            msg(void, color, "setClearColor:", .{MTLClearColor{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] }});
        }
        if (desc.depth) |d| {
            const depth = msg(Id, pass, "depthAttachment", .{});
            msg(void, depth, "setTexture:", .{d.texture});
            msg(void, depth, "setSlice:", .{@as(usize, d.layer)});
            msg(void, depth, "setLoadAction:", .{loadAction(d.load)});
            msg(void, depth, "setStoreAction:", .{store_store});
            msg(void, depth, "setClearDepth:", .{@as(f64, d.clear)});
        }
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

    pub fn readTexture(self: *Frame, texture: Texture) void {
        self.read = .{ .texture = texture };
    }

    pub fn present(self: *Frame) void {
        self.finish();
        const d = self.device;
        if (!d.pairs) return;
        d.pairs = false;
        if (self.drawable == null) d.show(self.texture, 0);
    }

    /// Instead of `present`: shows `made` as soon as the frame is drawn and the frame's own picture `seconds` later. The first of
    /// such frames is shown alone.
    pub fn presentAfter(self: *Frame, made: Texture, seconds: f64) void {
        self.finish();
        const d = self.device;
        if (!d.pairs) {
            d.pairs = d.layer != null;
            // Copied into from now on, not drawn into.
            if (d.pairs) msg(void, d.layer, "setFramebufferOnly:", .{false});
            return;
        }
        // The card is at work on the frame by now, so nothing is lost by waiting here for the screen to give its images back.
        d.show(made, 0);
        d.show(self.texture, seconds);
    }

    fn finish(self: *Frame) void {
        const d = self.device;
        d.flushBlit();
        if (self.read != .none) {
            if (d.pending != null) msg(void, d.pending, "waitUntilCompleted", .{});
            const blit = msg(Id, self.cmd, "blitCommandEncoder", .{});
            d.pending_len = switch (self.read) {
                .none => unreachable,
                .buffer => |r| len: {
                    msg(void, blit, "copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:", .{ r.buffer, r.offset, d.stagingFor(r.size), @as(usize, 0), r.size });
                    break :len r.size;
                },
                .pixels, .texture => len: {
                    const texture = if (self.read == .texture) self.read.texture else self.texture;
                    const w = msg(usize, texture, "width", .{});
                    const h = msg(usize, texture, "height", .{});
                    const texel: usize = if (msg(usize, texture, "pixelFormat", .{}) == pixel_rgba16_float) 8 else 4;
                    msg(void, blit, "copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:", .{
                        texture, @as(usize, 0), @as(usize, 0), MTLOrigin{ .x = 0, .y = 0, .z = 0 }, MTLSize{ .w = w, .h = h, .d = 1 }, d.stagingFor(w * h * texel), @as(usize, 0), w * texel, w * h * texel,
                    });
                    break :len w * h * texel;
                },
            };
            msg(void, blit, "endEncoding", .{});
            release(d.pending);
            d.pending = msg(Id, self.cmd, "retain", .{});
        }
        if (self.drawable != null) msg(void, self.cmd, "presentDrawable:", .{self.drawable});
        if (d.timing) {
            // The next beginFrame takes this frame's times, total included.
            self.commitTimed();
        } else {
            msg(void, self.cmd, "commit", .{});
            const slot = &d.slots[d.slot_index];
            release(slot.cmd);
            slot.cmd = msg(Id, self.cmd, "retain", .{});
            d.slot_index = (d.slot_index + 1) % max_frames;
        }
        d.slot_ready = false;
        d.active_cmd = null;
        objc_autoreleasePoolPop(self.pool);
    }
};

/// Metal keeps what passes share in order by itself.
pub const RawPass = struct {
    commands: Id,

    pub fn end(_: *RawPass) void {}
};

pub const ComputePass = struct {
    enc: Id,
    workgroup_size: usize = 0,

    pub fn setPipeline(self: *ComputePass, pipeline: ComputePipeline) void {
        msg(void, self.enc, "setComputePipelineState:", .{pipeline.state});
        self.workgroup_size = pipeline.workgroup_size;
    }

    pub fn setBindGroup(self: *ComputePass, group: BindGroup) void {
        bind(self.enc, group, &.{.{ "setBuffer:offset:atIndex:", "setTexture:atIndex:", "setSamplerState:atIndex:" }});
    }

    pub fn dispatch(self: *ComputePass, groups: u32) void {
        msg(void, self.enc, "dispatchThreadgroups:threadsPerThreadgroup:", .{ MTLSize{ .w = groups, .h = 1, .d = 1 }, MTLSize{ .w = self.workgroup_size, .h = 1, .d = 1 } });
    }

    pub fn dispatchIndirect(self: *ComputePass, args: Buffer, offset: u64) void {
        msg(void, self.enc, "dispatchThreadgroupsWithIndirectBuffer:indirectBufferOffset:threadsPerThreadgroup:", .{ args, @as(usize, @intCast(offset)), MTLSize{ .w = self.workgroup_size, .h = 1, .d = 1 } });
    }

    pub fn end(self: *ComputePass) void {
        msg(void, self.enc, "endEncoding", .{});
    }
};

pub const RenderPass = struct {
    enc: Id,
    index_buffer: Id = null,
    is_mesh: bool = false,
    mesh_workgroup_size: usize = 64,

    pub fn setPipeline(self: *RenderPass, pipeline: RenderPipeline) void {
        msg(void, self.enc, "setRenderPipelineState:", .{pipeline.state});
        msg(void, self.enc, "setDepthStencilState:", .{pipeline.depth});
        msg(void, self.enc, "setCullMode:", .{pipeline.cull});
        msg(void, self.enc, "setDepthBias:slopeScale:clamp:", .{ pipeline.bias, pipeline.slope_bias, @as(f32, 0) });
        self.is_mesh = pipeline.mesh;
        self.mesh_workgroup_size = pipeline.workgroup_size;
    }

    pub fn setBindGroup(self: *RenderPass, group: BindGroup) void {
        if (self.is_mesh) {
            bind(self.enc, group, &.{
                .{ "setMeshBuffer:offset:atIndex:", "setMeshTexture:atIndex:", "setMeshSamplerState:atIndex:" },
                .{ "setFragmentBuffer:offset:atIndex:", "setFragmentTexture:atIndex:", "setFragmentSamplerState:atIndex:" },
            });
            return;
        }
        // Slang's Metal output declares the resources on the fragment function too.
        bind(self.enc, group, &.{
            .{ "setVertexBuffer:offset:atIndex:", "setVertexTexture:atIndex:", "setVertexSamplerState:atIndex:" },
            .{ "setFragmentBuffer:offset:atIndex:", "setFragmentTexture:atIndex:", "setFragmentSamplerState:atIndex:" },
        });
    }

    pub fn setVertexBuffer(self: *RenderPass, buffer: Buffer) void {
        msg(void, self.enc, "setVertexBuffer:offset:atIndex:", .{ buffer, @as(usize, 0), @as(usize, vertex_buffer_index) });
    }

    pub fn setIndexBuffer(self: *RenderPass, buffer: Buffer) void {
        self.index_buffer = buffer;
    }

    pub fn draw(self: *RenderPass, vertex_count: u32, instance_count: u32) void {
        msg(void, self.enc, "drawPrimitives:vertexStart:vertexCount:instanceCount:", .{ primitive_triangle, @as(usize, 0), @as(usize, vertex_count), @as(usize, instance_count) });
    }

    pub fn drawIndexedIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        msg(void, self.enc, "drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:", .{
            primitive_triangle, index_uint32, self.index_buffer, @as(usize, 0), args, @as(usize, @intCast(offset)),
        });
    }

    pub fn drawMeshTasksIndirect(self: *RenderPass, args: Buffer, offset: u64) void {
        msg(void, self.enc, "drawMeshThreadgroupsWithIndirectBuffer:indirectBufferOffset:threadsPerObjectThreadgroup:threadsPerMeshThreadgroup:", .{
            args,
            @as(usize, @intCast(offset)),
            MTLSize{ .w = 1, .h = 1, .d = 1 },
            MTLSize{ .w = self.mesh_workgroup_size, .h = 1, .d = 1 },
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

/// Slang's Metal output numbers buffers, textures and samplers separately, each in declaration order.
/// `stages` holds, per shader stage, the selectors that bind a buffer, a texture and a sampler.
fn bind(enc: Id, group: BindGroup, comptime stages: []const [3][:0]const u8) void {
    var slots: [4]usize = @splat(0);
    for (group.resources[0..group.len]) |resource| {
        const kind = @backingInt(resource);
        inline for (stages) |s| switch (resource) {
            .buffer => |b| msg(void, enc, s[0], .{ b, @as(usize, 0), slots[kind] }),
            .texture => |t| msg(void, enc, s[1], .{ t, slots[kind] }),
            .sampler => |x| msg(void, enc, s[2], .{ x, slots[kind] }),
            .rays => unreachable, // no scene of them can be made
        };
        slots[kind] += 1;
    }
}

/// MTLCompareFunction.
fn compareFunction(c: gpu.CompareFunction) usize {
    return switch (c) {
        .less => 1,
        .less_equal => 3,
        .greater => 4,
        .greater_equal => 6,
        .always => 7,
    };
}

/// MTLSamplerMinMagFilter.
fn filter(mode: gpu.FilterMode) usize {
    return switch (mode) {
        .nearest => 0,
        .linear => 1,
    };
}

fn pixelFormat(format: gpu.TextureFormat) usize {
    return switch (format) {
        .bgra8_unorm => pixel_bgra8_unorm,
        .rgba8_unorm => pixel_rgba8_unorm,
        .rgba8_unorm_srgb => pixel_rgba8_unorm_srgb,
        .rgba16_float => pixel_rgba16_float,
        .rg16_float => pixel_rg16_float,
        .r32_float => pixel_r32_float,
        .r32_uint => pixel_r32_uint,
        .r16_uint => pixel_r16_uint,
        .depth32_float => pixel_depth32_float,
        .bc7_rgba_unorm => pixel_bc7_rgba_unorm,
        .bc7_rgba_unorm_srgb => pixel_bc7_rgba_unorm_srgb,
        .bc5_rg_unorm => pixel_bc5_rg_unorm,
    };
}

fn loadAction(op: gpu.LoadOp) usize {
    return switch (op) {
        .clear => load_clear,
        .load => load_load,
    };
}

fn setBlend(attachment: Id, blend: gpu.Blend) void {
    if (blend == .none) return;
    // MTLBlendFactor: zero 0, one 1, source alpha 4, one minus source alpha 5. MTLBlendOperation: add 0, max 4.
    const factors: [4]usize = if (blend == .over) .{ 4, 5, 0, 1 } else .{ 1, 1, 1, 1 };
    msg(void, attachment, "setBlendingEnabled:", .{true});
    msg(void, attachment, "setSourceRGBBlendFactor:", .{factors[0]});
    msg(void, attachment, "setDestinationRGBBlendFactor:", .{factors[1]});
    msg(void, attachment, "setSourceAlphaBlendFactor:", .{factors[2]});
    msg(void, attachment, "setDestinationAlphaBlendFactor:", .{factors[3]});
    if (blend == .add) msg(void, attachment, "setAlphaBlendOperation:", .{@as(usize, 4)});
}

fn colorAttachment0(descriptor: Id) Id {
    return msg(Id, msg(Id, descriptor, "colorAttachments", .{}), "objectAtIndexedSubscript:", .{@as(usize, 0)});
}

fn release(obj: Id) void {
    if (obj != null) msg(void, obj, "release", .{});
}

fn logCommandError(cmd: Id) void {
    const err = msg(Id, cmd, "error", .{});
    if (err != null) {
        const text = msg([*:0]const u8, msg(Id, err, "localizedDescription", .{}), "UTF8String", .{});
        std.log.err("metal: command buffer failed: {s}", .{text});
    } else {
        std.log.err("metal: command buffer failed (unknown error)", .{});
    }
}

fn check(obj: Id, err: Id) !Id {
    if (obj != null) return obj;
    const text = msg([*:0]const u8, msg(Id, err, "localizedDescription", .{}), "UTF8String", .{});
    std.log.err("metal: {s}", .{text});
    return error.Metal;
}
