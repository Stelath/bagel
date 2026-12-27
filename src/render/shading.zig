//! The pipelines of the passes that shade the scene (shaders/shading.slang). For a package that takes raw light (src/steps.zig)
//! each has a second one, which draws the guides beside the light.

const gpu = @import("../gpu.zig");
const raw = @import("../steps.zig").raw;

pub const Shading = struct {
    light: gpu.RenderPipeline,
    guided: if (raw) gpu.RenderPipeline else void,

    /// From shaders/`name`; `desc.module` is not looked at.
    pub fn init(d: *gpu.Device, desc: gpu.RenderPipelineDesc, comptime name: []const u8) !Shading {
        var own = desc;
        own.module = try d.createShaderModule(@embedFile("shaders/" ++ name));
        const light = try d.createRenderPipeline(own);
        if (!raw) return .{ .light = light, .guided = {} };
        own.module = try d.createShaderModule(@embedFile("shaders/" ++ name ++ "_raw"));
        own.also = &@as([3]gpu.TextureFormat, @splat(.rgba16_float));
        return .{ .light = light, .guided = try d.createRenderPipeline(own) };
    }

    pub fn of(s: Shading, guides: bool) gpu.RenderPipeline {
        return if (raw and guides) s.guided else s.light;
    }
};
