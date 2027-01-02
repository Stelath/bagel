const std = @import("std");
const gpu = @import("../gpu.zig");
const shared = @import("shared.zig");
const Environment = @import("environment.zig").Environment;
const View = @import("view.zig").View;
const Passes = @import("passes.zig").Passes;
const Stage = @import("stage.zig").Stage;
const Quality = @import("stage.zig").Quality;
const Smoothing = @import("smoothing.zig").Smoothing;
const MeshId = @import("mesh.zig").MeshId;
const Instance = shared.Instance;
const extras_layer = @import("extras.zig");
const each = extras_layer.each;
const Change = @import("../world/world.zig").Change;

pub fn Renderer(comptime Frame: type) type {
    comptime extras_layer.expectFrame(Frame);
    comptime extras_layer.expectOrder();
    return struct {
        device: *gpu.Device,
        passes: Passes = .{},
        extras: extras_layer.Extras = .{},
        steps: Frame,
        lens_on: bool = true,
        grade_on: bool = true,
        show: shared.Show = .picture,
        frame_seconds: f32 = 1.0 / 60.0,
        quality: Quality = .auto,

        const Self = @This();

        pub fn init(d: *gpu.Device) !Self {
            return .{ .device = d, .steps = try .init(d) };
        }

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            try each(&self.steps, "deinit", .{ self.device, allocator });
            try each(&self.extras, "deinit", .{ self.device, allocator });
        }

        pub fn restart(self: *Self, app: anytype) !void {
            try each(&self.steps, "restart", .{self.device});
            try each(&self.extras, "restart", .{app});
        }

        pub fn setQuality(self: *Self, quality: Quality) void {
            self.quality = quality;
            try each(&self.steps, "setQuality", .{quality});
            try each(&self.extras, "setQuality", .{quality});
        }

        pub fn step(self: *Self, comptime T: type) Found(T) {
            const name = (comptime nameOf(T)) orelse return null;
            const field = &@field(self.steps, name);
            return if (@TypeOf(field.*) == T) field else if (field.*) |*x| x else null;
        }

        fn Found(comptime T: type) type {
            return if (nameOf(T) == null) ?noreturn else ?*T;
        }

        fn nameOf(comptime T: type) ?[]const u8 {
            for (@typeInfo(Frame).@"struct".field_names) |name| {
                const F = @FieldType(Frame, name);
                if (F == T or F == ?T) return name;
            }
            return null;
        }

        pub fn sceneSize(self: *Self) [2]u32 {
            const size = self.device.size();
            return if (self.step(Smoothing)) |s| s.sceneSize(size) else size;
        }

        pub fn passLabels(self: *const Self) []const []const u8 {
            return self.passes.names[0..self.passes.count];
        }

        pub fn invalidate(self: *Self) void {
            try each(&self.steps, "invalidate", .{});
        }

        pub fn applyWorld(self: *Self, changes: []const Change) void {
            if (self.steps.solids.streamed == null) return;
            self.steps.solids.apply(changes);
            if (changes.len > 0) self.invalidate();
        }

        pub fn addInstances(self: *Self, allocator: std.mem.Allocator, mesh: MeshId, instances: []const Instance) !void {
            try self.steps.solids.addInstances(allocator, self.steps.lights(), mesh, instances);
        }

        pub fn stirInstance(self: *Self, index: usize) void {
            try each(&self.steps, "stirred", .{self.steps.solids.stir(index)});
        }

        pub fn moveInstance(self: *Self, index: usize, to: Instance) void {
            try each(&self.steps, "moved", .{self.steps.solids.move(index, to) orelse return});
        }

        pub fn render(self: *Self, allocator: std.mem.Allocator, frame: *gpu.Frame, straight: View, wanted: Environment) !void {
            if (!@import("build_options").wide_lens and wanted.lens.wide != 0) return error.WideLensLeftOut;
            const environment = self.shown(wanted);
            const view = straight.through(wanted.lens.wide);
            self.passes.count = 0;
            var stage: Stage = .{
                .device = self.device,
                .frame = frame,
                .allocator = allocator,
                .passes = &self.passes,
                .extras = &self.extras,
                .quality = self.quality,
                .environment = &environment,
                .uniform = self.steps.solids.view_buffer,
                .view = view,
                .unjittered = view,
                .size = self.device.size(),
                .seconds = self.frame_seconds,
                .show = self.show,
            };
            try self.steps.draw(&stage);
        }

        fn shown(self: *const Self, wanted: Environment) Environment {
            var e = wanted;
            if (!self.lens_on) e.lens = .{};
            if (!self.grade_on) e.grade = .{ .white = e.grade.white };
            if (@backingInt(self.show) >= @backingInt(shared.Show.plain)) {
                e.lens = .{ .wide = e.lens.wide, .distortion = e.lens.distortion };
                e.grade = .{};
                e.tone_curve = .plain;
                e.follow_scene = 0;
                if (@backingInt(self.show) >= @backingInt(shared.Show.colour) and @backingInt(self.show) <= @backingInt(shared.Show.depth)) e.exposure = @log2(shared.light_unit * (1.0 / 1.2)) + e.exposure_compensation;
            }
            return e;
        }
    };
}
