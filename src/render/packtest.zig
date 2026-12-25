//! The self-test's check of loose ground (pack.zig, shaders/packprobe.slang): a bar dragged through ground that does not pack
//! down leaves a groove with banks and loses nothing; and the groove is still there when the eye comes back from afar.

const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");

const dragged = 60;
const settled = 100;
/// Away over so many more frames, and back.
const away = 10;

pub const PackTest = struct {
    device: *gpu.Device,
    renderer: *render.Renderer,
    probe: gpu.ComputePipeline,
    group: gpu.BindGroup,
    found: gpu.Buffer,
    drawn: u32 = 0,
    first: ?[3]i32 = null,

    /// On `r`, another check's, since nothing gives a renderer's buffers back.
    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, r: *render.Renderer) !PackTest {
        try r.layPack(allocator, .{ .corner = .{ -60, -60 }, .spacing = 120, .size = .{ 2, 2 }, .heights = &.{ 0, 0, 0, 0 }, .colour = @splat(0.9), .packs = 0 });
        const probe = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/packprobe")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .storage, .storage } });
        const found = try d.createBuffer(.{ .size = 12, .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } });
        return .{ .device = d, .renderer = r, .probe = probe, .group = try d.createBindGroup(probe, &.{ .{ .buffer = r.pack.?.heaps }, .{ .buffer = found } }), .found = found };
    }

    /// Renders one frame. Returns null until both readbacks are checked, then whether the check passed.
    pub fn frame(self: *PackTest, allocator: std.mem.Allocator) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        const last = settled + 2 * away;
        if (self.drawn == settled or self.drawn == last) {
            const got = std.mem.bytesToValue([3]i32, (d.readback() orelse return null)[0..12]);
            self.drawn += 1;
            if (self.first == null) {
                self.first = got;
                return null;
            }
            const one = self.first.?;
            // 5 cm deep, in units of 1/16 mm; and not much of it filled in by what the coarse square rounds off.
            const pass = one[0] == 0 and one[1] < -500 and one[1] >= -800 and one[2] > 100 and got[1] < @divTrunc(one[1] * 6, 10);
            std.log.info("self-test loose ground: ploughed {d} deep and {d} high with {d} lost, and {d} deep on return: {s}", .{ -one[1], one[2], -one[0], -got[1], if (pass) "pass" else "FAIL" });
            return pass;
        }
        const t = @as(f32, @floatFromInt(self.drawn)) / 60;
        self.renderer.frame_seconds = 1.0 / 60.0;
        self.renderer.pack.?.setSolids(if (self.drawn < dragged) &.{.{ .at = .{ 0, 0.05, t * 2 - 1 }, .half = .{ 0.3, 0.1, 0.05 }, .velocity = .{ 0, 0, 2 } }} else &.{});
        const x: f32 = if (self.drawn > settled and self.drawn <= settled + away) 30 else 0;
        try self.renderer.render(allocator, &f, .init(d.size(), .{ x, 3, -6 }, .{ x, 0, 0 }, std.math.pi / 3.0, 0.1), .{ .weather = .{ .wind_speed = 0 } });
        self.drawn += 1;
        if (self.drawn == settled or self.drawn == last) {
            d.writeBuffer(self.found, 0, std.mem.asBytes(&[3]i32{ 0, 0, 0 }));
            var pass = f.beginComputePass();
            pass.setPipeline(self.probe);
            pass.setBindGroup(self.group);
            pass.dispatch(128 * 128);
            pass.end();
            f.readBuffer(self.found, 0, 12);
        }
        return null;
    }
};
