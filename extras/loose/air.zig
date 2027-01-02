const std = @import("std");
const bagel = @import("bagel");
const math = @import("math");
const gpu = bagel.gpu;
const flow = bagel.flow;

const size = [3]u32{ 128, 64, 128 };
const cells = size[0] * size[1] * size[2];
const cell = 0.125;
const words = 6;
const frost = [3]u32{ 320, 180, 48 };
const stride = 8;

const Row = extern struct {
    corner: [4]f32 = @splat(0),
    was: [4]f32 = @splat(0),
    wind: [4]f32 = @splat(0),
    colour: [4]f32 = .{ 0.95, 0.96, 0.97, 0.6 },
    scene: [2]f32 = @splat(1),
    seconds: f32 = 0,
    fresh: u32 = 1,
    solids: u32 = 0,
    known: u32 = 0,
    moved: u32 = 0,
    pad: u32 = 0,
    carried: [4]f32 = @splat(0),
};

pub const Air = struct {
    row: Row = .{},
    uniform: gpu.Buffer,
    handed: gpu.Buffer,
    air: gpu.Texture,
    lit: gpu.Texture,
    frost: gpu.Texture,
    sampler: gpu.Sampler,
    next: gpu.Texture,
    thick: gpu.Texture,
    projection: flow.Projection,
    step: gpu.ComputePipeline,
    light_pipelines: [2]gpu.ComputePipeline,
    frost_pipelines: [2]gpu.ComputePipeline,
    step_group: ?gpu.BindGroup = null,
    light_groups: ?[2]gpu.BindGroup = null,
    frost_groups: ?[2]gpu.BindGroup = null,

    pub fn init(d: *gpu.Device, sky_bindings: []const gpu.Binding) !Air {
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Row), .usage = .{ .uniform = true, .copy_dst = true } });
        const next = try flow.volume(d, size);
        const air = try flow.volume(d, size);
        var light_pipelines: [2]gpu.ComputePipeline = undefined;
        var frost_pipelines: [2]gpu.ComputePipeline = undefined;
        inline for (&light_pipelines, &frost_pipelines, .{ "", "_weather" }) |*l, *f, suffix| {
            l.* = try flow.compute(d, @embedFile("shaders/flowlight" ++ suffix), &.{ .uniform, .texture, .sampler, .image }, sky_bindings);
            f.* = try flow.compute(d, @embedFile("shaders/flowfrost" ++ suffix), &.{ .uniform, .uniform, .texture, .texture, .sampler, .image }, sky_bindings);
        }
        return .{
            .uniform = uniform,
            .handed = try d.createBuffer(.{ .size = cells * words * 4, .usage = .{ .storage = true } }),
            .air = air,
            .next = next,
            .thick = try flow.volume(d, size),
            .lit = try flow.volume(d, size),
            .frost = try flow.volume(d, frost),
            .sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
            .projection = try .init(d, uniform, next, air, cells, .{ @embedFile("shaders/airpress_first"), @embedFile("shaders/airpress"), @embedFile("shaders/airpress_turn"), @embedFile("shaders/airpress_last") }),
            .step = try flow.compute(d, @embedFile("shaders/flowstep"), &.{ .uniform, .uniform, .texture, .storage, .texture, .sampler, .storage, .image, .image }, &.{}),
            .light_pipelines = light_pipelines,
            .frost_pipelines = frost_pipelines,
        };
    }

    pub fn deinit(self: *Air, d: *gpu.Device) void {
        for ([_]gpu.Texture{ self.air, self.next, self.thick, self.lit, self.frost }) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.handed, self.projection.buffer }) |b| d.destroyBuffer(b);
    }

    pub fn place(self: *Air, d: *gpu.Device, eye: math.Vec3, forward: math.Vec3, seconds: f32, wind: [3]f32, scene: [2]f32, known: bool, solids: u32) void {
        const r = &self.row;
        r.was = r.corner;
        inline for (0..3) |a| {
            const middle = eye[a] + forward[a] * @as(f32, if (a == 1) 3.5 else 6);
            const by = cell * stride;
            r.corner[a] = @round((middle - cell * @as(f32, @floatFromInt(size[a])) / 2) / by) * by;
        }
        r.moved = @intFromBool(!std.meta.eql(r.was, r.corner));
        r.wind = .{ wind[0], wind[1], wind[2], 0.25 };
        r.scene = scene;
        r.seconds = seconds;
        for (r.carried[0..3], wind) |*c, w| c.* += w * seconds;
        r.known = @intFromBool(known);
        r.solids = solids;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(r));
    }

    pub fn blow(self: *Air, s: *const bagel.Stage, before: gpu.Buffer, depth: gpu.Texture, depth_new: bool, solids: gpu.Buffer) !void {
        if (self.step_group == null or depth_new)
            self.step_group = try s.device.createBindGroup(self.step, &.{ .{ .buffer = self.uniform }, .{ .buffer = before }, .{ .texture = depth }, .{ .buffer = solids }, .{ .texture = self.air }, .{ .sampler = self.sampler }, .{ .buffer = self.handed }, .{ .texture = self.next }, .{ .texture = self.thick } });
        flow.run(s.frame, s.passes, "air step", self.step, self.step_group.?, cells / 64);
        self.projection.draw(s.frame, s.passes, cells, "air pressure");
        self.row.fresh = 0;
    }

    pub fn light(self: *Air, s: *const bagel.Stage, from: bagel.Lighting, view: gpu.Buffer) !void {
        if (self.light_groups == null) {
            var lights: [2]gpu.BindGroup = undefined;
            var frosts: [2]gpu.BindGroup = undefined;
            for (0..2) |k| {
                lights[k] = try s.device.createBindGroup(self.light_pipelines[k], &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .texture = self.thick }, .{ .sampler = self.sampler }, .{ .texture = self.lit } } ++ from.resources()));
                frosts[k] = try s.device.createBindGroup(self.frost_pipelines[k], &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = view }, .{ .texture = self.thick }, .{ .texture = self.lit }, .{ .sampler = self.sampler }, .{ .texture = self.frost } } ++ from.resources()));
            }
            self.light_groups = lights;
            self.frost_groups = frosts;
        }
        const k = @intFromBool(s.weather);
        flow.run(s.frame, s.passes, "air light", self.light_pipelines[k], self.light_groups.?[k], cells / 64);
        flow.run(s.frame, s.passes, "air seen", self.frost_pipelines[k], self.frost_groups.?[k], frost[0] * frost[1] / 64);
    }
};

test "shaders repeat these constants" {
    try bagel.expectConstants("flow.slang", @embedFile("flow.slang"), .{ .{ "FLOW_SIZE", size }, .{ "FLOW_CELL", cell }, .{ "FLOW_WORDS", words }, .{ "FROST_SIZE", frost } });
}

test "the shaders read the structs as they are written" {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const step = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/flowstep/" ++ format), .{});
        defer step.deinit();
        try bagel.expectLayout(Row, step.value, "flow");
    }
}
