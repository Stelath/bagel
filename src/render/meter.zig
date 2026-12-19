//! The exposure meter: shaders/meter.slang, on the frame's scene before the anti-aliasing and the tone pass, which
//! lifts the frame by what it found as `Environment.follow_scene` asks.

const gpu = @import("../gpu.zig");

pub const Meter = struct {
    /// Off: the tone pass keeps the environment's `exposure` whatever its `follow_scene`.
    on: bool = true,
    pipeline: gpu.ComputePipeline,
    /// One float: the EV below open ground followed so far.
    adapted: gpu.Buffer,

    /// Of a new reading, the share taken each frame: about a second at 60 frames a second.
    /// shortcut: per frame, not per second, so slower at low frame rates; take the frame's time once games vary it.
    pub const rate = 1.0 / 60.0;
    pub const bindings = [_]gpu.Binding{ .uniform, .texture, .storage };

    pub fn init(d: *gpu.Device) !Meter {
        const m: Meter = .{
            .pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/meter")), .entry = "cs_meter", .workgroup_size = 256, .bindings = &bindings }),
            .adapted = try d.createBuffer(.{ .size = 4, .usage = .{ .storage = true, .copy_dst = true } }),
        };
        d.writeBuffer(m.adapted, 0, &.{ 0, 0, 0, 0 });
        return m;
    }

    pub fn draw(m: *const Meter, frame: *gpu.Frame, group: gpu.BindGroup) void {
        var pass = frame.beginComputePass();
        pass.setPipeline(m.pipeline);
        pass.setBindGroup(group);
        pass.dispatch(1);
        pass.end();
    }
};
