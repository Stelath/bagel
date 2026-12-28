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
//!   Device          the GPU, its queue and the window surface, or an offscreen colour texture (see `init`).
//!   Buffer          GPU memory created with a `BufferUsage`.
//!   Texture         a 2D texture, 2D texture array or 3D texture with a mip chain, sampled or read by shaders, written by compute,
//!                   drawn into, or read back.
//!   Sampler         how a shader filters and wraps a texture.
//!   ShaderModule    one compiled Slang file.
//!   RenderPipeline  vertex and fragment entry points plus fixed state.
//!   ComputePipeline one compute entry point.
//!   BindGroup       an ordered list of buffers, textures and samplers, bound at indices 0..n in Slang declaration order.
//!   Frame           one frame's commands, from `Device.beginFrame` to `Frame.present`.
//!   ComputePass     a compute pass inside a frame.
//!   RenderPass      a render pass inside a frame, drawing into the targets its `RenderPassDesc` names.
//!
//! Device:
//!   init(window: ?*sdl.SDL_Window) !Device on desktop, init() !Device in the browser.
//!       With a window, the surface is the window's: frames are drawn into its drawable or swapchain image and
//!       `present` shows them. With null (desktop only) the device is offscreen: it needs no window and no display,
//!       never acquires a drawable or swapchain image and shows nothing; the surface is a colour texture the device
//!       owns, `offscreen_size` pixels until `resize`, and `present` only submits. Everything else here holds for
//!       both, readbacks, `gpuTime` and `resize` included, and `beginFrame` never returns null. Offscreen Vulkan
//!       needs SDL's video subsystem initialised, on any driver, to load the Vulkan library.
//!   deinit(*Device) void   destroys the device and every object created from it; only textures are ever destroyed one by one.
//!   size(*const Device) [2]u32   the surface size in pixels: the window's at `init`, then as last set by `resize`.
//!   resize(*Device, width: u32, height: u32) void
//!       the surface is `width` x `height` pixels from the next `beginFrame` on, whatever the window's size and the
//!       screen's pixel density; `size` returns it at once. The entry point calls it when the window's drawable size
//!       changes, or once for `--size`. Both are at least 1. Textures the caller made at the old size are its own to rebuild.
//!   colorFormat(*const Device) TextureFormat   the surface's format, for `RenderPipelineDesc.color_format` and `readPixels`.
//!   supports(*const Device, TextureFormat) bool   whether textures of the format can be made and sampled: every
//!       format but the block-compressed ones always.
//!   createBuffer(*Device, BufferDesc) !Buffer   contents start undefined.
//!   writeBuffer(*Device, Buffer, offset: u64, data: []const u8) void
//!       copies `data` now; every frame presented after the call sees it. May wait for earlier frames to finish.
//!       Offset and length are multiples of 4. The buffer needs `copy_dst`.
//!   destroyBuffer(*Device, Buffer) void   frees the buffer now; frames already submitted may still use it, the one
//!       being recorded may not.
//!   createTexture(*Device, TextureDesc) !Texture   contents start undefined. A depth texture is
//!       `.{ .width, .height, .format = .depth32_float, .usage = .{ .render_target = true } }`, with `.sampled = true`
//!       also when a later pass reads it; a colour texture that one pass draws into and a later pass reads is
//!       `.{ ..., .usage = .{ .render_target = true, .sampled = true } }`. A depth texture with `.dimension = .@"2d_array"`
//!       is drawn into one layer a pass (`DepthTarget.layer`) and sampled whole. What compute shaders write has `.storage`,
//!       one mip level and a format that is neither depth, compressed, `_srgb` nor `r16_uint`; a `.@"3d"` texture is filled by them alone.
//!   writeTexture(*Device, Texture, level: u32, layer: u32, data: []const u8) void
//!       copies `data` now into all of mip level `level` of layer `layer` (0 for `.@"2d"`); every frame presented
//!       after the call sees it. `data` is `dataSize(format, max(1, width >> level), max(1, height >> level))` bytes
//!       in the texture's format, rows of texels (or of 4x4 blocks) top to bottom, no padding. The texture needs
//!       `copy_dst` and a colour format. May wait for earlier frames to finish.
//!   destroyTexture(*Device, Texture) void   frees the texture now; frames already submitted may still use it. For
//!       textures rebuilt at run time, such as a depth texture that follows the surface size.
//!   mark(*Device) usize   a place in the order things are made, for `freeSince`.
//!   freeSince(*Device, usize) void   frees all that was made since that `mark`, by whoever made it: for a scene, or a check,
//!       that comes and goes whole. Nothing that stays may be made, or made anew at another size, in between.
//!   createSampler(*Device, SamplerDesc) !Sampler
//!   createShaderModule(*Device, code: []const u8) !ShaderModule
//!       `code` is `@embedFile("shaders/<name>")`: Metal source, SPIR-V words or WGSL, per backend.
//!   createRenderPipeline(*Device, RenderPipelineDesc) !RenderPipeline
//!   createComputePipeline(*Device, ComputePipelineDesc) !ComputePipeline
//!   createBindGroup(*Device, pipeline: anytype, resources: []const Resource) !BindGroup
//!       `pipeline` is a RenderPipeline or ComputePipeline; resources[i] is binding i of its `bindings` and of the
//!       kind that binding names: `.buffer` for `.uniform` and `.storage`, `.texture` for `.texture` and `.image`, `.sampler` for
//!       `.sampler`. Each buffer is bound whole, each texture with all its levels and layers. The group also binds to
//!       any other pipeline with the same `bindings` whose shader uses every one of them, such as a variant of the same
//!       shader built with a define.
//!   supportsRays(*const Device) bool   whether shaders can trace rays in hardware.
//!   createRayScene(*Device, meshes: []const RayMesh, capacity: u32) !RayScene
//!       builds what rays need of each mesh, whose buffers have `rays`; error.Unsupported without `supportsRays`. Bound as `.rays`.
//!   beginFrame(*Device) !?Frame   null when there is no surface image to draw to (window hidden); skip the frame.
//!       Windowed, it may also wait for the window system to free a drawable or swapchain image.
//!       Waits for the GPU as needed so at most a backend-chosen number of frames are in flight.
//!   readback(*Device) ?[]const u8
//!       the result of the last `Frame.readBuffer`, `readPixels` or `readTexture` once the GPU has produced it, else null.
//!       Never blocks. Returns the result once; the slice stays valid until the next request or `beginFrame`.
//!   gpuTime(*Device) ?f64
//!       seconds the GPU spent on a recently finished frame, from the start of its first pass to the end of its last.
//!       Never blocks. Returns each frame's time at most once and may skip frames; null when there is no new time
//!       or the backend cannot time frames.
//!   timePasses(*Device, on: bool) void
//!       for diagnostics: while on, frames are timed pass by pass for `passTimes`, which may slow them. A backend
//!       that cannot time passes ignores it.
//!   passTimes(*Device) ?[]const f64
//!       seconds the GPU spent on each pass of a recently finished frame begun while `timePasses` was on, in the
//!       order the passes were begun. Never blocks. Returns each frame's times at most once; the slice stays valid
//!       until the next `beginFrame`. Null when there are no new times or the backend cannot time passes.
//!   pass_lag: comptime_int
//!       how many frames before the last one begun `passTimes` tells of.
//!
//! Frame:
//!   buildRayScene(*Frame, RayScene, []const RayInstance) void
//!       places the scene's instances, all of them each time, for the passes begun after; between passes, at most its capacity.
//!   beginComputePass(*Frame) ComputePass
//!   beginRenderPass(*Frame, RenderPassDesc) RenderPass
//!       Any number of each per frame, one open at a time. Passes run in the order they were begun, and each sees
//!       what earlier passes of the frame wrote: storage buffers, indirect arguments and render targets alike.
//!   readBuffer(*Frame, Buffer, offset: u64, size: u64) void
//!       after this frame's passes, copies the range for `Device.readback`. The buffer needs `copy_src`.
//!       Offset and size are multiples of 4. A new request (buffer, pixels or texture) replaces a pending one.
//!   readPixels(*Frame) void
//!       after this frame's passes, copies the surface image for `Device.readback`: width * height
//!       4-byte pixels in `colorFormat`, rows top to bottom, no padding.
//!   readTexture(*Frame, Texture) void
//!       after this frame's passes, copies level 0 of layer 0 of a texture the caller made, as `readPixels` does the
//!       surface: width * height texels in its format (8 bytes for `rgba16_float`, else 4). The texture needs
//!       `copy_src` and a colour format other than `r16_uint`.
//!   present(*Frame) void   submits the frame's commands and shows the image, if windowed. The Frame is unusable afterwards.
//!
//! For packages that hand the picture to a vendor's library (src/steps.zig), and nobody else; not in the browser:
//!   Device.raw(*const Device) Raw   what such a library asks for: in Vulkan the instance, the physical device, the device,
//!       its queue and `vkGetInstanceProcAddr`; in Metal the MTLDevice.
//!   Device.wait(*Device) void   until the GPU has finished every frame submitted.
//!   Frame.beginRaw(*Frame) RawPass   a pass whose commands the package records itself, into `RawPass.commands`, a
//!       VkCommandBuffer or an MTLCommandBuffer. It sees what earlier passes wrote.
//!   RawPass.end(*RawPass) void   later passes see what it wrote.
//!   A Vulkan Texture has an `image` and a `view` of all of it; sampled ones are in SHADER_READ_ONLY_OPTIMAL, storage ones in
//!   GENERAL, and stay so. A Metal Texture is an MTLTexture, and `backend.msg` and `backend.class` call Objective-C.
//!
//! ComputePass:
//!   setPipeline(*ComputePass, ComputePipeline) void
//!   setBindGroup(*ComputePass, BindGroup) void
//!   dispatch(*ComputePass, groups: u32) void   `groups` workgroups along x (y and z are 1).
//!   dispatchIndirect(*ComputePass, args: Buffer, offset: u64) void
//!       reads the workgroups along x, y and z, three u32s, from `args` at `offset`, a multiple of 4. The buffer has `indirect`,
//!       and no pass writes it while it is read there.
//!   end(*ComputePass) void
//!   Writes in one compute pass, to buffers and textures, are visible to later passes, including indirect arguments and
//!   vertex-stage reads; dispatches of one pass do not wait for each other.
//!
//! RenderPass:
//!   setPipeline(*RenderPass, RenderPipeline) void
//!   setBindGroup(*RenderPass, BindGroup) void   visible to the vertex and fragment stages, textures and samplers included.
//!   setVertexBuffer(*RenderPass, Buffer) void   vertex buffer slot 0, described by `RenderPipelineDesc.vertex`.
//!   setIndexBuffer(*RenderPass, Buffer) void   32-bit indices.
//!   draw(*RenderPass, vertex_count: u32, instance_count: u32) void   no index buffer, vertices and instances from 0.
//!   drawIndexedIndirect(*RenderPass, args: Buffer, offset: u64) void   reads a `DrawArgs` from `args` at `offset`.
//!   end(*RenderPass) void
//!
//! Conventions shared by every backend:
//!   Clip space is right-handed with Y up and depth 0..1, as in WebGPU; Vulkan flips Y with its viewport.
//!   Front faces wind counter-clockwise in that clip space.
//!   Indirect draw arguments are five u32s: index count, instance count, first index, base vertex (i32), first instance.
//!   Binding indices count every kind together, in Slang declaration order: a shader declaring a ConstantBuffer, a
//!   Texture2DArray, a SamplerState and a StructuredBuffer has bindings 0, 1, 2 and 3, as in its WGSL and SPIR-V.
//!   A SamplerComparisonState is a `.sampler` and a DepthTexture2D or DepthTexture2DArray a `.texture`.
//!   (Slang's Metal output numbers buffers, textures and samplers separately, each in that order; the Metal backend
//!   counts them apart.) A `.@"2d"` texture binds to a Texture2D, a `.@"2d_array"` one to a Texture2DArray, a `.@"3d"` one to a Texture3D; an
//!   `r32_uint` or `r16_uint` texture binds to a Texture2D<uint> and is read with `Load`, never sampled.
//!   A render pass's viewport is its colour target: the surface, or the chosen level of the texture; in a pass with no
//!   colour target, its depth target.
//!   Clear values of an `r32_uint` target are converted to integers, so 4294967295 clears to 0xffffffff.
//!   Texture coordinates have (0, 0) at the top left of the first row `writeTexture` wrote.
//!   An `_srgb` texture is decoded to linear values when sampled.

const std = @import("std");

pub const backend = checked(switch (@import("build_options").gpu) {
    .metal => @import("gpu/metal/metal.zig"),
    .vulkan => @import("gpu/vulkan/vulkan.zig"),
    .webgpu => @import("gpu/webgpu/webgpu.zig"),
});

/// The shader an embedded `code` stands for: itself, or in a build with `-Dloose-shaders`, which embeds only names, the
/// file of that name in `shaders/` beside the executable. Kept for the run: a pipeline may be made at any time.
pub fn shaderCode(code: []const u8) ![]const u8 {
    if (!@import("build_options").loose_shaders) return code;
    const sdl = @import("sdl");
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = try std.fmt.bufPrintSentinel(&buffer, "{s}shaders/{s}", .{ sdl.SDL_GetBasePath() orelse return error.ShaderFile, code }, 0);
    var size: usize = 0;
    const file = sdl.SDL_LoadFile(path, &size) orelse {
        std.log.err("shader '{s}': {s}", .{ code, sdl.SDL_GetError() });
        return error.ShaderFile;
    };
    return @as([*]const u8, @ptrCast(file))[0..size];
}

pub const Device = backend.Device;
/// The surface size of an offscreen device until `resize`.
pub const offscreen_size: [2]u32 = .{ 1280, 720 };
pub const Buffer = backend.Buffer;
pub const Texture = backend.Texture;
pub const ShaderModule = backend.ShaderModule;
pub const RenderPipeline = backend.RenderPipeline;
pub const ComputePipeline = backend.ComputePipeline;
pub const BindGroup = backend.BindGroup;
pub const Frame = backend.Frame;
pub const ComputePass = backend.ComputePass;
pub const RenderPass = backend.RenderPass;
pub const Sampler = backend.Sampler;

pub const BufferUsage = packed struct(u32) {
    vertex: bool = false,
    index: bool = false,
    uniform: bool = false,
    storage: bool = false,
    indirect: bool = false,
    copy_src: bool = false,
    copy_dst: bool = false,
    /// Vertices or indices `createRayScene` reads.
    rays: bool = false,
    _: u24 = 0,
};

pub const BufferDesc = struct {
    size: u64,
    usage: BufferUsage,
};

/// `rgba16_float` is sampled with filtering; `r32_uint` only read with `Load`. Both can be render targets.
/// `r32_float` is sampled with filtering too, but in WebGPU only read with `Load`.
/// `r16_uint` is only filled by `writeTexture` and read with `Load`: 16-bit data such as a height map, in a
/// format WebGPU has without optional features (its `r16unorm` needs `texture-formats-tier1`).
/// The BC formats are 4x4 blocks of 16 bytes, filled by `writeTexture` and sampled, where `Device.supports` them;
/// their textures are a multiple of 4 wide and high. BC5 samples as red and green, blue 0 and alpha 1.
pub const TextureFormat = enum { bgra8_unorm, rgba8_unorm, rgba8_unorm_srgb, rgba16_float, rg16_float, r32_float, r32_uint, r16_uint, depth32_float, bc7_rgba_unorm, bc7_rgba_unorm_srgb, bc5_rg_unorm };

pub fn compressed(format: TextureFormat) bool {
    return switch (format) {
        .bc7_rgba_unorm, .bc7_rgba_unorm_srgb, .bc5_rg_unorm => true,
        else => false,
    };
}

/// Bytes of a `width` x `height` image in a colour format: 16 per 4x4 block, a part block counted whole.
pub fn dataSize(format: TextureFormat, width: u32, height: u32) usize {
    if (compressed(format)) return @as(usize, (width + 3) / 4) * ((height + 3) / 4) * 16;
    const texel: usize = switch (format) {
        .rgba16_float => 8,
        .r16_uint => 2,
        else => 4,
    };
    return texel * width * height;
}

pub const TextureDimension = enum { @"2d", @"2d_array", @"3d" };

pub const TextureUsage = packed struct(u32) {
    /// Bound as a `.texture` binding.
    sampled: bool = false,
    /// Drawn into by a render pass, as its colour or depth target.
    render_target: bool = false,
    /// Filled by `Device.writeTexture`.
    copy_dst: bool = false,
    /// Read back by `Frame.readTexture`.
    copy_src: bool = false,
    /// Bound as an `.image` binding.
    storage: bool = false,
    _: u27 = 0,
};

pub const TextureDesc = struct {
    width: u32,
    height: u32,
    dimension: TextureDimension = .@"2d",
    /// 1 for `.@"2d"`; at least 1 for `.@"2d_array"`; the depth of a `.@"3d"`.
    layers: u32 = 1,
    /// Level i is max(1, width >> i) by max(1, height >> i); at most 1 + log2(max(width, height)).
    mip_levels: u32 = 1,
    format: TextureFormat,
    usage: TextureUsage,
};

pub const FilterMode = enum { nearest, linear };

pub const AddressMode = enum { repeat, mirror_repeat, clamp_to_edge };

pub const SamplerDesc = struct {
    mag_filter: FilterMode = .linear,
    min_filter: FilterMode = .linear,
    /// Between mip levels: the nearest level, or a blend of the two nearest.
    mip_filter: FilterMode = .linear,
    /// For every texture coordinate. An array's layer is never filtered or wrapped.
    address_mode: AddressMode = .repeat,
    /// 1 to 16; 1 turns anisotropic filtering off. Above 1 every filter must be `.linear`, as WebGPU requires.
    max_anisotropy: u16 = 1,
    /// Non-null for a SamplerComparisonState, which only reads a depth texture (a DepthTexture2D or
    /// DepthTexture2DArray, with SampleCmp or SampleCmpLevelZero): each texel the lookup filters counts 1 where
    /// `reference <compare> texel` holds, else 0. With reversed depth, `greater_equal` is lit where nothing nearer
    /// the light was drawn.
    compare: ?CompareFunction = null,
};

/// One entry of `Device.createBindGroup`, of the kind the pipeline's `bindings` names at its index.
pub const Resource = union(enum) { buffer: Buffer, texture: Texture, sampler: Sampler, rays: RayScene };

pub const RayScene = backend.RayScene;

/// One mesh of a `RayScene`: triangles of 32-bit indices counting from `first_vertex`, the opaque ones from `first_index` on
/// and then those a shader has to look at before they count as hit. Positions are three floats at each vertex's start.
pub const RayMesh = struct {
    vertices: Buffer,
    vertex_stride: u32,
    first_vertex: u32,
    vertex_count: u32,
    indices: Buffer,
    first_index: u32,
    opaque_indices: u32,
    masked_indices: u32,
    /// Its vertices move from frame to frame, their triangles staying near each other: `buildRayScene` follows them each time.
    moves: bool = false,
};

/// `mesh` counts from 0 in the scene's; `id`, below 2^24, is what a shader reads as the instance's.
pub const RayInstance = struct {
    transform: [12]f32,
    mesh: u32,
    id: u32,
    /// Lets rays through from behind its triangles, which go clockwise as seen from the front.
    one_sided: bool = false,
    /// Rays meet it whose own mask shares a bit with this.
    mask: u8 = 0xff,
};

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

/// `greater_equal` passes a fragment at the depth already there, so a second draw of the same geometry with the same
/// vertex shader shades exactly the pixels a first draw won.
pub const CompareFunction = enum { greater, greater_equal, less, less_equal, always };

/// How a fragment joins what the target holds. `.over` lays its colour over the target's by its alpha, as
/// `alpha * colour + (1 - alpha) * target`, leaving the target's alpha as it was; `.add` adds the colours and keeps the
/// greater alpha.
pub const Blend = enum { none, over, add };

pub const CullMode = enum { none, front, back };

/// What a binding index holds, so backends that need layouts (Vulkan) can build them without reflection.
/// `.texture` is a texture a shader samples or loads (Texture2D or Texture2DArray of float4, Texture2D<uint>, or a
/// depth texture as Texture2D<float>, DepthTexture2D or DepthTexture2DArray),
/// `.sampler` a SamplerState or SamplerComparisonState, `.image` a texture a compute shader writes: an RWTexture2D or
/// RWTexture3D, or in WebGPU, but for the r32 formats, a WTexture2D or WTexture3D, which is not read. Vulkan needs its format
/// named there, as in `[format("rgba16f")]`.
pub const Binding = enum { uniform, storage, texture, sampler, rays, image };

pub const DepthState = struct {
    format: TextureFormat = .depth32_float,
    compare: CompareFunction,
    write: bool,
    /// Added to each fragment's depth before the test and the write: `bias` steps of the format's precision at the
    /// triangle's largest depth (2^(e - 23) for 32-bit float depth whose largest exponent is e), plus `slope_bias`
    /// times the triangle's largest change of depth per pixel. Depth is reversed, so negative values move fragments
    /// away from the eye. An integer because WebGPU's is.
    bias: i32 = 0,
    slope_bias: f32 = 0,
};

pub const RenderPipelineDesc = struct {
    module: ShaderModule,
    vertex_entry: [:0]const u8,
    fragment_entry: [:0]const u8,
    /// Null when the shader reads no vertex buffer (it pulls from storage or uses the vertex index), so none is bound.
    vertex: ?VertexLayout = null,
    /// Null for a depth-only pipeline, drawn in passes with no colour target; its fragment entry returns nothing.
    color_format: ?TextureFormat,
    /// The formats of `RenderPassDesc.also`.
    also: []const TextureFormat = &.{},
    /// Null for a pipeline drawn in passes with no depth target.
    depth: ?DepthState = null,
    cull_mode: CullMode,
    blend: Blend = .none,
    /// The shader's buffers, textures and samplers in declaration order; binding i is `bindings[i]`.
    bindings: []const Binding,
};

pub const MeshPipelineDesc = struct {
    module: ShaderModule,
    mesh_entry: [:0]const u8,
    fragment_entry: [:0]const u8,
    color_format: ?TextureFormat,
    depth: ?DepthState = null,
    cull_mode: CullMode,
    blend: Blend = .none,
    bindings: []const Binding,
    workgroup_size: u32 = 64,
};

pub const ComputePipelineDesc = struct {
    module: ShaderModule,
    entry: [:0]const u8,
    /// Must equal the shader's [numthreads(x, 1, 1)]; Metal cannot read it from the shader.
    workgroup_size: u32,
    bindings: []const Binding,
};

pub const LoadOp = enum { clear, load };

/// What a render pass draws into. Every target keeps what the pass drew, for later passes and readbacks.
pub const RenderPassDesc = struct {
    /// Null for a depth-only pass, which needs a depth target.
    color: ?ColorTarget = .{},
    /// What the shader's second colour and those after it go to, at most `max_also` textures as large as `color`'s. Never
    /// blended. In Vulkan alone, as nothing asks for them elsewhere.
    also: []const ColorTarget = &.{},
    depth: ?DepthTarget = null,
};

pub const max_also = 3;

pub const ColorTarget = struct {
    /// Null for the surface image; else a texture made with `render_target`, at one level of one layer.
    texture: ?Texture = null,
    level: u32 = 0,
    layer: u32 = 0,
    load: LoadOp = .clear,
    clear: [4]f64 = .{ 0, 0, 0, 1 },
};

/// Level 0 of one layer of a depth texture, the same size as the colour target if there is one.
pub const DepthTarget = struct {
    texture: Texture,
    /// 0 for `.@"2d"`.
    layer: u32 = 0,
    load: LoadOp = .clear,
    clear: f32 = 0,
};

const required = .{
    .{ "Device", .{ "init", "deinit", "size", "colorFormat", "supports", "supportsMeshShaders", "supportsRays", "createRayScene", "resize", "createBuffer", "writeBuffer", "destroyBuffer", "createTexture", "writeTexture", "destroyTexture", "mark", "freeSince", "createSampler", "createShaderModule", "createRenderPipeline", "createMeshPipeline", "createComputePipeline", "createBindGroup", "beginFrame", "readback", "gpuTime", "timePasses", "passTimes" } },
    .{ "Buffer", .{} },
    .{ "Texture", .{} },
    .{ "Sampler", .{} },
    .{ "ShaderModule", .{} },
    .{ "RenderPipeline", .{} },
    .{ "ComputePipeline", .{} },
    .{ "BindGroup", .{} },
    .{ "RayScene", .{} },
    .{ "Frame", .{ "buildRayScene", "beginComputePass", "beginRenderPass", "readBuffer", "readPixels", "readTexture", "present" } },
    .{ "ComputePass", .{ "setPipeline", "setBindGroup", "dispatch", "dispatchIndirect", "end" } },
    .{ "RenderPass", .{ "setPipeline", "setBindGroup", "setVertexBuffer", "setIndexBuffer", "draw", "drawIndexedIndirect", "drawMeshTasksIndirect", "end" } },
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
