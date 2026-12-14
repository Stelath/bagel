//! The engine self-test, run by `--smoke`. Over 1,000,000 boxes and three fixed cameras it checks
//! (a) the GPU's visible count against the CPU reference, within 0.1 percent, and (b) that a frame
//! with culling on is pixel-identical to one with culling off. It advances one frame per `frame`
//! call and only polls readbacks, so the browser can drive it from its frame callback.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const cull = @import("cull.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const mesh = @import("mesh.zig");

const instance_count = 1_000_000;

const box_bounds = mesh.boundingSphere(mesh.box.vertices);

const cameras = [_]struct { eye: math.Vec3, target: math.Vec3 }{
    .{ .eye = .{ 0, 40, -120 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ -900, 5, -900 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ 300, 150, 300 }, .target = .{ 250, 0, 200 } },
};

pub const SelfTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    instances: []render.Instance,
    camera: usize = 0,
    step: Step = .count,
    pending: bool = false,
    culled_pixels: []u8 = &.{},
    failed: bool = false,

    const Step = enum { count, culled_image, unculled_image };

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !SelfTest {
        var renderer = try render.Renderer.init(device);
        errdefer renderer.deinit(allocator);
        const box = try renderer.addMesh(allocator, .{ .vertices = mesh.box.vertices, .indices = mesh.box.indices, .bounds = box_bounds });
        const instances = try allocator.alloc(render.Instance, instance_count);
        errdefer allocator.free(instances);
        var prng: std.Random.DefaultPrng = .init(1);
        const random = prng.random();
        for (instances) |*inst| {
            const axis = math.normalize(.{ random.float(f32) - 0.5, random.float(f32) - 0.5, random.float(f32) - 0.5 });
            inst.* = .{
                .position = .{ random.float(f32) * 2000 - 1000, random.float(f32) * 4, random.float(f32) * 2000 - 1000 },
                .scale = 0.5 + random.float(f32) * 1.5,
                .rotation = math.axisAngle(axis, random.float(f32) * std.math.tau),
            };
        }
        _ = try renderer.addInstances(allocator, box, instances);
        return .{ .allocator = allocator, .device = device, .renderer = renderer, .instances = instances };
    }

    pub fn deinit(self: *SelfTest) void {
        self.allocator.free(self.culled_pixels);
        self.allocator.free(self.instances);
        self.renderer.deinit(self.allocator);
    }

    /// Renders one frame. Returns null while checks remain, then whether all of them passed.
    pub fn frame(self: *SelfTest) !?bool {
        var f = try self.device.beginFrame() orelse return null;
        if (self.pending) if (self.device.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        const done = self.camera == cameras.len;
        self.renderer.render(&f, viewProj(self.device, @min(self.camera, cameras.len - 1)), self.step != .unculled_image);
        if (!done and !self.pending) {
            self.pending = true;
            switch (self.step) {
                .count => f.readBuffer(self.renderer.sets.items[0].args, @offsetOf(shared.DrawArgs, "instance_count"), 4),
                .culled_image, .unculled_image => f.readPixels(),
            }
        }
        f.present();
        return if (done) !self.failed else null;
    }

    fn check(self: *SelfTest, bytes: []const u8) !void {
        switch (self.step) {
            .count => {
                const got = std.mem.readInt(u32, bytes[0..4], .little);
                const want = cull.countVisible(math.frustumPlanes(viewProj(self.device, self.camera)), box_bounds, self.instances);
                const diff = @abs(@as(f64, @floatFromInt(got)) - @as(f64, @floatFromInt(want))) / @as(f64, @floatFromInt(@max(want, 1)));
                const pass = diff <= 0.001;
                self.report(pass, "visible count: GPU {d}, CPU {d} ({d:.4}% apart)", .{ got, want, diff * 100 });
                self.step = .culled_image;
            },
            .culled_image => {
                self.culled_pixels = try self.allocator.dupe(u8, bytes);
                self.step = .unculled_image;
            },
            .unculled_image => {
                const clear = clearPixel(self.device.colorFormat());
                var differ: usize = 0;
                var drawn: usize = 0;
                const pixels = bytes.len / 4;
                for (0..pixels) |i| {
                    const p = bytes[i * 4 ..][0..4];
                    differ += @intFromBool(!std.mem.eql(u8, p, self.culled_pixels[i * 4 ..][0..4]));
                    drawn += @intFromBool(!std.mem.eql(u8, p, &clear));
                }
                const pass = bytes.len == self.culled_pixels.len and differ == 0 and drawn > 0;
                self.report(pass, "culling on vs off: {d} of {d} pixels differ, {d} pixels drawn", .{ differ, pixels, drawn });
                self.allocator.free(self.culled_pixels);
                self.culled_pixels = &.{};
                self.step = .count;
                self.camera += 1;
            },
        }
    }

    fn report(self: *SelfTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        // std.log rather than std.debug.print so the browser entry can forward it to the page.
        std.log.info("self-test camera {d}: " ++ fmt ++ ": {s}", .{self.camera} ++ args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

fn viewProj(device: *gpu.Device, camera: usize) math.Mat4 {
    const size = device.size();
    const aspect = @as(f32, @floatFromInt(size[0])) / @as(f32, @floatFromInt(size[1]));
    const c = cameras[camera];
    return math.mul(math.perspective(std.math.pi / 3.0, aspect, 0.1), math.lookAt(c.eye, c.target, .{ 0, 1, 0 }));
}

fn clearPixel(format: gpu.TextureFormat) [4]u8 {
    var rgba: [4]u8 = undefined;
    for (render.clear_color, &rgba) |c, *b| b.* = @intFromFloat(@round(c * 255));
    return if (format == .bgra8_unorm) .{ rgba[2], rgba[1], rgba[0], rgba[3] } else rgba;
}
