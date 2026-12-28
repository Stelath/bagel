//! Narrow-band FLIP around the part of the waterfall seen from the camera. The pressure dispatches
//! use a GPU-built list so empty cells in the bounding volume cost only a clear and a density test.
const std = @import("std");
const gpu = @import("../gpu.zig");
const Renderer = @import("renderer.zig").Renderer;
const flow = @import("flow.zig");
const R = gpu.Resource;

pub const extent = [3]u32{ 384, 112, 56 };
const cells = extent[0] * extent[1] * extent[2];
pub const parcels = 384 * 1024;
/// Mirrored by shaders/cascade.slang's: in the jet's own coordinates, along the lip, down and inwards, and its weight; its
/// velocity in them, and its age.
pub const Parcel = extern struct { at: [4]f32, velocity: [4]f32 };

pub const Liquid = struct {
    particles: gpu.Buffer,
    mass: gpu.Buffer,
    active: gpu.Buffer,
    pressure: gpu.Buffer,
    args: gpu.Buffer,
    before: gpu.Texture,
    after: gpu.Texture,
    clear: gpu.ComputePipeline,
    scatter: gpu.ComputePipeline,
    normalize: gpu.ComputePipeline,
    project: [3]gpu.ComputePipeline,
    apply: gpu.ComputePipeline,
    clear_group: gpu.BindGroup,
    scatter_groups: [2]gpu.BindGroup,
    normalize_group: gpu.BindGroup,
    project_groups: [3]gpu.BindGroup,
    apply_group: gpu.BindGroup,

    pub fn init(d: *gpu.Device, uniform: gpu.Buffer, river: [2]gpu.Texture, clamp: gpu.Sampler, noise: [2]R, deposits: gpu.Buffer) !Liquid {
        const volume: gpu.TextureDesc = .{ .width = extent[0], .height = extent[1], .layers = extent[2], .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
        const before = try d.createTexture(volume);
        errdefer d.destroyTexture(before);
        const after = try d.createTexture(volume);
        errdefer d.destroyTexture(after);
        const particles = try d.createBuffer(.{ .size = parcels * @sizeOf(Parcel), .usage = .{ .storage = true, .copy_src = true } });
        errdefer d.destroyBuffer(particles);
        const mass = try d.createBuffer(.{ .size = cells * 16, .usage = .{ .storage = true } });
        errdefer d.destroyBuffer(mass);
        const active = try d.createBuffer(.{ .size = (cells + 1) * 4, .usage = .{ .storage = true, .copy_dst = true } });
        errdefer d.destroyBuffer(active);
        const pressure = try d.createBuffer(.{ .size = cells * 8, .usage = .{ .storage = true } });
        errdefer d.destroyBuffer(pressure);
        const args = try d.createBuffer(.{ .size = 12, .usage = .{ .storage = true, .indirect = true, .copy_dst = true } });
        errdefer d.destroyBuffer(args);
        const clear = try flow.compute(d, @embedFile("shaders/cascademass_clear"), &.{.storage}, &.{});
        const scatter = try flow.compute(d, @embedFile("shaders/cascadeflip"), &.{ .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .storage, .storage, .storage }, &.{});
        const normalize = try flow.compute(d, @embedFile("shaders/cascademass"), &.{ .storage, .storage, .storage, .storage, .image }, &.{});
        const apply = try flow.compute(d, @embedFile("shaders/cascadepressure_apply"), &.{ .texture, .storage, .image }, &.{});
        var project: [3]gpu.ComputePipeline = undefined;
        var groups: [3]gpu.BindGroup = undefined;
        const layout = [_]gpu.Binding{ .storage, .storage, .texture };
        const resources = [_]R{ .{ .buffer = active }, .{ .buffer = pressure }, .{ .texture = before } };
        inline for (.{ "_divergence", "", "_black" }, 0..) |suffix, i| {
            const n = if (i == 0) 3 else 2;
            project[i] = try flow.compute(d, @embedFile("shaders/cascadepressure" ++ suffix), layout[0..n], &.{});
            groups[i] = try d.createBindGroup(project[i], resources[0..n]);
        }
        var scatter_groups: [2]gpu.BindGroup = undefined;
        for (&scatter_groups, 0..) |*g, i| g.* = try d.createBindGroup(scatter, &([_]R{ .{ .buffer = uniform }, .{ .texture = river[1 - i] }, .{ .sampler = clamp } } ++ noise ++ .{ R{ .texture = before }, R{ .texture = after }, R{ .buffer = particles }, R{ .buffer = mass }, R{ .buffer = deposits } }));
        return .{
            .particles = particles,
            .mass = mass,
            .active = active,
            .pressure = pressure,
            .args = args,
            .before = before,
            .after = after,
            .clear = clear,
            .scatter = scatter,
            .normalize = normalize,
            .project = project,
            .apply = apply,
            .clear_group = try d.createBindGroup(clear, &.{.{ .buffer = mass }}),
            .scatter_groups = scatter_groups,
            .normalize_group = try d.createBindGroup(normalize, &.{ .{ .buffer = mass }, .{ .buffer = active }, .{ .buffer = args }, .{ .buffer = pressure }, .{ .texture = before } }),
            .project_groups = groups,
            .apply_group = try d.createBindGroup(apply, &.{ .{ .texture = before }, .{ .buffer = pressure }, .{ .texture = after } }),
        };
    }

    pub fn deinit(self: *Liquid, d: *gpu.Device) void {
        for ([_]gpu.Buffer{ self.particles, self.mass, self.active, self.pressure, self.args }) |buf| d.destroyBuffer(buf);
        d.destroyTexture(self.before);
        d.destroyTexture(self.after);
    }

    pub fn step(self: *const Liquid, r: *Renderer, frame: *gpu.Frame, side: u1, fresh: bool) void {
        r.device.writeBuffer(self.active, 0, std.mem.asBytes(&@as(u32, 0)));
        r.device.writeBuffer(self.args, 0, std.mem.asBytes(&[3]u32{ 0, 1, 1 }));
        if (fresh) flow.run(frame, r, "liquid clear", self.clear, self.clear_group, cells / 64);
        flow.run(frame, r, "liquid transfer", self.scatter, self.scatter_groups[side], parcels / 64);
        flow.run(frame, r, "liquid cells", self.normalize, self.normalize_group, cells / 64);
        for (0..9) |iteration| {
            const i = if (iteration == 0) 0 else 1 + ((iteration - 1) & 1);
            r.label("liquid pressure");
            var pass = frame.beginComputePass();
            pass.setPipeline(self.project[i]);
            pass.setBindGroup(self.project_groups[i]);
            pass.dispatchIndirect(self.args, 0);
            pass.end();
        }
        flow.run(frame, r, "liquid velocity", self.apply, self.apply_group, cells / 64);
    }
};

test "liquid volume and particle dispatches cover the tail without overflowing a WebGPU dispatch" {
    for ([_]u32{ cells, parcels }) |n| {
        try std.testing.expect(n % 64 == 0);
        try std.testing.expect(n / 64 <= 65535);
    }
}
