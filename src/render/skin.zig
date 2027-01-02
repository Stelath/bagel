const gpu = @import("../gpu.zig");
const Solids = @import("solids.zig").Solids;

const bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .storage, .storage, .storage, .storage, .storage, .storage, .texture, .texture, .texture, .texture, .sampler };

pub const Skin = struct {
    light: gpu.RenderPipeline,
    spread: gpu.RenderPipeline,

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

    pub fn shows(solids: *const Solids) bool {
        for (solids.baked.items) |mesh| for (mesh.materials) |m| if (@reduce(.Max, @as(@Vector(3, f32), m.finish.skin)) > 0) return true;
        return false;
    }

    pub fn target(s: Skin, light: gpu.Texture, solids: *const Solids) !Target {
        const d = solids.device;
        const st = solids.stream.?;
        const t = solids.targets.?;
        const all = solids.materialResources(st);
        const first = [_]gpu.Resource{.{ .buffer = solids.view_buffer }};
        const rest = [bindings.len - 2]gpu.Resource{
            .{ .texture = t.depth },   .{ .texture = t.ids },      .{ .buffer = st.instances }, .{ .buffer = st.clusters }, .{ .buffer = st.draws },
            .{ .buffer = st.indices }, .{ .buffer = st.vertices }, .{ .buffer = st.materials }, all[0],                     all[1],
            all[2],                    all[3],                     all[all.len - 1],
        };
        return .{
            .light = light,
            .take = try d.createBindGroup(s.light, &(first ++ [_]gpu.Resource{.{ .texture = t.scene }} ++ rest)),
            .give = try d.createBindGroup(s.spread, &(first ++ [_]gpu.Resource{.{ .texture = light }} ++ rest)),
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
