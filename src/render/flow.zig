//! The air about the eye: a box of cells, 16 by 8 by 16 metres, that the wind blows through, that flying matter drags along
//! with it and is carried by, and that holds what hangs in it: powder, dust, mist. Incompressible, so that a jet of snow
//! rolls up at its edges as it slows (shaders/flowstep.slang, flowpress.slang). Light goes through it to all that lies in it
//! and behind it (flowlight.slang), and the view goes through it from inside (flowfrost.slang). It runs while there are
//! grains about (grains.zig); a shader gives it matter and push by adding to `handed` (`FLOW_WORDS` in shaders/flow.slang).

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const render = @import("renderer.zig");

const size = [3]u32{ 128, 64, 128 };
const cells = size[0] * size[1] * size[2];
const cell = 0.125;
const words = 6;
const frost = [3]u32{ 320, 180, 48 };
/// The box goes with the eye by this many cells at a time.
const stride = 8;
/// Turns the pressure is gone over, red and black.
const turns = 8;

/// Mirrors `Flow` in shaders/flow.slang.
pub const Row = extern struct {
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

pub const Flow = struct {
    row: Row = .{},
    uniform: gpu.Buffer,
    /// What flying matter does to it, `words` a cell; whoever adds to it does so for the next frame.
    handed: gpu.Buffer,
    /// Metres a second, and how thick what hangs is, a metre: the last frame's until `blow` is through.
    air: gpu.Texture,
    /// How light reaches each cell, and what the view sees before each of its slices, from `light` on.
    lit: gpu.Texture,
    frost: gpu.Texture,
    /// Linear, clamped to the edges.
    sampler: gpu.Sampler,
    next: gpu.Texture,
    thick: gpu.Texture,
    projection: Projection,
    step: gpu.ComputePipeline,
    /// Without and with weather.
    light_pipelines: [2]gpu.ComputePipeline,
    frost_pipelines: [2]gpu.ComputePipeline,
    step_group: ?gpu.BindGroup = null,
    light_groups: ?[2]gpu.BindGroup = null,
    frost_groups: ?[2]gpu.BindGroup = null,

    pub fn init(d: *gpu.Device, sky_bindings: []const gpu.Binding) !Flow {
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Row), .usage = .{ .uniform = true, .copy_dst = true } });
        const next = try volume(d, size);
        const air = try volume(d, size);
        var light_pipelines: [2]gpu.ComputePipeline = undefined;
        var frost_pipelines: [2]gpu.ComputePipeline = undefined;
        inline for (&light_pipelines, &frost_pipelines, .{ "", "_weather" }) |*l, *f, suffix| {
            l.* = try compute(d, @embedFile("shaders/flowlight" ++ suffix), &.{ .uniform, .texture, .sampler, .image }, sky_bindings);
            f.* = try compute(d, @embedFile("shaders/flowfrost" ++ suffix), &.{ .uniform, .uniform, .texture, .texture, .sampler, .image }, sky_bindings);
        }
        return .{
            .uniform = uniform,
            .handed = try d.createBuffer(.{ .size = cells * words * 4, .usage = .{ .storage = true } }),
            .air = air,
            .next = next,
            .thick = try volume(d, size),
            .lit = try volume(d, size),
            .frost = try volume(d, frost),
            .sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
            .projection = try .init(d, uniform, next, air, cells, ""),
            .step = try compute(d, @embedFile("shaders/flowstep"), &.{ .uniform, .uniform, .texture, .storage, .texture, .sampler, .storage, .image, .image }, &.{}),
            .light_pipelines = light_pipelines,
            .frost_pipelines = frost_pipelines,
        };
    }

    pub fn deinit(self: *Flow, d: *gpu.Device) void {
        for ([_]gpu.Texture{ self.air, self.next, self.thick, self.lit, self.frost }) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.handed, self.projection.buffer }) |b| d.destroyBuffer(b);
    }

    /// Sets the box about `eye`, most of it ahead, for this frame.
    pub fn place(self: *Flow, d: *gpu.Device, eye: math.Vec3, forward: math.Vec3, seconds: f32, wind: [3]f32, scene: [2]f32, known: bool, solids: u32) void {
        const r = &self.row;
        r.was = r.corner;
        inline for (0..3) |a| {
            const middle = eye[a] + forward[a] * @as(f32, if (a == 1) 3.5 else 6);
            const by = cell * stride;
            r.corner[a] = @round((middle - cell * @as(f32, @floatFromInt(size[a])) / 2) / by) * by;
        }
        r.moved = @intFromBool(!std.meta.eql(r.was, r.corner));
        // Hanging matter thins out in some seconds.
        r.wind = .{ wind[0], wind[1], wind[2], 0.25 };
        r.scene = scene;
        r.seconds = seconds;
        for (r.carried[0..3], wind) |*c, w| c.* += w * seconds;
        r.known = @intFromBool(known);
        r.solids = solids;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(r));
    }

    /// The air a frame on, after what flies has handed it all it does.
    pub fn blow(self: *Flow, d: *gpu.Device, frame: *gpu.Frame, r: *render.Renderer, before: gpu.Buffer, depth: gpu.Texture, depth_new: bool, solids: gpu.Buffer) !void {
        if (self.step_group == null or depth_new)
            self.step_group = try d.createBindGroup(self.step, &.{ .{ .buffer = self.uniform }, .{ .buffer = before }, .{ .texture = depth }, .{ .buffer = solids }, .{ .texture = self.air }, .{ .sampler = self.sampler }, .{ .buffer = self.handed }, .{ .texture = self.next }, .{ .texture = self.thick } });
        run(frame, r, "air step", self.step, self.step_group.?, cells / 64);
        self.projection.draw(frame, r, cells, "air pressure");
        self.row.fresh = 0;
    }

    /// The light in it and what `view` sees of it, once the frame's shadows are drawn.
    pub fn light(self: *Flow, d: *gpu.Device, frame: *gpu.Frame, r: *render.Renderer, view: gpu.Buffer, weather: bool) !void {
        if (self.light_groups == null) {
            var lights: [2]gpu.BindGroup = undefined;
            var frosts: [2]gpu.BindGroup = undefined;
            for (0..2) |k| {
                lights[k] = try d.createBindGroup(self.light_pipelines[k], &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .texture = self.thick }, .{ .sampler = self.sampler }, .{ .texture = self.lit } } ++ r.sky.resources()));
                frosts[k] = try d.createBindGroup(self.frost_pipelines[k], &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = view }, .{ .texture = self.thick }, .{ .texture = self.lit }, .{ .sampler = self.sampler }, .{ .texture = self.frost } } ++ r.sky.resources()));
            }
            self.light_groups = lights;
            self.frost_groups = frosts;
        }
        const k = @intFromBool(weather);
        run(frame, r, "air light", self.light_pipelines[k], self.light_groups.?[k], cells / 64);
        run(frame, r, "air seen", self.frost_pipelines[k], self.frost_groups.?[k], frost[0] * frost[1] / 64);
    }
};

pub fn volume(d: *gpu.Device, extent: [3]u32) !gpu.Texture {
    return d.createTexture(.{ .width = extent[0], .height = extent[1], .layers = extent[2], .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .storage = true, .sampled = true } });
}

pub fn compute(d: *gpu.Device, code: []const u8, own: []const gpu.Binding, sky_bindings: []const gpu.Binding) !gpu.ComputePipeline {
    var all: [32]gpu.Binding = undefined;
    @memcpy(all[0..own.len], own);
    @memcpy(all[own.len..][0..sky_bindings.len], sky_bindings);
    return d.createComputePipeline(.{ .module = try d.createShaderModule(code), .entry = "cs_main", .workgroup_size = 64, .bindings = all[0 .. own.len + sky_bindings.len] });
}

/// Red-black pressure solve shared by the camera air box and the waterfall's larger grid.
pub const Projection = struct {
    buffer: gpu.Buffer,
    pipelines: [4]gpu.ComputePipeline,
    groups: [4]gpu.BindGroup,
    /// Turns it is gone over, red and black.
    turns: u32 = turns,

    pub fn init(d: *gpu.Device, uniform: gpu.Buffer, next: gpu.Texture, air: gpu.Texture, count: u32, comptime variant: []const u8) !Projection {
        const buffer = try d.createBuffer(.{ .size = count * 8, .usage = .{ .storage = true } });
        errdefer d.destroyBuffer(buffer);
        const bindings = [_]gpu.Binding{ .uniform, .texture, .storage, .image };
        const resources = [_]gpu.Resource{ .{ .buffer = uniform }, .{ .texture = next }, .{ .buffer = buffer }, .{ .texture = air } };
        var self: Projection = .{ .buffer = buffer, .pipelines = undefined, .groups = undefined };
        inline for (.{ "_first", "", "_turn", "_last" }, 0..) |suffix, i| {
            const n = if (i == 3) 4 else 3;
            self.pipelines[i] = try compute(d, @embedFile("shaders/flowpress" ++ variant ++ suffix), bindings[0..n], &.{});
            self.groups[i] = try d.createBindGroup(self.pipelines[i], resources[0..n]);
        }
        return self;
    }

    pub fn draw(self: *const Projection, frame: *gpu.Frame, r: *render.Renderer, count: u32, name: []const u8) void {
        run(frame, r, name, self.pipelines[0], self.groups[0], count / 64);
        for (0..self.turns) |k| {
            const i = 1 + (k & 1);
            run(frame, r, name, self.pipelines[i], self.groups[i], count / 128);
        }
        run(frame, r, name, self.pipelines[3], self.groups[3], count / 64);
    }
};

pub fn run(frame: *gpu.Frame, r: *render.Renderer, name: []const u8, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, count: u32) void {
    var pass = frame.beginComputePass();
    r.label(name);
    pass.setPipeline(pipeline);
    pass.setBindGroup(group);
    pass.dispatch(count);
    pass.end();
}

test "shaders repeat these constants" {
    try @import("shared.zig").expectMirrored("flow.slang", .{ .{ "FLOW_SIZE", size }, .{ "FLOW_CELL", cell }, .{ "FLOW_WORDS", words }, .{ "FROST_SIZE", frost } });
}
