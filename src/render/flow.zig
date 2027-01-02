const gpu = @import("../gpu.zig");
const Passes = @import("passes.zig").Passes;

const turns = 8;

pub fn volume(d: *gpu.Device, extent: [3]u32) !gpu.Texture {
    return d.createTexture(.{ .width = extent[0], .height = extent[1], .layers = extent[2], .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .storage = true, .sampled = true } });
}

pub fn compute(d: *gpu.Device, code: []const u8, own: []const gpu.Binding, sky_bindings: []const gpu.Binding) !gpu.ComputePipeline {
    var all: [32]gpu.Binding = undefined;
    @memcpy(all[0..own.len], own);
    @memcpy(all[own.len..][0..sky_bindings.len], sky_bindings);
    return d.createComputePipeline(.{ .module = try d.createShaderModule(code), .entry = "cs_main", .workgroup_size = 64, .bindings = all[0 .. own.len + sky_bindings.len] });
}

pub const Projection = struct {
    buffer: gpu.Buffer,
    pipelines: [4]gpu.ComputePipeline,
    groups: [4]gpu.BindGroup,
    turns: u32 = turns,

    pub fn init(d: *gpu.Device, uniform: gpu.Buffer, next: gpu.Texture, air: gpu.Texture, count: u32, shaders: [4][]const u8) !Projection {
        const buffer = try d.createBuffer(.{ .size = count * 8, .usage = .{ .storage = true } });
        errdefer d.destroyBuffer(buffer);
        const bindings = [_]gpu.Binding{ .uniform, .texture, .storage, .image };
        const resources = [_]gpu.Resource{ .{ .buffer = uniform }, .{ .texture = next }, .{ .buffer = buffer }, .{ .texture = air } };
        var self: Projection = .{ .buffer = buffer, .pipelines = undefined, .groups = undefined };
        for (shaders, &self.pipelines, &self.groups, [4]usize{ 3, 3, 3, 4 }) |code, *pipeline, *group, n| {
            pipeline.* = try compute(d, code, bindings[0..n], &.{});
            group.* = try d.createBindGroup(pipeline.*, resources[0..n]);
        }
        return self;
    }

    pub fn draw(self: *const Projection, frame: *gpu.Frame, passes: *Passes, count: u32, name: []const u8) void {
        run(frame, passes, name, self.pipelines[0], self.groups[0], count / 64);
        for (0..self.turns) |k| {
            const i = 1 + (k & 1);
            run(frame, passes, name, self.pipelines[i], self.groups[i], count / 128);
        }
        run(frame, passes, name, self.pipelines[3], self.groups[3], count / 64);
    }
};

pub fn run(frame: *gpu.Frame, passes: *Passes, name: []const u8, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, count: u32) void {
    var pass = frame.beginComputePass();
    passes.label(name);
    pass.setPipeline(pipeline);
    pass.setBindGroup(group);
    pass.dispatch(count);
    pass.end();
}
