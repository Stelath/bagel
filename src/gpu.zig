//! The GPU interface: one backend per build, chosen at compile time (see `-Dgpu` in build.zig).
//!
//! The interface is modelled on WebGPU's objects so the browser backend maps onto it directly.
//! Each backend file (src/gpu/<name>/<name>.zig) exports the declarations listed in `required`
//! below; `backend` fails the build with a clear message if one is missing. The descriptor types
//! in this file are shared by every backend.
//!
//! Every backend must export:
//!
//! Types (handles are cheap to copy and passed by value):
//!   Device          the GPU, its queue and the window surface.
//!   Buffer          GPU memory created with a `BufferUsage`.
//!   Texture         a depth texture (the only kind this milestone uses).
//!   ShaderModule    one compiled Slang file.
//!   RenderPipeline  vertex and fragment entry points plus fixed state.
//!   ComputePipeline one compute entry point.
//!   BindGroup       an ordered list of buffers, bound at indices 0..n in Slang declaration order.
//!   Frame           one frame's commands, from `Device.beginFrame` to `Frame.present`.
//!   ComputePass     a compute pass inside a frame.
//!   RenderPass      the render pass of a frame, drawing into the window surface.
//!
//! Device:
//!   init(window: *sdl.SDL_Window) !Device on desktop, init() !Device in the browser.
//!   deinit(*Device) void   destroys the device and every object created from it; objects are never destroyed one by one.
//!   size(*const Device) [2]u32   the surface size in pixels, fixed for the device's lifetime.
//!   colorFormat(*const Device) TextureFormat   the surface's format, for `RenderPipelineDesc.color_format` and `readPixels`.
//!   createBuffer(*Device, BufferDesc) !Buffer   contents start undefined.
//!   writeBuffer(*Device, Buffer, offset: u64, data: []const u8) void
//!       copies `data` now; every frame presented after the call sees it. May wait for earlier frames to finish.
//!       Offset and length are multiples of 4. The buffer needs `copy_dst`.
//!   createDepthTexture(*Device, width: u32, height: u32) !Texture   format `depth32_float`.
//!   createShaderModule(*Device, code: []const u8) !ShaderModule
//!       `code` is `@embedFile("shaders/<name>")`: Metal source, SPIR-V words or WGSL, per backend.
//!   createRenderPipeline(*Device, RenderPipelineDesc) !RenderPipeline
//!   createComputePipeline(*Device, ComputePipelineDesc) !ComputePipeline
//!   createBindGroup(*Device, pipeline: anytype, buffers: []const Buffer) !BindGroup
//!       `pipeline` is a RenderPipeline or ComputePipeline; buffers[i] is binding i of its `bindings`.
//!       Each buffer is bound whole.
//!   beginFrame(*Device) !?Frame   null when there is no surface image to draw to (window hidden); skip the frame.
//!       Waits for the GPU as needed so at most a backend-chosen number of frames are in flight.
//!   readback(*Device) ?[]const u8
//!       the result of the last `Frame.readBuffer` or `Frame.readPixels` once the GPU has produced it, else null.
//!       Never blocks. Returns the result once; the slice stays valid until the next request or `beginFrame`.
//!   gpuTime(*Device) ?f64
//!       seconds the GPU spent on a recently finished frame, from the start of its first pass to the end of its last.
//!       Never blocks. Returns each frame's time at most once and may skip frames; null when there is no new time
//!       or the backend cannot time frames.
//!
//! Frame:
//!   beginComputePass(*Frame) ComputePass   any number per frame, all before the render pass.
//!   beginRenderPass(*Frame, RenderPassDesc) RenderPass   at most one per frame, into the surface image.
//!   readBuffer(*Frame, Buffer, offset: u64, size: u64) void
//!       after this frame's passes, copies the range for `Device.readback`. The buffer needs `copy_src`.
//!       Offset and size are multiples of 4. A new request (buffer or pixels) replaces a pending one.
//!   readPixels(*Frame) void
//!       after this frame's passes, copies the surface image for `Device.readback`: width * height
//!       4-byte pixels in `colorFormat`, rows top to bottom, no padding.
//!   present(*Frame) void   submits the frame's commands and shows the image. The Frame is unusable afterwards.
//!
//! ComputePass:
//!   setPipeline(*ComputePass, ComputePipeline) void
//!   setBindGroup(*ComputePass, BindGroup) void
//!   dispatch(*ComputePass, groups: u32) void   `groups` workgroups along x (y and z are 1).
//!   end(*ComputePass) void
//!   Writes in one compute pass are visible to later passes, including indirect arguments and vertex-stage reads.
//!
//! RenderPass:
//!   setPipeline(*RenderPass, RenderPipeline) void
//!   setBindGroup(*RenderPass, BindGroup) void   visible to the vertex and fragment stages.
//!   setVertexBuffer(*RenderPass, Buffer) void   vertex buffer slot 0, described by `RenderPipelineDesc.vertex`.
//!   setIndexBuffer(*RenderPass, Buffer) void   32-bit indices.
//!   drawIndexedIndirect(*RenderPass, args: Buffer, offset: u64) void   reads a `DrawArgs` from `args` at `offset`.
//!   end(*RenderPass) void
//!
//! Conventions shared by every backend:
//!   Clip space is right-handed with Y up and depth 0..1, as in WebGPU; Vulkan flips Y with its viewport.
//!   Front faces wind counter-clockwise in that clip space.
//!   Indirect draw arguments are five u32s: index count, instance count, first index, base vertex (i32), first instance.

const std = @import("std");

pub const backend = checked(switch (@import("build_options").gpu) {
    .metal => @import("gpu/metal/metal.zig"),
    .vulkan => @import("gpu/vulkan/vulkan.zig"),
    .webgpu => @import("gpu/webgpu/webgpu.zig"),
});

pub const Device = backend.Device;
pub const Buffer = backend.Buffer;
pub const Texture = backend.Texture;
pub const ShaderModule = backend.ShaderModule;
pub const RenderPipeline = backend.RenderPipeline;
pub const ComputePipeline = backend.ComputePipeline;
pub const BindGroup = backend.BindGroup;
pub const Frame = backend.Frame;
pub const ComputePass = backend.ComputePass;
pub const RenderPass = backend.RenderPass;

pub const BufferUsage = packed struct(u32) {
    vertex: bool = false,
    index: bool = false,
    uniform: bool = false,
    storage: bool = false,
    indirect: bool = false,
    copy_src: bool = false,
    copy_dst: bool = false,
    _: u25 = 0,
};

pub const BufferDesc = struct {
    size: u64,
    usage: BufferUsage,
};

pub const TextureFormat = enum { bgra8_unorm, rgba8_unorm, depth32_float };

pub const VertexFormat = enum { float32x3 };

pub const VertexAttribute = struct {
    format: VertexFormat,
    offset: u32,
    /// The Slang input's position in its vertex input struct, from 0.
    location: u32,
};

/// One interleaved vertex buffer in slot 0, stepped per vertex.
pub const VertexLayout = struct {
    stride: u32,
    attributes: []const VertexAttribute,
};

pub const CompareFunction = enum { greater, less, always };

pub const CullMode = enum { none, front, back };

/// What a binding index holds, so backends that need layouts (Vulkan) can build them without reflection.
pub const Binding = enum { uniform, storage };

pub const DepthState = struct {
    format: TextureFormat = .depth32_float,
    compare: CompareFunction,
    write: bool,
};

pub const RenderPipelineDesc = struct {
    module: ShaderModule,
    vertex_entry: [:0]const u8,
    fragment_entry: [:0]const u8,
    vertex: VertexLayout,
    color_format: TextureFormat,
    depth: DepthState,
    cull_mode: CullMode,
    /// The shader's buffers in declaration order; binding i is `bindings[i]`.
    bindings: []const Binding,
};

pub const ComputePipelineDesc = struct {
    module: ShaderModule,
    entry: [:0]const u8,
    /// Must equal the shader's [numthreads(x, 1, 1)]; Metal cannot read it from the shader.
    workgroup_size: u32,
    bindings: []const Binding,
};

pub const RenderPassDesc = struct {
    clear_color: [4]f64,
    depth: Texture,
    clear_depth: f32,
};

const required = .{
    .{ "Device", .{ "init", "deinit", "size", "colorFormat", "createBuffer", "writeBuffer", "createDepthTexture", "createShaderModule", "createRenderPipeline", "createComputePipeline", "createBindGroup", "beginFrame", "readback", "gpuTime" } },
    .{ "Buffer", .{} },
    .{ "Texture", .{} },
    .{ "ShaderModule", .{} },
    .{ "RenderPipeline", .{} },
    .{ "ComputePipeline", .{} },
    .{ "BindGroup", .{} },
    .{ "Frame", .{ "beginComputePass", "beginRenderPass", "readBuffer", "readPixels", "present" } },
    .{ "ComputePass", .{ "setPipeline", "setBindGroup", "dispatch", "end" } },
    .{ "RenderPass", .{ "setPipeline", "setBindGroup", "setVertexBuffer", "setIndexBuffer", "drawIndexedIndirect", "end" } },
};

fn checked(comptime B: type) type {
    const name = @tagName(@import("build_options").gpu);
    inline for (required) |entry| {
        const type_name = entry[0];
        if (!@hasDecl(B, type_name))
            @compileError("gpu backend '" ++ name ++ "' does not implement the GPU interface: missing `" ++ type_name ++ "` (see src/gpu.zig)");
        inline for (entry[1]) |decl| {
            if (!@hasDecl(@field(B, type_name), decl))
                @compileError("gpu backend '" ++ name ++ "' does not implement the GPU interface: missing `" ++ type_name ++ "." ++ decl ++ "` (see src/gpu.zig)");
        }
    }
    return B;
}
