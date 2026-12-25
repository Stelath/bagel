//! The picture's regions for `Environment.eyes`: how bright each is and the colour of the light in it, over a coarse grid
//! of the frame and its brightness (shaders/regions.slang), summed from the lit scene (shaders/eyes.slang) and blended
//! (shaders/eyeregions.slang). The tone pass's variant with the lens reads them.

const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");
const Lens = @import("lens.zig").Lens;

/// Mirrored by shaders/regions.slang's REGIONS.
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
    sum_groups: Lens.Groups = .{},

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

    /// Over the lit `scene`, of `size`, once the lens is prepared. Returns how many passes it took.
    pub fn draw(self: *Eyes, d: *gpu.Device, frame: *gpu.Frame, r: *render.Renderer, scene: gpu.Texture, size: [2]u32) !usize {
        if (self.blend_group == null) self.blend_group = try d.createBindGroup(self.blend, &.{ .{ .buffer = self.sums }, .{ .buffer = r.lens.?.uniform }, .{ .buffer = self.regions } });
        const sum_group = try self.sum_groups.get(d, self.sum, scene, &.{ .{ .buffer = self.sums }, .{ .buffer = r.tone_buffer }, .{ .buffer = r.meter.adapted }, .{ .texture = scene }, .{ .buffer = r.sky.gi.uniform }, .{ .texture = r.sky.gi.texture } });
        dispatch(frame, self.clear, self.clear_group, 4 * count);
        dispatch(frame, self.sum, sum_group, (size[0] + 1) / 4 * ((size[1] + 1) / 4));
        dispatch(frame, self.blend, self.blend_group.?, count);
        return 3;
    }

    fn dispatch(frame: *gpu.Frame, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, invocations: u32) void {
        var pass = frame.beginComputePass();
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(std.math.divCeil(u32, invocations, 64) catch unreachable);
        pass.end();
    }
};

test "shaders repeat these constants" {
    try @import("shared.zig").expectMirrored("regions.slang", .{.{ "REGIONS", regions }});
}
