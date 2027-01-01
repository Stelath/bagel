const std = @import("std");
const gpu = @import("../gpu.zig");

const size = 512;
const layer0_clear = 0.25;
const bias = -64;
const slope_bias = -2;
const level_depth = 0.5;
fn slopedDepth(x: f32) f32 {
    const ndc = (x + 0.5) / (size / 2) - 1;
    return 0.5 + 0.25 * (ndc - 0.5);
}
const slope = 0.25 * 2.0 / @as(f32, size);
const depth_step = std.math.pow(f32, 2, -24);

fn load(x: f32, y: f32, layer: f32) [4]f32 {
    return .{ x, y, layer, -1 };
}

fn compare(x: f32, y: f32, layer: f32, reference: f32) [4]f32 {
    return .{ x / size, y / size, layer, reference };
}

const probes = [_][4]f32{
    load(128, 256, 1),
    load(384, 256, 1),
    load(256, 256, 1),
    load(128, 256, 0),
    load(384, 256, 0),
    compare(128.5, 256.5, 1, 0.51),
    compare(128.5, 256.5, 1, 0.49),
    compare(192.25, 256.5, 1, 0.3),
    compare(128.5, 256.5, 0, 0.3),
    compare(128.5, 256.5, 0, 0.2),
};

pub const DepthTest = struct {
    device: *gpu.Device,
    caster: gpu.RenderPipeline,
    probe: gpu.RenderPipeline,
    group: gpu.BindGroup,
    depth: gpu.Texture,
    target: gpu.Texture,
    drawn: bool = false,
    failed: bool = false,

    pub fn init(device: *gpu.Device) !DepthTest {
        const module = try device.createShaderModule(@embedFile("shaders/depthprobe"));
        const caster = try device.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_caster",
            .fragment_entry = "fs_caster",
            .color_format = null,
            .depth = .{ .compare = .always, .write = true, .bias = bias, .slope_bias = slope_bias },
            .cull_mode = .none,
            .bindings = &.{},
        });
        const probe = try device.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .r32_uint,
            .cull_mode = .none,
            .bindings = &.{ .storage, .texture, .sampler },
        });
        const depth = try device.createTexture(.{ .width = size, .height = size, .dimension = .@"2d_array", .layers = 2, .format = .depth32_float, .usage = .{ .render_target = true, .sampled = true } });
        const buffer = try device.createBuffer(.{ .size = @sizeOf(@TypeOf(probes)), .usage = .{ .storage = true, .copy_dst = true } });
        device.writeBuffer(buffer, 0, std.mem.asBytes(&probes));
        const sampler = try device.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge, .compare = .greater_equal });
        return .{
            .device = device,
            .caster = caster,
            .probe = probe,
            .group = try device.createBindGroup(probe, &.{ .{ .buffer = buffer }, .{ .texture = depth }, .{ .sampler = sampler } }),
            .depth = depth,
            .target = try device.createTexture(.{ .width = probes.len, .height = 1, .format = .r32_uint, .usage = .{ .render_target = true, .copy_src = true } }),
        };
    }

    pub fn frame(self: *DepthTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.drawn) {
            self.check(d.readback() orelse return null);
            return !self.failed;
        }
        self.drawn = true;
        var pass = f.beginRenderPass(.{ .color = null, .depth = .{ .texture = self.depth, .layer = 0, .clear = layer0_clear } });
        pass.end();
        pass = f.beginRenderPass(.{ .color = null, .depth = .{ .texture = self.depth, .layer = 1 } });
        pass.setPipeline(self.caster);
        pass.draw(12, 1);
        pass.end();
        pass = f.beginRenderPass(.{ .color = .{ .texture = self.target } });
        pass.setPipeline(self.probe);
        pass.setBindGroup(self.group);
        pass.draw(3, 1);
        pass.end();
        f.readTexture(self.target);
        return null;
    }

    fn check(self: *DepthTest, bytes: []const u8) void {
        var got: [probes.len]f32 = undefined;
        @memcpy(std.mem.asBytes(&got), bytes[0..@sizeOf(@TypeOf(got))]);
        const sloped = slopedDepth(384);
        self.report(@abs(got[0] - level_depth) < 0.01 and @abs(got[1] - sloped) < 0.01 and got[2] == 0, "depth array (d1): layer 1 holds the level quad at {d}, the sloped one at {d} and {d} between them", .{ got[0], got[1], got[2] });
        self.report(got[3] == layer0_clear and got[4] == layer0_clear, "depth array (d1): layer 0 keeps its clear value of {d} under the quads: {d}, {d}", .{ layer0_clear, got[3], got[4] });
        const constant = bias * depth_step;
        self.reportBias("constant", got[0] - level_depth, constant);
        self.reportBias("slope-scaled", got[1] - sloped, constant + slope_bias * slope);
        self.report(got[5] == 1 and got[6] == 0 and got[8] == 1 and got[9] == 0, "compare sampler (d3): above and below the stored depth, layer 1 gives {d} and {d}, layer 0 {d} and {d}", .{ got[5], got[6], got[8], got[9] });
        self.report(got[7] > 0 and got[7] < 1, "compare sampler (d4): filtered across the level quad's edge it gives {d}, between 0 and 1 (0.75 expected)", .{got[7]});
    }

    fn reportBias(self: *DepthTest, comptime kind: []const u8, moved: f32, expected: f32) void {
        const ratio = moved / expected;
        self.report(ratio >= 0.5 and ratio <= 2, "depth bias (d2): the " ++ kind ++ " bias moved the depth by {e:.3}, expected {e:.3}", .{ moved, expected });
    }

    fn report(self: *DepthTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};
