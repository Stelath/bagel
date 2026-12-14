// One backend per build, chosen at compile time (see `-Dgpu` in build.zig).
pub const backend = switch (@import("build_options").gpu) {
    .metal => @import("gpu/metal/metal.zig"),
    .vulkan => @import("gpu/vulkan/vulkan.zig"),
    .webgpu => @import("gpu/webgpu/webgpu.zig"),
};
