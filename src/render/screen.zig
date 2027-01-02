const std = @import("std");
const gpu = @import("../gpu.zig");
const shared = @import("shared.zig");
const Stage = @import("stage.zig").Stage;
const pictures = @import("pictures.zig");
const Bright = @import("meter.zig").Bright;
const Lens = @import("lens.zig").Lens;

pub const Screen = struct {
    pipeline: gpu.RenderPipeline,
    groups: pictures.PictureGroups = .{},

    pub fn init(d: *gpu.Device) !Screen {
        return .{ .pipeline = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/tone")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = d.colorFormat(),
            .cull_mode = .none,
            .bindings = &.{ .uniform, .texture, .storage },
        }) };
    }

    pub fn draw(self: *Screen, s: *const Stage, steady: pictures.Steady, bright: Bright, lens: ?*Lens, to: ?gpu.Texture) !void {
        const d = s.device;
        const group = if (lens) |l| try l.toneGroup(d, steady.colour, bright) else try self.groups.get(d, self.pipeline, steady.colour, null, &bright.resources(steady.colour));
        if (steady.worn) |worn| d.writeBuffer(bright.uniform, @offsetOf(shared.Tone, "regain"), std.mem.asBytes(&worn));
        var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = to } });
        s.passes.label("tone");
        pass.setPipeline(if (lens) |l| l.tone else self.pipeline);
        pass.setBindGroup(group);
        pass.draw(3, 1);
        pass.end();
    }
};
