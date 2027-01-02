const std = @import("std");
const gpu = @import("../gpu.zig");
const shared = @import("shared.zig");
const Stage = @import("stage.zig").Stage;
const pictures = @import("pictures.zig");

pub const Bright = struct {
    uniform: gpu.Buffer,
    adapted: gpu.Buffer,

    pub fn resources(b: Bright, picture: gpu.Texture) [3]gpu.Resource {
        return .{ .{ .buffer = b.uniform }, .{ .texture = picture }, .{ .buffer = b.adapted } };
    }
};

pub const Meter = struct {
    on: bool = true,
    pipeline: gpu.ComputePipeline,
    bright: Bright,
    groups: pictures.PictureGroups = .{},

    const rate = @import("environment.zig").meterRate;
    pub const bindings = [_]gpu.Binding{ .uniform, .texture, .storage };

    pub fn init(d: *gpu.Device) !Meter {
        const m: Meter = .{
            .pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/meter")), .entry = "cs_meter", .workgroup_size = 256, .bindings = &bindings }),
            .bright = .{
                .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Tone), .usage = .{ .uniform = true, .copy_dst = true } }),
                .adapted = try d.createBuffer(.{ .size = 4, .usage = .{ .storage = true, .copy_dst = true } }),
            },
        };
        m.restart(d);
        return m;
    }

    pub fn restart(m: *const Meter, d: *gpu.Device) void {
        d.writeBuffer(m.bright.adapted, 0, &.{ 0, 0, 0, 0 });
    }

    pub fn prepare(m: *const Meter, s: *const Stage) void {
        const e = s.environment;
        s.device.writeBuffer(m.bright.uniform, 0, std.mem.asBytes(&shared.Tone{
            .exposure = e.exposureScale() * shared.light_unit,
            .curve = @backingInt(e.tone_curve),
            .follow = if (m.on) e.follow_scene else 0,
            .rate = if (s.last != null) rate(s.seconds) else 1,
            .most = e.follow_most,
        }));
    }

    pub fn measure(m: *Meter, s: *const Stage, scene: pictures.Scene) !Bright {
        const group = try m.groups.get(s.device, m.pipeline, scene.colour, &m.bright.resources(scene.colour));
        s.passes.label("meter");
        var pass = s.frame.beginComputePass();
        pass.setPipeline(m.pipeline);
        pass.setBindGroup(group);
        pass.dispatch(1);
        pass.end();
        return m.bright;
    }
};
