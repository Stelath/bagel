const std = @import("std");
const gpu = @import("../gpu.zig");
const shared = @import("shared.zig");
const Stage = @import("stage.zig").Stage;
const pictures = @import("pictures.zig");
const environment = @import("environment.zig");

pub const Bright = struct {
    uniform: gpu.Buffer,
    adapted: gpu.Buffer,

    pub fn init(d: *gpu.Device) !Bright {
        const b: Bright = .{
            .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Tone), .usage = .{ .uniform = true, .copy_dst = true } }),
            .adapted = try d.createBuffer(.{ .size = 4, .usage = .{ .storage = true, .copy_dst = true } }),
        };
        b.restart(d);
        return b;
    }

    pub fn restart(b: *const Bright, d: *gpu.Device) void {
        d.writeBuffer(b.adapted, 0, &.{ 0, 0, 0, 0 });
    }

    pub fn prepare(b: *const Bright, s: *const Stage, follow: f32) void {
        const e = s.environment;
        const aim = e.follow_aim orelse environment.Aim.of(e.tone_curve);
        s.device.writeBuffer(b.uniform, 0, std.mem.asBytes(&shared.Tone{
            .exposure = e.exposureScale() * shared.light_unit,
            .curve = @backingInt(e.tone_curve),
            .follow = follow,
            .rate = if (s.last != null) environment.meterRate(s.seconds) else 1,
            .most = e.follow_most,
            .least = aim.darker,
            .middle = aim.middle,
        }));
    }

    pub fn resources(b: Bright, picture: gpu.Texture) [3]gpu.Resource {
        return .{ .{ .buffer = b.uniform }, .{ .texture = picture }, .{ .buffer = b.adapted } };
    }
};

pub const Meter = struct {
    on: bool = true,
    pipeline: gpu.ComputePipeline,
    bright: Bright,
    groups: pictures.PictureGroups = .{},

    pub const bindings = [_]gpu.Binding{ .uniform, .texture, .storage };

    pub fn init(d: *gpu.Device) !Meter {
        return .{
            .pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/meter")), .entry = "cs_meter", .workgroup_size = 256, .bindings = &bindings }),
            .bright = try .init(d),
        };
    }

    pub fn restart(m: *const Meter, d: *gpu.Device) void {
        m.bright.restart(d);
    }

    pub fn prepare(m: *const Meter, s: *const Stage) void {
        m.bright.prepare(s, if (m.on) s.environment.follow_scene else 0);
    }

    pub fn measure(m: *Meter, s: *const Stage, scene: pictures.Scene) !Bright {
        const group = try m.groups.get(s.device, m.pipeline, scene.colour, null, &m.bright.resources(scene.colour));
        s.passes.label("meter");
        var pass = s.frame.beginComputePass();
        pass.setPipeline(m.pipeline);
        pass.setBindGroup(group);
        pass.dispatch(1);
        pass.end();
        return m.bright;
    }
};
