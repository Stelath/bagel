//! Light under skin (shaders/skin.slang), for games with the package `people`: two passes over the scene right after the
//! resolve, which draw nothing where there is no skin.

const gpu = @import("../gpu.zig");

const bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .texture, .sampler };

pub const Skin = struct {
    light: gpu.RenderPipeline,
    spread: gpu.RenderPipeline,

    /// At one size of the scene; `light` is as large as it.
    pub const Target = struct { light: gpu.Texture, take: gpu.BindGroup, give: gpu.BindGroup };

    pub fn init(d: *gpu.Device) !Skin {
        var desc: gpu.RenderPipelineDesc = .{
            .module = try d.createShaderModule(@embedFile("shaders/skin")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_light",
            .color_format = .rgba16_float,
            .cull_mode = .none,
            .bindings = &bindings,
        };
        const light = try d.createRenderPipeline(desc);
        desc.fragment_entry = "fs_spread";
        desc.blend = .add;
        return .{ .light = light, .spread = try d.createRenderPipeline(desc) };
    }

    /// `rest` is what both passes read of the picture's geometry, from its depth on.
    pub fn target(s: Skin, d: *gpu.Device, light: gpu.Texture, view: gpu.Buffer, scene: gpu.Texture, rest: *const [bindings.len - 2]gpu.Resource) !Target {
        const first = [_]gpu.Resource{.{ .buffer = view }};
        return .{
            .light = light,
            .take = try d.createBindGroup(s.light, &(first ++ [_]gpu.Resource{.{ .texture = scene }} ++ rest.*)),
            .give = try d.createBindGroup(s.spread, &(first ++ [_]gpu.Resource{.{ .texture = light }} ++ rest.*)),
        };
    }

    pub fn draw(s: Skin, frame: *gpu.Frame, scene: gpu.Texture, t: Target) void {
        for ([_]gpu.RenderPassDesc{
            .{ .color = .{ .texture = t.light, .clear = @splat(0) } },
            .{ .color = .{ .texture = scene, .load = .load } },
        }, [_]gpu.RenderPipeline{ s.light, s.spread }, [_]gpu.BindGroup{ t.take, t.give }) |desc, pipeline, group| {
            var pass = frame.beginRenderPass(desc);
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.draw(3, 1);
            pass.end();
        }
    }
};
