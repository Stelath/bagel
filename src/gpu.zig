//! Modelled on WebGPU's objects, so the browser backend maps onto it directly.

const std = @import("std");

pub const backend = checked(switch (@import("build_options").gpu) {
    .metal => @import("gpu/metal/metal.zig"),
    .vulkan => @import("gpu/vulkan/vulkan.zig"),
    .webgpu => @import("gpu/webgpu/webgpu.zig"),
});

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
    rays: bool = false,
    _: u24 = 0,
};

pub const BufferDesc = struct {
    size: u64,
    usage: BufferUsage,
};

/// WebGPU only reads `r32_float` with `Load`, and its `r16unorm` needs `texture-formats-tier1`.
pub const TextureFormat = enum { bgra8_unorm, rgba8_unorm, rgba8_unorm_srgb, rgba16_float, rg16_float, r32_float, r32_uint, r16_uint, depth32_float, bc7_rgba_unorm, bc7_rgba_unorm_srgb, bc5_rg_unorm };

pub fn compressed(format: TextureFormat) bool {
    return switch (format) {
        .bc7_rgba_unorm, .bc7_rgba_unorm_srgb, .bc5_rg_unorm => true,
        else => false,
    };
}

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
    sampled: bool = false,
    render_target: bool = false,
    copy_dst: bool = false,
    copy_src: bool = false,
    storage: bool = false,
    _: u27 = 0,
};

pub const TextureDesc = struct {
    width: u32,
    height: u32,
    dimension: TextureDimension = .@"2d",
    layers: u32 = 1,
    mip_levels: u32 = 1,
    format: TextureFormat,
    usage: TextureUsage,
};

pub const FilterMode = enum { nearest, linear };

pub const AddressMode = enum { repeat, mirror_repeat, clamp_to_edge };

pub const SamplerDesc = struct {
    mag_filter: FilterMode = .linear,
    min_filter: FilterMode = .linear,
    mip_filter: FilterMode = .linear,
    address_mode: AddressMode = .repeat,
    /// Above 1 every filter must be `.linear`, as WebGPU requires.
    max_anisotropy: u16 = 1,
    compare: ?CompareFunction = null,
};

pub const Resource = union(enum) { buffer: Buffer, texture: Texture, sampler: Sampler, rays: RayScene };

pub const RayScene = backend.RayScene;

pub const RayMesh = struct {
    vertices: Buffer,
    vertex_stride: u32,
    first_vertex: u32,
    vertex_count: u32,
    indices: Buffer,
    first_index: u32,
    opaque_indices: u32,
    masked_indices: u32,
    moves: bool = false,
};

pub const RayInstance = struct {
    transform: [12]f32,
    mesh: u32,
    id: u32,
    one_sided: bool = false,
    mask: u8 = 0xff,
};

pub const VertexFormat = enum { float32x3 };

pub const VertexAttribute = struct {
    format: VertexFormat,
    offset: u32,
    location: u32,
};

pub const VertexLayout = struct {
    stride: u32,
    attributes: []const VertexAttribute,
};

pub const CompareFunction = enum { greater, greater_equal, less, less_equal, always };

pub const Blend = enum { none, over, add };

pub const CullMode = enum { none, front, back };

/// WebGPU does not read what a compute shader writes, but for the r32 formats. Vulkan needs an image's format named in the
/// shader, as in `[format("rgba16f")]`.
pub const Binding = enum { uniform, storage, texture, sampler, rays, image };

pub const DepthState = struct {
    format: TextureFormat = .depth32_float,
    compare: CompareFunction,
    write: bool,
    /// An integer because WebGPU's is.
    bias: i32 = 0,
    slope_bias: f32 = 0,
};

pub const RenderPipelineDesc = struct {
    module: ShaderModule,
    vertex_entry: [:0]const u8,
    fragment_entry: [:0]const u8,
    vertex: ?VertexLayout = null,
    color_format: ?TextureFormat,
    also: []const TextureFormat = &.{},
    depth: ?DepthState = null,
    cull_mode: CullMode,
    blend: Blend = .none,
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
    /// Metal cannot read it from the shader.
    workgroup_size: u32,
    bindings: []const Binding,
};

pub const LoadOp = enum { clear, load };

pub const RenderPassDesc = struct {
    color: ?ColorTarget = .{},
    also: []const ColorTarget = &.{},
    depth: ?DepthTarget = null,
};

pub const max_also = 3;

pub const ColorTarget = struct {
    texture: ?Texture = null,
    level: u32 = 0,
    layer: u32 = 0,
    load: LoadOp = .clear,
    clear: [4]f64 = .{ 0, 0, 0, 1 },
};

pub const DepthTarget = struct {
    texture: Texture,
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
