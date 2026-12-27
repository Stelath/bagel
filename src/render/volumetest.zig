//! The self-test's checks of what compute writes besides buffers (shaders/volumeprobe.slang): one frame fills two 3D
//! textures, adds to one of them in place, and then reads both in as many workgroups as the first pass wrote down. The
//! `.rgba16_float` one must be filtered between its texels, the `.r32_float` one hold what the second pass left. And that a
//! write to a buffer destroyed before the write was copied reaches nobody who has the memory next.

const std = @import("std");
const gpu = @import("../gpu.zig");

const side = 8;
const texels = side * side * side;
/// Bytes of a buffer too large to be written along with a frame, so that it is written at once.
const large = 4 << 20;

pub const VolumeTest = struct {
    device: *gpu.Device,
    fill: gpu.ComputePipeline,
    add: gpu.ComputePipeline,
    read: gpu.ComputePipeline,
    fill_group: gpu.BindGroup,
    add_group: gpu.BindGroup,
    read_group: gpu.BindGroup,
    groups: gpu.Buffer,
    found: gpu.Buffer,
    run: bool = false,
    passing: ?gpu.Buffer = null,
    freed: bool = false,
    clean: bool = false,

    pub fn init(d: *gpu.Device) !VolumeTest {
        const write = try d.createShaderModule(@embedFile("shaders/volumeprobe"));
        const fill = try d.createComputePipeline(.{ .module = write, .entry = "cs_fill", .workgroup_size = 64, .bindings = &.{ .image, .image, .storage } });
        const add = try d.createComputePipeline(.{ .module = write, .entry = "cs_add", .workgroup_size = 64, .bindings = &.{.image} });
        const read = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/volumeprobe_read")), .entry = "cs_read", .workgroup_size = 64, .bindings = &.{ .storage, .texture, .sampler, .texture } });
        var desc: gpu.TextureDesc = .{ .width = side, .height = side, .layers = side, .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .storage = true, .sampled = true } };
        const volume = try d.createTexture(desc);
        desc.format = .r32_float;
        const grid = try d.createTexture(desc);
        const groups = try d.createBuffer(.{ .size = 24, .usage = .{ .storage = true, .indirect = true } });
        const found = try d.createBuffer(.{ .size = 12, .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } });
        d.writeBuffer(found, 0, &@as([12]u8, @splat(0)));
        const sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge });
        return .{
            .device = d,
            .fill = fill,
            .add = add,
            .read = read,
            .fill_group = try d.createBindGroup(fill, &.{ .{ .texture = grid }, .{ .texture = volume }, .{ .buffer = groups } }),
            .add_group = try d.createBindGroup(add, &.{.{ .texture = grid }}),
            .read_group = try d.createBindGroup(read, &.{ .{ .buffer = found }, .{ .texture = volume }, .{ .sampler = sampler }, .{ .texture = grid } }),
            .groups = groups,
            .found = found,
        };
    }

    /// Renders one frame. Returns null until the readback is checked, then whether the check passed.
    pub fn frame(self: *VolumeTest) !?bool {
        const d = self.device;
        if (self.passing == null) {
            self.passing = try d.createBuffer(.{ .size = large, .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } });
            d.writeBuffer(self.passing.?, 0, &@as([256]u8, @splat(1)));
        }
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (!self.freed) {
            self.freed = true;
            d.destroyBuffer(self.passing.?);
            const next = try d.createBuffer(.{ .size = large, .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } });
            const zeros = try std.heap.page_allocator.alloc(u8, large);
            defer std.heap.page_allocator.free(zeros);
            @memset(zeros, 0);
            d.writeBuffer(next, 0, zeros);
            f.readBuffer(next, 0, 256);
            return null;
        }
        if (!self.clean) {
            const got = d.readback() orelse return null;
            self.clean = std.mem.allEqual(u8, got[0..256], 0);
            std.log.info("self-test buffers: a write to one destroyed in the next frame reaches no other: {s}", .{if (self.clean) "pass" else "FAIL"});
            if (!self.clean) return false;
        }
        if (self.run) {
            const got = std.mem.bytesToValue([3]u32, (d.readback() orelse return null)[0..12]);
            const pass = std.mem.eql(u32, &got, &@as([3]u32, @splat(texels)));
            std.log.info("self-test volumes: of {d} texels {d} were read by indirect dispatch, {d} right between texels, {d} right after two writes: {s}", .{ texels, got[0], got[1], got[2], if (pass) "pass" else "FAIL" });
            return pass;
        }
        self.run = true;
        for ([_]gpu.ComputePipeline{ self.fill, self.add }, [_]gpu.BindGroup{ self.fill_group, self.add_group }) |pipeline, group| {
            var pass = f.beginComputePass();
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.dispatch(texels / 64);
            pass.end();
        }
        var pass = f.beginComputePass();
        pass.setPipeline(self.read);
        pass.setBindGroup(self.read_group);
        pass.dispatchIndirect(self.groups, 12);
        pass.end();
        f.readBuffer(self.found, 0, 12);
        return null;
    }
};
