//! Live water: a square window of water that follows the eye and moves by the shallow water equations
//! (shaders/livestep.slang), whatever water lies in it: the sea's, which its own waves run into and which breaks on the
//! shore, whitens and runs up the sand; a stream's, which flows over its bed and round what stands in it; and rings
//! where something falls in. Each cell remembers its foam, the film the water left on the ground and the damp under it.
//! Near the window's sides it is drawn to the sea and the streams as they are without it, so it has no edge.
//! What draws water reads it from two textures (shaders/live.slang).

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const water = @import("water.zig");
const Renderer = @import("renderer.zig").Renderer;

/// Cells a side. Mirrored in shaders/live.slang.
pub const side = 512;
pub const cells = side * side;
/// Metres a cell: a breaker a hand high is a few cells long.
pub const cell = 0.125;
/// Seconds a step: a wave over 2 m of water crosses 0.35 of a cell.
pub const step = 1.0 / 120.0;
/// The most depth it moves by. Mirrored in shaders/live.slang.
const deepest = 2.5;
comptime {
    // With a wave half a metre high on it, none crosses half a cell a step.
    std.debug.assert(@sqrt(9.81 * (deepest + 0.5)) * step / cell < 0.48);
}
/// Seconds it runs before it is first seen, so waves have broken and foam lies about, and when the eye has jumped.
const warm = .{ 10, 2 };
/// It starts anew once it is this many seconds behind.
const longest_gap = 2;
/// The window lies this share of its side ahead of the eye, and moves once it is `slack` cells out, by at most `stride` a frame.
const ahead = 0.38;
const slack = 8;
const stride = 24;
const max_pours = 32;
/// The cells along each side that are drawn to the water around. Mirrored in shaders/livesides.slang.
const rim = 16;
/// Mirrors `LiveCell` in shaders/live.slang.
pub const Cell = extern struct { h: f32, qx: f32, qz: f32, foam: f32, film: f32, damp: f32 };

/// Water that falls into other water: rings run out from where it lands, and it is white there.
pub const Pour = struct {
    /// World x and z, and how far out it lands.
    at: [2]f32,
    radius: f32,
    /// How deep a still layer of water would weigh on the surface as much: 0.01 for a trickle, 0.1 for a fall.
    weight: f32,
};

/// Mirrors `Live` in shaders/live.slang.
pub const Uniform = extern struct {
    corner: [2]f32,
    cell: f32 = cell,
    step: f32 = step,
    shift: [2]i32,
    fresh: u32,
    on: f32,
    map: [4]f32,
    shore: [4]f32,
    level: f32,
    pours: u32,
    tide: f32,
    _pad: f32 = 0,
    pour: [max_pours][4]f32,
};

/// The sea as the window meets it: `map`, `shore` and `tile[2]` of its uniform.
pub const SeaState = struct { map: [4]f32, shore: [4]f32, tide: f32 };

pub const Live = struct {
    /// Cleared, water is drawn as it is without it.
    on: bool = true,
    ground: format.Ground,
    /// The window's corner in cells from the world's origin, and the time it has come to; null before the first step.
    corner: [2]i32 = .{ 0, 0 },
    time: ?f64 = null,
    /// Of the cells: which of the two buffers holds them.
    current: u1 = 0,
    /// What the next `draw` does.
    steps: u32 = 0,
    moved: bool = false,
    drawn: bool = false,
    pours: [max_pours]Pour = undefined,
    pour_count: usize = 0,

    uniform: gpu.Buffer,
    states: [2]gpu.Buffer,
    bed: gpu.Buffer,
    still: gpu.Texture,
    /// What shaders/liveshape.slang's fs_shape and fs_flow draw.
    shape: gpu.Texture,
    flow: gpu.Texture,
    bed_pipeline: gpu.ComputePipeline,
    move_pipeline: gpu.ComputePipeline,
    step_pipeline: gpu.ComputePipeline,
    sides_pipeline: gpu.ComputePipeline,
    still_pipeline: gpu.RenderPipeline,
    look_pipelines: [2]gpu.RenderPipeline,
    bed_group: gpu.BindGroup,
    still_group: gpu.BindGroup,
    /// From the first buffer to the second and back.
    move_groups: [2]gpu.BindGroup,
    step_groups: [2]gpu.BindGroup,
    /// In each buffer.
    sides_groups: [2]gpu.BindGroup,
    /// Of each buffer, for each of `look_pipelines`.
    look_groups: [2][2]gpu.BindGroup,

    const look_bindings = [_]gpu.Binding{ .storage, .uniform, .storage, .texture };

    /// Over the terrain whose height field `ground` is a copy of. `ribbon` holds the streams' vertices, `shore_map` is the
    /// sea's, if there is one.
    pub fn init(d: *gpu.Device, ground: format.Ground, terrain: struct { uniform: gpu.Buffer, heights: gpu.Texture }, ribbon: gpu.Buffer, shore_map: ?gpu.Texture) !Live {
        const target: gpu.TextureDesc = .{ .width = side, .height = side, .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } };
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        const state: gpu.BufferDesc = .{ .size = (cells + 1) * @sizeOf(Cell), .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } };
        const states = [2]gpu.Buffer{ try d.createBuffer(state), try d.createBuffer(state) };
        const bed = try d.createBuffer(.{ .size = 2 * cells * 4, .usage = .{ .storage = true } });
        const still = try d.createTexture(target);
        const none = try d.createTexture(.{ .width = 1, .height = 1, .format = .rgba16_float, .usage = .{ .sampled = true, .copy_dst = true } });
        d.writeTexture(none, 0, 0, &@as([8]u8, @splat(0)));
        const bed_pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/livebed")), .entry = "cs_main", .workgroup_size = 64, .bindings = &.{ .uniform, .uniform, .texture, .texture, .storage } });
        const step_pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/livestep")), .entry = "cs_step", .workgroup_size = 64, .bindings = &.{ .uniform, .storage, .storage, .texture, .storage } });
        const sides = try d.createShaderModule(@embedFile("shaders/livesides"));
        const sides_bindings = [_]gpu.Binding{ .uniform, .storage, .texture, .texture, .sampler, .storage, .storage };
        const sides_pipeline = try d.createComputePipeline(.{ .module = sides, .entry = "cs_sides", .workgroup_size = 64, .bindings = sides_bindings[0..6] });
        const move_pipeline = try d.createComputePipeline(.{ .module = sides, .entry = "cs_move", .workgroup_size = 64, .bindings = &sides_bindings });
        const still_pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/livestill")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &.{ .uniform, .storage } });
        const look = try d.createShaderModule(@embedFile("shaders/liveshape"));
        var look_pipelines: [2]gpu.RenderPipeline = undefined;
        for (&look_pipelines, [_][:0]const u8{ "fs_shape", "fs_flow" }, [_]usize{ 4, 1 }) |*p, entry, n| {
            p.* = try d.createRenderPipeline(.{ .module = look, .vertex_entry = "vs_main", .fragment_entry = entry, .color_format = .rgba16_float, .cull_mode = .none, .bindings = look_bindings[0..n] });
        }
        const sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge });
        var self: Live = .{
            .ground = ground,
            .uniform = uniform,
            .states = states,
            .bed = bed,
            .still = still,
            .shape = try d.createTexture(target),
            .flow = try d.createTexture(target),
            .bed_pipeline = bed_pipeline,
            .move_pipeline = move_pipeline,
            .step_pipeline = step_pipeline,
            .sides_pipeline = sides_pipeline,
            .still_pipeline = still_pipeline,
            .look_pipelines = look_pipelines,
            .bed_group = try d.createBindGroup(bed_pipeline, &.{ .{ .buffer = uniform }, .{ .buffer = terrain.uniform }, .{ .texture = terrain.heights }, .{ .texture = still }, .{ .buffer = bed } }),
            .still_group = try d.createBindGroup(still_pipeline, &.{ .{ .buffer = uniform }, .{ .buffer = ribbon } }),
            .move_groups = undefined,
            .step_groups = undefined,
            .sides_groups = undefined,
            .look_groups = undefined,
        };
        for (0..2) |i| {
            self.step_groups[i] = try d.createBindGroup(step_pipeline, &.{ .{ .buffer = uniform }, .{ .buffer = states[i] }, .{ .buffer = bed }, .{ .texture = still }, .{ .buffer = states[1 - i] } });
            const sides_resources = [_]gpu.Resource{ .{ .buffer = uniform }, .{ .buffer = bed }, .{ .texture = still }, .{ .texture = shore_map orelse none }, .{ .sampler = sampler } };
            self.sides_groups[i] = try d.createBindGroup(sides_pipeline, &(sides_resources ++ [_]gpu.Resource{.{ .buffer = states[i] }}));
            self.move_groups[i] = try d.createBindGroup(move_pipeline, &(sides_resources ++ [_]gpu.Resource{ .{ .buffer = states[1 - i] }, .{ .buffer = states[i] } }));
            const look_resources = [_]gpu.Resource{ .{ .buffer = states[i] }, .{ .buffer = uniform }, .{ .buffer = bed }, .{ .texture = still } };
            self.look_groups[i] = .{ try d.createBindGroup(look_pipelines[0], &look_resources), try d.createBindGroup(look_pipelines[1], look_resources[0..1]) };
        }
        return self;
    }

    /// What falls into the water from now on, in place of any before; past `max_pours` the rest are left out.
    pub fn setPours(self: *Live, pours: []const Pour) void {
        self.pour_count = @min(pours.len, max_pours);
        @memcpy(self.pours[0..self.pour_count], pours[0..self.pour_count]);
        self.moved = true;
    }

    /// Forgets the water it holds, so the next frame starts it anew.
    pub fn restart(self: *Live) void {
        self.time = null;
    }

    /// Where the window's corner belongs for an eye at `eye` that looks along `forward`, in cells.
    fn wanted(eye: math.Vec3, forward: math.Vec3) [2]i32 {
        const flat = @sqrt(forward[0] * forward[0] + forward[2] * forward[2]);
        var out: [2]i32 = undefined;
        inline for (0..2, .{ 0, 2 }) |i, axis| {
            const middle = eye[axis] / cell + ahead * side * forward[axis] / @max(flat, 0.2);
            out[i] = @as(i32, @intFromFloat(@floor(middle))) - side / 2;
        }
        return out;
    }

    /// Whether any water may lie in the window: the sea's at `level`, or a stream's by `levels`.
    fn wet(self: *const Live, level: f32, levels: *const water.Levels) bool {
        const probes = 24;
        for (0..probes) |k| for (0..probes) |i| {
            const x = cell * (@as(f32, @floatFromInt(self.corner[0])) + side * (@as(f32, @floatFromInt(i)) + 0.5) / probes);
            const z = cell * (@as(f32, @floatFromInt(self.corner[1])) + side * (@as(f32, @floatFromInt(k)) + 0.5) / probes);
            if (self.ground.height(x, z) < level or levels.contains(.{ @intFromFloat(@floor(x / water.level_side)), @intFromFloat(@floor(z / water.level_side)) })) return true;
        };
        return false;
    }

    /// Brings the window to `eye` and works out how many steps lead to `seconds`. `sea` is the sea's state then, `period`
    /// its waves'. False when no water is near; then `draw` does nothing and water is drawn without it.
    pub fn prepare(self: *Live, d: *gpu.Device, eye: math.Vec3, forward: math.Vec3, seconds: f64, sea: ?SeaState, levels: *const water.Levels) bool {
        self.steps = 0;
        const to = wanted(eye, forward);
        var shift: [2]i32 = .{ to[0] - self.corner[0], to[1] - self.corner[1] };
        const first = self.time == null;
        const far = @max(@abs(shift[0]), @abs(shift[1]));
        var time = self.time orelse seconds;
        const fresh = first or far > side / 2 or seconds < time - step or seconds > time + longest_gap;
        if (fresh) {
            time = seconds - @as(f64, if (first) warm[0] else warm[1]);
        } else if (far <= slack) {
            shift = .{ 0, 0 };
        } else for (&shift) |*s| {
            s.* = std.math.clamp(s.*, -stride, stride);
        }
        var steps: u32 = @intFromFloat(@max(@floor((seconds - time) / step + 1e-6), 0));
        const was = self.corner;
        if (steps > 0) for (&self.corner, shift) |*c, s| {
            c.* += s;
        };
        const level: f32 = if (sea) |s| s.map[2] else -1e6;
        self.drawn = self.on and self.wet(level, levels);
        if (!self.drawn) {
            // Whatever it held is stale once water is near again.
            self.time = null;
            self.corner = was;
            steps = 0;
        } else self.time = time + step * @as(f64, @floatFromInt(steps));
        self.steps = steps;
        self.moved = self.moved or (steps > 0 and (fresh or shift[0] != 0 or shift[1] != 0));
        var u: Uniform = .{
            .corner = .{ cell * @as(f32, @floatFromInt(self.corner[0])), cell * @as(f32, @floatFromInt(self.corner[1])) },
            .shift = shift,
            .fresh = @intFromBool(fresh),
            .on = @floatFromInt(@intFromBool(self.drawn)),
            .map = if (sea) |s| s.map else .{ 0, 0, level, 0 },
            .shore = if (sea) |s| s.shore else .{ 0, 1, 0, 0 },
            .level = if (sea) |s| s.map[2] else @floor(eye[1]),
            .pours = @intCast(self.pour_count),
            .tide = if (sea) |s| s.tide else 0,
            .pour = @splat(@splat(0)),
        };
        // The clock at the first step.
        u.shore[0] -= @floatCast(seconds - time);
        for (u.pour[0..self.pour_count], self.pours[0..self.pour_count]) |*p, f| p.* = .{ f.at[0], f.at[1], f.radius, f.weight };
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&u));
        if (steps > 0) d.writeBuffer(self.states[self.current], cells * @sizeOf(Cell), std.mem.asBytes(&std.mem.zeroes(Cell)));
        return self.drawn;
    }

    /// The steps `prepare` found, and the textures they leave. `indices` draw the streams' ribbon, `index_count` of them.
    pub fn draw(self: *Live, r: *Renderer, frame: *gpu.Frame, indices: gpu.Buffer, args: gpu.Buffer, chunks: usize) void {
        if (self.steps == 0) return;
        if (self.moved) {
            r.label("live water");
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = self.still, .clear = .{ 0, 0, 0, 0 } } });
            if (chunks > 0) {
                pass.setPipeline(self.still_pipeline);
                pass.setBindGroup(self.still_group);
                pass.setIndexBuffer(indices);
                for (0..chunks) |c| pass.drawIndexedIndirect(args, @as(u64, c) * 20);
            }
            pass.end();
            self.dispatch(r, frame, self.bed_pipeline, self.bed_group, cells);
            self.dispatch(r, frame, self.move_pipeline, self.move_groups[self.current], cells);
            self.current = 1 - self.current;
            self.moved = false;
        }
        for (0..self.steps) |_| {
            self.dispatch(r, frame, self.step_pipeline, self.step_groups[self.current], cells);
            self.current = 1 - self.current;
            self.dispatch(r, frame, self.sides_pipeline, self.sides_groups[self.current], 4 * rim * side);
        }
        self.steps = 0;
        for (self.look_pipelines, self.look_groups[self.current], [_]gpu.Texture{ self.shape, self.flow }) |pipeline, group, texture| {
            r.label("live water");
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = texture } });
            pass.setPipeline(pipeline);
            pass.setBindGroup(group);
            pass.draw(3, 1);
            pass.end();
        }
    }

    /// Each in a pass of its own, as steps in one would not wait for each other.
    fn dispatch(_: *const Live, r: *Renderer, frame: *gpu.Frame, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, threads: u32) void {
        r.label("live water");
        var pass = frame.beginComputePass();
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(threads / 64);
        pass.end();
    }
};

test "the window lies ahead of the eye, and stands under one that looks straight down" {
    const middle = side / 2;
    const level = Live.wanted(.{ 10, 2, -4 }, .{ 0, 0, -1 });
    try std.testing.expectEqual(80 - middle, level[0]);
    try std.testing.expect(level[1] < -32 - middle - 90);
    try std.testing.expectEqual([2]i32{ 80 - middle, -32 - middle }, Live.wanted(.{ 10, 2, -4 }, .{ 0, -1, 0 }));
}
