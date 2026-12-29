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

/// Metres a side of the window. Mirrored in shaders/live.slang.
const wide = 64;
/// How finely the water is worked out; `App.setQuality` picks one of these.
pub const Detail = struct {
    /// Cells a side, a multiple of 64: the time they take grows with its cube, as finer cells need shorter steps.
    side: u32 = 512,
    /// Texels a side of the foam's map.
    foam_side: u32 = 2048,
    /// Flecks of foam and clumps of drops in the air at most, multiples of 64.
    flecks: u32 = 1 << 18,
    clumps: u32 = 1 << 14,
    /// Whether the sea throws white water (`Sea.Settings.parcels`), which leaves froth behind.
    throws: bool = false,

    /// Metres a cell: a breaker a hand high is a few of the coarsest long.
    pub fn cell(self: Detail) f32 {
        return wide / @as(f32, @floatFromInt(self.side));
    }

    /// Seconds a step: a wave over 2 m of water crosses 0.35 of a cell.
    pub fn step(self: Detail) f64 {
        return 1.0 / (steps_per_metre * @as(f64, @floatFromInt(self.side)) / wide);
    }
};
/// Steps a second for each cell a metre holds.
const steps_per_metre = 15.0;
/// The most depth it moves by. Mirrored in shaders/live.slang.
const deepest = 2.5;
comptime {
    // With a wave half a metre high on it, none crosses half a cell a step.
    std.debug.assert(@sqrt(9.81 * (deepest + 0.5)) / steps_per_metre < 0.48);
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
const max_posts = 32;
/// Metres of swell from which the sea may break: a calmer one makes no foam, and its waves are long enough to go as they are.
const breaks = 0.08;
/// The cells along each side that are drawn to the water around. Mirrored in shaders/livesides.slang.
const rim = 16;
/// Levels of the pyramid shaders/livedeep.slang reads the surface's long shape from, each half as fine as the one before.
const levels_smoothed = 5;
/// Mirrors `LiveCell` in shaders/live.slang.
pub const Cell = extern struct { h: f32, qx: f32, qz: f32, foam: f32, film: f32, damp: f32, air: f32, curl: f32, way: [2]f32, net_a: [2]f32, net_b: [2]f32 };
/// Mirrors `Fleck` in shaders/live.slang.
pub const Fleck = extern struct { at: [2]f32, life: f32, age: f32 };
/// Mirrors `Clump` in shaders/live.slang.
pub const Clump = extern struct { at: [3]f32, age: f32, velocity: [3]f32, size: f32 };
/// Steps of the water a step of the foam, and of shaders/livedeep.slang: pressed by the surface of a step ago, waves only
/// die a little sooner. Mirrored in shaders/livefoam.slang and shaders/livespray.slang.
const foam_steps = 2;

/// Water that falls into other water: rings run out from where it lands, and it is white there.
pub const Pour = struct {
    /// World x and z, and how far out it lands.
    at: [2]f32,
    radius: f32,
    /// How deep a still layer of water would weigh on the surface as much: 0.01 for a trickle, 0.1 for a fall.
    weight: f32,
};

/// Something round and upright that stands in the water, such as a pile: waves part and swirl round it.
pub const Post = struct {
    /// World x and z.
    at: [2]f32,
    radius: f32,
};

/// Mirrors `Live` in shaders/live.slang.
pub const Uniform = extern struct {
    corner: [2]f32,
    cell: f32,
    step: f32,
    shift: [2]i32,
    fresh: u32,
    on: f32,
    map: [4]f32,
    shore: [4]f32,
    level: f32,
    pours: u32,
    tide: f32,
    posts: u32,
    lively: u32,
    side: u32,
    wind: [2]f32,
    foam_side: u32,
    flecks: u32,
    clumps: u32,
    cells: u32,
    pour: [max_pours][4]f32,
    post: [max_posts][4]f32,
};

/// The sea as the window meets it: `map`, `shore` and `tile[2]` of its uniform, the wind over it along x and z, and whether its
/// breakers throw white water.
pub const SeaState = struct { map: [4]f32, shore: [4]f32, tide: f32, wind: [2]f32, throws: bool };

pub const Live = struct {
    /// Cleared, water is drawn as it is without it.
    on: bool = true,
    detail: Detail,
    ground: format.Ground,
    /// The window's corner in cells from the world's origin, and the time it has come to; null before the first step.
    corner: [2]i32 = .{ 0, 0 },
    time: ?f64 = null,
    /// Of the cells: which of the two buffers holds them.
    current: u1 = 0,
    /// What the next `draw` does.
    steps: u32 = 0,
    moved: bool = false,
    /// Steps the water is ahead of its foam.
    foam_behind: u32 = 0,
    drawn: bool = false,
    /// Whether any of the sea may lie in the window.
    salt: bool = false,
    /// Whether that sea may break, or be broken by what falls in; and whether the foam's map may hold any.
    lively: bool = false,
    foamed: bool = true,
    pours: [max_pours]Pour = undefined,
    pour_count: usize = 0,
    posts: [max_posts]Post = undefined,
    post_count: usize = 0,

    uniform: gpu.Buffer,
    states: [2]gpu.Buffer,
    bed: gpu.Buffer,
    still: gpu.Texture,
    /// The surface smoothed, and what shaders/livedeep.slang's cs_hold makes of it.
    smoothed: [levels_smoothed]gpu.Texture,
    held: gpu.Buffer,
    /// What shaders/liveshape.slang's fs_shape, fs_flow, fs_way and fs_nets draw.
    shape: gpu.Texture,
    flow: gpu.Texture,
    way: gpu.Texture,
    nets: gpu.Texture,
    /// Where the sea throws white water, how what is seen goes, metres a second along x and z: the `flow`, and the roll over it; and how
    /// many throws ago what a crest let go came by, and how much of it (src/render/surf.zig).
    moves: ?gpu.Texture,
    /// Its foam's map (shaders/livelay.slang).
    foam: gpu.Texture,
    /// What flies over it (shaders/livespray.slang).
    spray: gpu.Buffer,
    flecks: gpu.Buffer,
    laid: gpu.Buffer,
    /// Stands in for the shore's map where there is no sea.
    none: gpu.Texture,
    spray_pipeline: gpu.ComputePipeline,
    foam_pipeline: gpu.ComputePipeline,
    clear_pipeline: gpu.ComputePipeline,
    lay_pipeline: gpu.RenderPipeline,
    /// Of each buffer.
    foam_groups: [2]gpu.BindGroup,
    spray_groups: [2]gpu.BindGroup,
    clear_group: gpu.BindGroup,
    lay_group: gpu.BindGroup,
    bed_pipeline: gpu.ComputePipeline,
    move_pipeline: gpu.ComputePipeline,
    step_pipeline: gpu.ComputePipeline,
    sides_pipeline: gpu.ComputePipeline,
    still_pipeline: gpu.RenderPipeline,
    look_pipelines: [4]gpu.RenderPipeline,
    first_pipeline: gpu.RenderPipeline,
    smooth_pipeline: gpu.RenderPipeline,
    hold_pipeline: gpu.ComputePipeline,
    bed_group: gpu.BindGroup,
    /// Of each buffer.
    first_groups: [2]gpu.BindGroup,
    hold_groups: [2]gpu.BindGroup,
    /// Each level but the first, from the one before.
    smooth_groups: [levels_smoothed - 1]gpu.BindGroup,
    still_group: gpu.BindGroup,
    /// From the first buffer to the second and back.
    move_groups: [2]gpu.BindGroup,
    step_groups: [2]gpu.BindGroup,
    /// In each buffer.
    sides_groups: [2]gpu.BindGroup,
    /// Of each buffer, for each of `look_pipelines`.
    look_groups: [2][4]gpu.BindGroup,

    const look_bindings = [_]gpu.Binding{ .storage, .uniform, .storage, .texture };

    /// Over the terrain whose height field `ground` is a copy of. `ribbon` holds the streams' vertices, `shore_map` is the
    /// sea's, if there is one.
    pub fn init(d: *gpu.Device, ground: format.Ground, terrain: struct { uniform: gpu.Buffer, heights: gpu.Texture }, ribbon: gpu.Buffer, shore_map: ?gpu.Texture, detail: Detail) !Live {
        const side = detail.side;
        const cells = side * side;
        const foam_side = detail.foam_side;
        const target: gpu.TextureDesc = .{ .width = side, .height = side, .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } };
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        const state: gpu.BufferDesc = .{ .size = (@as(u64, cells) + 1) * @sizeOf(Cell), .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } };
        const states = [2]gpu.Buffer{ try d.createBuffer(state), try d.createBuffer(state) };
        const bed = try d.createBuffer(.{ .size = 2 * cells * 4, .usage = .{ .storage = true } });
        const still = try d.createTexture(target);
        const none = try d.createTexture(.{ .width = 1, .height = 1, .format = .rgba16_float, .usage = .{ .sampled = true, .copy_dst = true } });
        d.writeTexture(none, 0, 0, &@as([8]u8, @splat(0)));
        const bed_pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/livebed")), .entry = "cs_main", .workgroup_size = 64, .bindings = &.{ .uniform, .uniform, .texture, .texture, .storage } });
        const held = try d.createBuffer(.{ .size = cells * 4, .usage = .{ .storage = true } });
        const step_pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/livestep")), .entry = "cs_step", .workgroup_size = 64, .bindings = &.{ .uniform, .storage, .storage, .texture, .storage, .storage } });
        const deep = try d.createShaderModule(@embedFile("shaders/livedeep"));
        const deep_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .texture } ++ @as([levels_smoothed]gpu.Binding, @splat(.texture)) ++ [_]gpu.Binding{ .sampler, .storage };
        const first_pipeline = try d.createRenderPipeline(.{ .module = deep, .vertex_entry = "vs_main", .fragment_entry = "fs_first", .color_format = .rg16_float, .cull_mode = .none, .bindings = deep_bindings[0..4] });
        const hold_pipeline = try d.createComputePipeline(.{ .module = deep, .entry = "cs_hold", .workgroup_size = 64, .bindings = &deep_bindings });
        const smooth_pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/livesmooth")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rg16_float, .cull_mode = .none, .bindings = &.{ .texture, .sampler } });
        var smoothed: [levels_smoothed]gpu.Texture = undefined;
        inline for (&smoothed, 1..) |*t, l| t.* = try d.createTexture(.{ .width = side >> l, .height = side >> l, .format = .rg16_float, .usage = .{ .render_target = true, .sampled = true } });
        const sides = try d.createShaderModule(@embedFile("shaders/livesides"));
        const sides_bindings = [_]gpu.Binding{ .uniform, .storage, .texture, .texture, .sampler, .storage, .storage };
        const sides_pipeline = try d.createComputePipeline(.{ .module = sides, .entry = "cs_sides", .workgroup_size = 64, .bindings = sides_bindings[0..6] });
        const move_pipeline = try d.createComputePipeline(.{ .module = sides, .entry = "cs_move", .workgroup_size = 64, .bindings = &sides_bindings });
        const still_pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/livestill")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &.{ .uniform, .storage } });
        const look = try d.createShaderModule(@embedFile("shaders/liveshape"));
        var look_pipelines: [4]gpu.RenderPipeline = undefined;
        for (&look_pipelines, [_][:0]const u8{ "fs_shape", "fs_flow", "fs_way", "fs_nets" }, [_]usize{ 4, 2, 2, 2 }) |*p, entry, n| {
            p.* = try d.createRenderPipeline(.{ .module = look, .vertex_entry = "vs_main", .fragment_entry = entry, .color_format = .rgba16_float, .cull_mode = .none, .bindings = look_bindings[0..n] });
        }
        const sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge });
        const foam = try d.createTexture(.{ .width = foam_side, .height = foam_side, .format = .rg16_float, .usage = .{ .render_target = true, .sampled = true } });
        const foam_flecks = try d.createBuffer(.{ .size = detail.flecks * @sizeOf(Fleck), .usage = .{ .storage = true } });
        const laid = try d.createBuffer(.{ .size = foam_side * foam_side * @sizeOf([2]u32), .usage = .{ .storage = true } });
        const foam_code: []const u8, const spray_code: []const u8 = if (detail.throws) .{ @embedFile("shaders/livefoam_throws"), @embedFile("shaders/livespray_throws") } else .{ @embedFile("shaders/livefoam"), @embedFile("shaders/livespray") };
        const foam_pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(foam_code), .entry = "cs_flecks", .workgroup_size = 64, .bindings = &.{ .uniform, .storage, .texture, .sampler, .storage, .storage, .storage } });
        const spray_pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(spray_code), .entry = "cs_spray", .workgroup_size = 64, .bindings = &.{ .uniform, .storage, .storage, .storage } });
        const clear_pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/liveclear")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{.storage} });
        const lay_pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/livelay")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rg16_float, .cull_mode = .none, .bindings = &.{ .uniform, .storage } });
        var self: Live = .{
            .detail = detail,
            .foam = foam,
            .flecks = foam_flecks,
            .laid = laid,
            .none = none,
            .spray = try d.createBuffer(.{ .size = detail.clumps * @sizeOf(Clump), .usage = .{ .storage = true, .copy_src = true } }),
            .spray_pipeline = spray_pipeline,
            .spray_groups = undefined,
            .foam_pipeline = foam_pipeline,
            .clear_pipeline = clear_pipeline,
            .lay_pipeline = lay_pipeline,
            .foam_groups = undefined,
            .clear_group = try d.createBindGroup(clear_pipeline, &.{.{ .buffer = laid }}),
            .lay_group = try d.createBindGroup(lay_pipeline, &.{ .{ .buffer = uniform }, .{ .buffer = laid } }),
            .ground = ground,
            .uniform = uniform,
            .states = states,
            .bed = bed,
            .still = still,
            .smoothed = smoothed,
            .held = held,
            .first_pipeline = first_pipeline,
            .smooth_pipeline = smooth_pipeline,
            .hold_pipeline = hold_pipeline,
            .first_groups = undefined,
            .hold_groups = undefined,
            .smooth_groups = undefined,
            .shape = try d.createTexture(target),
            .flow = try d.createTexture(target),
            .way = try d.createTexture(target),
            .nets = try d.createTexture(target),
            .moves = if (detail.throws) try d.createTexture(.{ .width = side, .height = side, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } }) else null,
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
        for (&self.smooth_groups, smoothed[0 .. levels_smoothed - 1]) |*g, t| g.* = try d.createBindGroup(smooth_pipeline, &.{ .{ .texture = t }, .{ .sampler = sampler } });
        for (0..2) |i| {
            var deep_resources = [_]gpu.Resource{ .{ .buffer = uniform }, .{ .buffer = states[i] }, .{ .buffer = bed }, .{ .texture = still } } ++ @as([levels_smoothed]gpu.Resource, @splat(.{ .texture = still })) ++ [_]gpu.Resource{ .{ .sampler = sampler }, .{ .buffer = held } };
            for (deep_resources[4..][0..levels_smoothed], smoothed) |*o, t| o.* = .{ .texture = t };
            self.first_groups[i] = try d.createBindGroup(first_pipeline, deep_resources[0..4]);
            self.hold_groups[i] = try d.createBindGroup(hold_pipeline, &deep_resources);
            self.foam_groups[i] = try d.createBindGroup(foam_pipeline, &.{ .{ .buffer = uniform }, .{ .buffer = states[i] }, .{ .texture = foam }, .{ .sampler = sampler }, .{ .buffer = foam_flecks }, .{ .buffer = laid }, .{ .buffer = self.spray } });
            self.spray_groups[i] = try d.createBindGroup(spray_pipeline, &.{ .{ .buffer = uniform }, .{ .buffer = states[i] }, .{ .buffer = bed }, .{ .buffer = self.spray } });
            self.step_groups[i] = try d.createBindGroup(step_pipeline, &.{ .{ .buffer = uniform }, .{ .buffer = states[i] }, .{ .buffer = bed }, .{ .texture = still }, .{ .buffer = held }, .{ .buffer = states[1 - i] } });
            const sides_resources = [_]gpu.Resource{ .{ .buffer = uniform }, .{ .buffer = bed }, .{ .texture = still }, .{ .texture = shore_map orelse none }, .{ .sampler = sampler } };
            self.sides_groups[i] = try d.createBindGroup(sides_pipeline, &(sides_resources ++ [_]gpu.Resource{.{ .buffer = states[i] }}));
            self.move_groups[i] = try d.createBindGroup(move_pipeline, &(sides_resources ++ [_]gpu.Resource{ .{ .buffer = states[1 - i] }, .{ .buffer = states[i] } }));
            const look_resources = [_]gpu.Resource{ .{ .buffer = states[i] }, .{ .buffer = uniform }, .{ .buffer = bed }, .{ .texture = still } };
            self.look_groups[i] = .{ try d.createBindGroup(look_pipelines[0], &look_resources), try d.createBindGroup(look_pipelines[1], look_resources[0..2]), try d.createBindGroup(look_pipelines[2], look_resources[0..2]), try d.createBindGroup(look_pipelines[3], look_resources[0..2]) };
        }
        return self;
    }

    /// Not while a frame that uses it is being recorded.
    pub fn deinit(self: *Live, d: *gpu.Device) void {
        for ([_]gpu.Texture{ self.still, self.shape, self.flow, self.way, self.nets, self.foam, self.none } ++ self.smoothed) |t| d.destroyTexture(t);
        if (self.moves) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.bed, self.held, self.spray, self.flecks, self.laid } ++ self.states) |b| d.destroyBuffer(b);
    }

    /// What falls into the water from now on, in place of any before; past `max_pours` the rest are left out.
    pub fn setPours(self: *Live, pours: []const Pour) void {
        self.pour_count = @min(pours.len, max_pours);
        @memcpy(self.pours[0..self.pour_count], pours[0..self.pour_count]);
        self.moved = true;
    }

    /// What stands in the water from now on, in place of any before; past `max_posts` the rest are left out.
    pub fn setPosts(self: *Live, posts: []const Post) void {
        self.post_count = @min(posts.len, max_posts);
        @memcpy(self.posts[0..self.post_count], posts[0..self.post_count]);
        self.moved = true;
    }

    /// `shared.Taa.water`, `seconds` after the last frame.
    pub fn window(self: *const Live, seconds: f32) [4]f32 {
        const cell = self.detail.cell();
        return .{ cell * @as(f32, @floatFromInt(self.corner[0])), cell * @as(f32, @floatFromInt(self.corner[1])), 1.0 / @as(f32, wide), seconds };
    }

    /// Forgets the water it holds, so the next frame starts it anew.
    pub fn restart(self: *Live) void {
        self.time = null;
    }

    /// Where the window's corner belongs for an eye at `eye` that looks along `forward`, in cells.
    fn wanted(detail: Detail, eye: math.Vec3, forward: math.Vec3) [2]i32 {
        const flat = @sqrt(forward[0] * forward[0] + forward[2] * forward[2]);
        var out: [2]i32 = undefined;
        inline for (0..2, .{ 0, 2 }) |i, axis| {
            const middle = (eye[axis] + ahead * wide * forward[axis] / @max(flat, 0.2)) / detail.cell();
            out[i] = @as(i32, @intFromFloat(@floor(middle))) - @as(i32, @intCast(detail.side / 2));
        }
        return out;
    }

    /// Whether any water may lie in the window, the sea's at `level` or a stream's by `levels`; sets `salt`.
    fn wet(self: *Live, level: f32, levels: *const water.Levels) bool {
        const probes = 24;
        var fresh = false;
        self.salt = false;
        for (0..probes) |k| for (0..probes) |i| {
            const x = self.detail.cell() * @as(f32, @floatFromInt(self.corner[0])) + wide * (@as(f32, @floatFromInt(i)) + 0.5) / probes;
            const z = self.detail.cell() * @as(f32, @floatFromInt(self.corner[1])) + wide * (@as(f32, @floatFromInt(k)) + 0.5) / probes;
            self.salt = self.salt or self.ground.height(x, z) < level;
            fresh = fresh or levels.contains(.{ @intFromFloat(@floor(x / water.level_side)), @intFromFloat(@floor(z / water.level_side)) });
        };
        return self.salt or fresh;
    }

    /// Brings the window to `eye` and works out how many steps lead to `seconds`. `sea` is the sea's state then, `period`
    /// its waves'. False when no water is near; then `draw` does nothing and water is drawn without it.
    pub fn prepare(self: *Live, d: *gpu.Device, eye: math.Vec3, forward: math.Vec3, seconds: f64, sea: ?SeaState, levels: *const water.Levels) bool {
        self.steps = 0;
        const cell = self.detail.cell();
        const step = self.detail.step();
        const to = wanted(self.detail, eye, forward);
        var shift: [2]i32 = .{ to[0] - self.corner[0], to[1] - self.corner[1] };
        const first = self.time == null;
        const far = @max(@abs(shift[0]), @abs(shift[1]));
        var time = self.time orelse seconds;
        const fresh = first or far > self.detail.side / 2 or seconds < time - step or seconds > time + longest_gap;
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
            .cell = cell,
            .step = @floatCast(step),
            .side = self.detail.side,
            .foam_side = self.detail.foam_side,
            .flecks = self.detail.flecks,
            .clumps = self.detail.clumps,
            .cells = self.detail.side * self.detail.side,
            .shift = shift,
            .fresh = @intFromBool(fresh),
            .on = @floatFromInt(@intFromBool(self.drawn)),
            .map = if (sea) |s| s.map else .{ 0, 0, level, 0 },
            .shore = if (sea) |s| s.shore else .{ 0, 1, 0, 0 },
            .level = if (sea) |s| s.map[2] else @floor(eye[1]),
            .pours = 0,
            .tide = if (sea) |s| s.tide else 0,
            .posts = @intCast(self.post_count),
            .lively = 0,
            .wind = if (sea) |s| s.wind else .{ 0, 0 },
            .pour = @splat(@splat(0)),
            .post = @splat(@splat(0)),
        };
        // The clock at the first step.
        u.shore[0] -= @floatCast(seconds - time);
        for (self.pours[0..self.pour_count]) |f| {
            const in = [2]f32{ f.at[0] - u.corner[0], f.at[1] - u.corner[1] };
            if (@min(in[0], in[1]) < -f.radius or @max(in[0], in[1]) > wide + f.radius) continue;
            u.pour[u.pours] = .{ f.at[0], f.at[1], f.radius, f.weight };
            u.pours += 1;
        }
        const was_lively = self.lively;
        self.lively = self.salt and (u.pours > 0 or u.shore[2] >= breaks);
        u.lively = if (!self.lively) 0 else if (sea != null and sea.?.throws) 2 else 1;
        if (self.lively and !was_lively) self.foam_behind = 0;
        for (u.post[0..self.post_count], self.posts[0..self.post_count]) |*p, f| p.* = .{ f.at[0], f.at[1], f.radius, 0 };
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&u));
        if (steps > 0) d.writeBuffer(self.states[self.current], @as(u64, u.cells) * @sizeOf(Cell), std.mem.asBytes(&std.mem.zeroes(Cell)));
        return self.drawn;
    }

    /// The steps `prepare` found, and the textures they leave. `indices` draw the streams' ribbon, `index_count` of them.
    pub fn draw(self: *Live, r: *Renderer, frame: *gpu.Frame, indices: gpu.Buffer, args: gpu.Buffer, chunks: usize) void {
        if (self.steps == 0) return;
        const cells = self.detail.side * self.detail.side;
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
            self.dispatch(r, frame, self.bed_pipeline, self.bed_group, cells / 64);
            self.dispatch(r, frame, self.move_pipeline, self.move_groups[self.current], cells / 64);
            self.current = 1 - self.current;
            self.moved = false;
            // `held` was for the cells where they lay before.
            self.foam_behind = 0;
        }
        for (0..self.steps) |_| {
            if (self.lively and self.foam_behind == 0) {
                for (self.smoothed, 0..) |texture, l| self.fill(r, frame, texture, if (l == 0) self.first_pipeline else self.smooth_pipeline, if (l == 0) self.first_groups[self.current] else self.smooth_groups[l - 1]);
                self.dispatch(r, frame, self.hold_pipeline, self.hold_groups[self.current], cells / 64);
            }
            self.dispatch(r, frame, self.step_pipeline, self.step_groups[self.current], cells / 64);
            self.current = 1 - self.current;
            self.dispatch(r, frame, self.sides_pipeline, self.sides_groups[self.current], 4 * rim * self.detail.side / 64);
            self.foam_behind += 1;
            if (self.foam_behind < foam_steps) continue;
            self.foam_behind = 0;
            if (!self.lively and !self.foamed) continue;
            self.foamed = self.lively;
            self.dispatch(r, frame, self.clear_pipeline, self.clear_group, self.detail.foam_side * self.detail.foam_side / 256);
            if (self.lively) {
                self.dispatch(r, frame, self.spray_pipeline, self.spray_groups[self.current], self.detail.clumps / 64);
                self.dispatch(r, frame, self.foam_pipeline, self.foam_groups[self.current], self.detail.flecks / 64);
            }
            self.fill(r, frame, self.foam, self.lay_pipeline, self.lay_group);
        }
        self.steps = 0;
        // The last two are for foam and curling crests alone.
        const looks: usize = if (self.lively) 4 else 2;
        for (self.look_pipelines[0..looks], self.look_groups[self.current][0..looks], ([_]gpu.Texture{ self.shape, self.flow, self.way, self.nets })[0..looks]) |pipeline, group, texture| self.fill(r, frame, texture, pipeline, group);
    }

    /// Draws all of `texture`.
    fn fill(_: *const Live, r: *Renderer, frame: *gpu.Frame, texture: gpu.Texture, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        r.label("live water");
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = texture } });
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.draw(3, 1);
        pass.end();
    }

    /// Each in a pass of its own, as steps in one would not wait for each other.
    fn dispatch(_: *const Live, r: *Renderer, frame: *gpu.Frame, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, groups: u32) void {
        r.label("live water");
        var pass = frame.beginComputePass();
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(groups);
        pass.end();
    }
};

test "the window lies ahead of the eye, and stands under one that looks straight down" {
    const middle = 256;
    const level = Live.wanted(.{}, .{ 10, 2, -4 }, .{ 0, 0, -1 });
    try std.testing.expectEqual(80 - middle, level[0]);
    try std.testing.expect(level[1] < -32 - middle - 90);
    try std.testing.expectEqual([2]i32{ 80 - middle, -32 - middle }, Live.wanted(.{}, .{ 10, 2, -4 }, .{ 0, -1, 0 }));
    try std.testing.expectEqual([2]i32{ 160 - 512, -64 - 512 }, Live.wanted(.{ .side = 1024 }, .{ 10, 2, -4 }, .{ 0, -1, 0 }));
}
