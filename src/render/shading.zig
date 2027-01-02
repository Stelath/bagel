const gpu = @import("../gpu.zig");
const raw = @import("../steps.zig").raw;

pub const Shading = struct {
    light: gpu.RenderPipeline,
    guided: if (raw) gpu.RenderPipeline else void,

    pub const guides = raw;

    pub fn init(d: *gpu.Device, desc: gpu.RenderPipelineDesc, comptime name: []const u8) !Shading {
        return with(d, desc, @embedFile("shaders/" ++ name), if (raw) @embedFile("shaders/" ++ name ++ "_raw") else "");
    }

    pub fn with(d: *gpu.Device, desc: gpu.RenderPipelineDesc, light_code: []const u8, guided_code: []const u8) !Shading {
        var own = desc;
        own.module = try d.createShaderModule(light_code);
        const light = try d.createRenderPipeline(own);
        if (!raw) return .{ .light = light, .guided = {} };
        own.module = try d.createShaderModule(guided_code);
        own.also = &@as([3]gpu.TextureFormat, @splat(.rgba16_float));
        return .{ .light = light, .guided = try d.createRenderPipeline(own) };
    }

    pub fn of(s: Shading, guided: bool) gpu.RenderPipeline {
        return if (raw and guided) s.guided else s.light;
    }
};
