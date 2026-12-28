//! The self-test's check of light in a thick cloud (shaders/volumelayer.slang): a flat layer of droplets against what 100 000
//! photons followed through one gave, and the light in its middle against diffusion's closed form.

const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");
const flow = @import("flow.zig");
const volume = @import("volume.zig");

const layer = [3]u32{ 4, 20, 4 };

pub const VolumeLightTest = struct {
    grid: volume.Grid,
    fill: gpu.ComputePipeline,
    fill_group: gpu.BindGroup,
    read: gpu.ComputePipeline,
    read_group: gpu.BindGroup,
    found: gpu.Buffer,
    run: bool = false,

    pub fn init(d: *gpu.Device) !VolumeLightTest {
        const clamped = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge });
        const grid: volume.Grid = try .init(d, layer, clamped);
        const fill = try flow.compute(d, @embedFile("shaders/volumelayer"), &.{.image}, &.{});
        const read = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/volumelayer_read")), .entry = "cs_read", .workgroup_size = 1, .bindings = &.{ .storage, .texture, .sampler } });
        const found = try d.createBuffer(.{ .size = 32, .usage = .{ .storage = true, .copy_src = true } });
        return .{
            .grid = grid,
            .fill = fill,
            .fill_group = try d.createBindGroup(fill, &.{.{ .texture = grid.cells }}),
            .read = read,
            .read_group = try d.createBindGroup(read, &.{ .{ .buffer = found }, .{ .texture = grid.many }, .{ .sampler = clamped } }),
            .found = found,
        };
    }

    /// Renders one frame. Returns null until the readback is checked, then whether the check passed.
    pub fn frame(self: *VolumeLightTest, d: *gpu.Device, r: *render.Renderer) !?bool {
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.run) {
            const got = std.mem.bytesToValue([6]f32, (d.readback() orelse return null)[0..24]);
            // Both lobes over all ways; out of the top and the foot; in the middle, 1.007 of 2.0145 deep; and what level ground
            // gathers of a sky as bright as it is high.
            const want = [6]f32{ 1, 1, 0.173, 0.208, 1.47, 2.0 / 3.0 };
            const within = [6]f32{ 1e-3, 1e-3, 0.1, 0.3, 0.02, 0.01 };
            var pass = true;
            for (got, want, within) |g, w, by| pass = pass and @abs(g - w) <= by * w;
            std.log.info("self-test light in a thick cloud: lobes {d:.4} and {d:.4}, a layer sends {d:.3} up (0.173 by photons) and {d:.3} down (0.208), {d:.2} in its middle (1.47), level ground gathers {d:.4} (0.6667): {s}", .{ got[0], got[1], got[2], got[3], got[4], got[5], if (pass) "pass" else "FAIL" });
            return pass;
        }
        self.run = true;
        flow.run(&f, r, "volume layer", self.fill, self.fill_group, layer[0] * layer[1] * layer[2] / 64);
        self.grid.spread(d, &f, r, 1.0 / 16.0, null, @splat(0), 100);
        flow.run(&f, r, "volume layer", self.read, self.read_group, 1);
        f.readBuffer(self.found, 0, 24);
        return null;
    }
};
