//! The self-test's check of loose ground (pack.zig, shaders/packprobe.slang): a bar dragged through ground that does not pack
//! down leaves a groove with banks and loses nothing; the groove is still there when the eye comes back from afar, and gone
//! when the ground is taken away and laid again, in the memory it had.

const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");

const dragged = 60;
const settled = 100;
/// Away over so many more frames, and back.
const away = 10;
const ground: @import("pack.zig").Desc = .{ .corner = .{ -60, -60 }, .spacing = 120, .size = .{ 2, 2 }, .heights = &.{ 0, 0, 0, 0 }, .colour = @splat(0.9), .packs = 0 };

pub const PackTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    probe: gpu.ComputePipeline,
    group: gpu.BindGroup,
    found: gpu.Buffer,
    drawn: u32 = 0,
    got: [3][3]i32 = undefined,
    reads: u32 = 0,

    pub fn init(allocator: std.mem.Allocator, d: *gpu.Device) !PackTest {
        var r = try render.Renderer.init(d);
        r.taa.on = false;
        r.gi.enabled = false;
        r.meter.on = false;
        try r.layPack(allocator, ground);
        const probe = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/packprobe")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .storage, .storage } });
        const found = try d.createBuffer(.{ .size = 12, .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } });
        return .{ .allocator = allocator, .device = d, .renderer = r, .probe = probe, .group = try d.createBindGroup(probe, &.{ .{ .buffer = r.pack.?.heaps }, .{ .buffer = found } }), .found = found };
    }

    pub fn deinit(self: *PackTest) void {
        self.renderer.deinit(self.allocator);
    }

    /// Renders one frame. Returns null until all three readbacks are checked, then whether the check passed.
    pub fn frame(self: *PackTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        const last = settled + 2 * away;
        if (self.drawn == settled or self.drawn == last or self.drawn == last + 8) {
            self.got[self.reads] = std.mem.bytesToValue([3]i32, (d.readback() orelse return null)[0..12]);
            self.drawn += 1;
            self.reads += 1;
            if (self.reads == 2) try self.renderer.layPack(self.allocator, null);
            if (self.reads < 3) return null;
            const one, const got, const again = self.got;
            // 5 cm deep, in units of 1/16 mm; and not much of it filled in by what the coarse square rounds off.
            const pass = one[0] == 0 and one[1] < -500 and one[1] >= -800 and one[2] > 100 and got[1] < @divTrunc(one[1] * 6, 10) and again[1] == 0;
            std.log.info("self-test loose ground: ploughed {d} deep and {d} high with {d} lost, {d} deep on return and {d} when taken away and laid again: {s}", .{ -one[1], one[2], -one[0], -got[1], -again[1], if (pass) "pass" else "FAIL" });
            return pass;
        }
        const t = @as(f32, @floatFromInt(self.drawn)) / 60;
        self.renderer.frame_seconds = 1.0 / 60.0;
        if (self.drawn == last + 5) try self.renderer.layPack(self.allocator, ground);
        if (self.renderer.pack) |*p| p.setSolids(if (self.drawn < dragged) &.{.{ .at = .{ 0, 0.05, t * 2 - 1 }, .half = .{ 0.3, 0.1, 0.05 }, .velocity = .{ 0, 0, 2 } }} else &.{});
        const x: f32 = if (self.drawn > settled and self.drawn <= settled + away) 30 else 0;
        try self.renderer.render(self.allocator, &f, .init(d.size(), .{ x, 3, -6 }, .{ x, 0, 0 }, std.math.pi / 3.0, 0.1), .{ .weather = .{ .wind_speed = 0 } });
        self.drawn += 1;
        if (self.drawn == settled or self.drawn == last or self.drawn == last + 8) {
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
