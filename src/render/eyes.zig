const std = @import("std");
const gpu = @import("../gpu.zig");
const Stage = @import("stage.zig").Stage;
const Bounced = @import("lighting.zig").Bounced;
const Bright = @import("meter.zig").Bright;
const PictureGroups = @import("pictures.zig").PictureGroups;

const regions = [3]u32{ 48, 27, 12 };
const count = regions[0] * regions[1] * regions[2];

pub const Eyes = struct {
    clear: gpu.ComputePipeline,
    sum: gpu.ComputePipeline,
    blend: gpu.ComputePipeline,
    sums: gpu.Buffer,
    regions: gpu.Buffer,
    clear_group: gpu.BindGroup,
    blend_group: ?gpu.BindGroup = null,
    sum_groups: PictureGroups = .{},

    const bindings = [_]gpu.Binding{ .storage, .uniform, .storage, .texture, .uniform, .texture };

    pub fn init(d: *gpu.Device) !Eyes {
        const module = try d.createShaderModule(@embedFile("shaders/eyes"));
        const clear = try d.createComputePipeline(.{ .module = module, .entry = "cs_clear", .workgroup_size = 64, .bindings = bindings[0..1] });
        const sums = try d.createBuffer(.{ .size = count * 16, .usage = .{ .storage = true } });
        return .{
            .clear = clear,
            .sum = try d.createComputePipeline(.{ .module = module, .entry = "cs_sum", .workgroup_size = 64, .bindings = &bindings }),
            .blend = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/eyeregions")), .entry = "cs_main", .workgroup_size = 64, .bindings = &.{ .storage, .uniform, .storage } }),
            .sums = sums,
            .regions = try d.createBuffer(.{ .size = count * 16, .usage = .{ .storage = true } }),
            .clear_group = try d.createBindGroup(clear, &.{.{ .buffer = sums }}),
        };
    }

    pub fn draw(self: *Eyes, s: *const Stage, lens: gpu.Buffer, bright: Bright, bounced: *const Bounced, scene: gpu.Texture) !void {
        const d = s.device;
        if (self.blend_group == null) self.blend_group = try d.createBindGroup(self.blend, &.{ .{ .buffer = self.sums }, .{ .buffer = lens }, .{ .buffer = self.regions } });
        const sum_group = try self.sum_groups.get(d, self.sum, scene, null, &.{ .{ .buffer = self.sums }, .{ .buffer = bright.uniform }, .{ .buffer = bright.adapted }, .{ .texture = scene }, .{ .buffer = bounced.uniform }, .{ .texture = bounced.texture } });
        dispatch(s, self.clear, self.clear_group, 4 * count);
        dispatch(s, self.sum, sum_group, (s.size[0] + 1) / 4 * ((s.size[1] + 1) / 4));
        dispatch(s, self.blend, self.blend_group.?, count);
    }

    fn dispatch(s: *const Stage, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, invocations: u32) void {
        s.passes.label("eyes");
        var pass = s.frame.beginComputePass();
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(std.math.divCeil(u32, invocations, 64) catch unreachable);
        pass.end();
    }
};

test "shaders repeat these constants" {
    try @import("shared.zig").expectMirrored("regions.slang", .{.{ "REGIONS", regions }});
}
