const std = @import("std");
const bagel = @import("bagel");
const Grains = @import("grains.zig").Grains;
const gpu = bagel.gpu;

const clods = 20 * 20;
const frames = 90;
const falling = 20;
const blown = [_]u32{ 60, 75 };
const least_change = 0.1;

pub const GrainTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: bagel.Renderer,
    ask: gpu.ComputePipeline,
    ask_group: gpu.BindGroup,
    take: gpu.ComputePipeline,
    take_group: gpu.BindGroup,
    found: gpu.Buffer,
    drawn: u32 = 0,
    black: ?u32 = null,
    bright: [blown.len]?u64 = @splat(null),

    pub fn init(allocator: std.mem.Allocator, d: *gpu.Device) !GrainTest {
        var r = try bagel.Renderer.init(d);
        if (r.step(bagel.steps.Smoothing)) |t| t.on = false;
        if (r.step(bagel.steps.Bounce)) |c| c.settings.enabled = false;
        if (r.step(bagel.steps.Meter)) |m| m.on = false;
        r.extras.loose.grains = try Grains.init(d, &.{
            .{ .count = 1024, .colour = @splat(0.9), .density = 900, .bounce = 0, .friction = 1 },
            .{ .count = 1024, .colour = @splat(0.9), .density = 900, .many = 16000, .apart = .{ 0.015, 0.06 }, .flies = 0.5 },
            .{ .count = 1024, .colour = @splat(0.9), .density = 900, .many = 200_000, .apart = .{ 0.1, 0 }, .flies = 0.2 },
        });
        const g = &r.extras.loose.grains.?;
        g.setSolids(&.{.{ .at = .{ 0, -0.5, 0 }, .half = .{ 4, 0.5, 4 } }});
        g.fed = true;
        const ask = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grainprobe")), .entry = "cs_main", .workgroup_size = 64, .bindings = &.{ .storage, .storage } });
        const take = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grainprobe_take")), .entry = "cs_main", .workgroup_size = 64, .bindings = &.{ .storage, .storage, .storage } });
        const found = try d.createBuffer(.{ .size = 8, .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } });
        d.writeBuffer(found, 0, &@as([8]u8, @splat(0)));
        return .{
            .allocator = allocator,
            .device = d,
            .ask = ask,
            .ask_group = try d.createBindGroup(ask, &.{ .{ .buffer = g.births }, .{ .buffer = g.tally } }),
            .take = take,
            .take_group = try d.createBindGroup(take, &.{ .{ .buffer = g.landings }, .{ .buffer = g.tally }, .{ .buffer = found } }),
            .found = found,
            .renderer = r,
        };
    }

    pub fn deinit(self: *GrainTest) void {
        self.renderer.deinit(self.allocator);
    }

    pub fn frame(self: *GrainTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.drawn == falling and self.black == null) {
            const pixels = d.readback() orelse return null;
            var black: u32 = 0;
            var i: usize = 0;
            while (i < pixels.len) : (i += 4) black += @intFromBool(std.mem.allEqual(u8, pixels[i..][0..3], 0));
            self.black = black;
        }
        for (blown, &self.bright) |at, *sum| if (self.drawn == at and sum.* == null) {
            const pixels = d.readback() orelse return null;
            sum.* = 0;
            for (pixels, 0..) |c, i| sum.*.? += if (i % 4 < 3) c else 0;
        };
        if (self.drawn == frames) {
            const got = std.mem.bytesToValue([2]u32, (d.readback() orelse return null)[0..8]);
            const pixels: f64 = @floatFromInt(d.size()[0] * d.size()[1]);
            const change = @abs(@as(f64, @floatFromInt(self.bright[1].?)) - @as(f64, @floatFromInt(self.bright[0].?))) / pixels / 3;
            const pass = got[0] == clods and got[1] == clods and self.black.? == 0 and change > least_change;
            std.log.info("self-test grains: of {d} clods laid in births {d} came to rest in landings, {d} under where they were; {d} pixels black without bounced light; what wide puffs leave in the air changes a colour by {d:.2} of 255 (over {d}): {s}", .{ clods, got[0], got[1], self.black.?, change, least_change, if (pass) "pass" else "FAIL" });
            return pass;
        }
        if (self.drawn == falling / 2) self.renderer.extras.loose.throw(.{ .kind = 1, .count = 200, .at = .{ 0, 1.5, 0 }, .round = 0.5, .size = .{ 0.0001, 0.0002 } });
        if (self.drawn == blown[0]) self.renderer.extras.loose.throw(.{ .kind = 2, .count = 1000, .at = .{ 0, 1.5, 0 }, .round = 1.2, .size = .{ 0.0001, 0.0002 } });
        if (self.drawn == 2) run(&f, self.ask, self.ask_group, std.math.divCeil(u32, clods, 64) catch unreachable);
        try self.renderer.render(self.allocator, &f, .init(d.size(), .{ 0, 3, -6 }, .{ 0, 0, 0 }, std.math.pi / 3.0, 0.1), .{ .weather = .{ .wind_speed = 0 } });
        run(&f, self.take, self.take_group, 16);
        self.drawn += 1;
        if (self.drawn == falling or std.mem.indexOfScalar(u32, &blown, self.drawn) != null) f.readPixels();
        if (self.drawn == frames) f.readBuffer(self.found, 0, 8);
        return null;
    }
};

fn run(f: *gpu.Frame, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, count: u32) void {
    var pass = f.beginComputePass();
    pass.setPipeline(pipeline);
    pass.setBindGroup(group);
    pass.dispatch(count);
    pass.end();
}
