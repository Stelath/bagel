const std = @import("std");
const bagel = @import("bagel");
const gpu = bagel.gpu;
const math = @import("math");
const format = @import("world_format");
const Passes = bagel.Passes;
const Lace = @import("lace.zig").Lace;

const wide = 64;
pub const Detail = struct {
    side: u32 = 512,
    foam_side: u32 = 2048,
    lace_side: u32 = 4096,
    flecks: u32 = 1 << 18,
    clumps: u32 = 1 << 14,
    throws: bool = false,

    pub fn setQuality(self: *Detail, quality: bagel.Quality) void {
        self.* = switch (quality) {
            .ultra => .{ .side = 768, .foam_side = 3072, .flecks = 9 << 16, .clumps = 1 << 15 },
            else => .{},
        };
    }

    pub fn refined(self: Detail, by: u32) Detail {
        return .{ .side = self.side * by, .foam_side = self.foam_side * @min(by, 2), .lace_side = self.lace_side * @min(by, 2), .flecks = self.flecks * by, .clumps = self.clumps * by, .throws = self.throws };
    }

    fn foamSteps(self: Detail) u32 {
        return @max(self.side / 256, 2);
    }

    pub fn cell(self: Detail) f32 {
        return wide / @as(f32, @floatFromInt(self.side));
    }

    pub fn step(self: Detail) f64 {
        return 1.0 / (steps_per_metre * @as(f64, @floatFromInt(self.side)) / wide);
    }
};
const steps_per_metre = 15.0;
const deepest = 2.5;
comptime {
    std.debug.assert(@sqrt(9.81 * (deepest + 0.5)) / steps_per_metre < 0.48);
}
const warm_steps = .{ 1200, 240 };
const longest_gap = 2;
const ahead = 0.38;
const max_pours = 32;
const max_posts = 32;
const breaks = 0.08;
const levels_smoothed = 7;
pub const Cell = extern struct { h: f32, qx: f32, qz: f32, foam: f32, film: f32, damp: f32, air: f32, curl: f32, way: [2]f32, net_a: [2]f32, net_b: [2]f32 };
pub const Fleck = extern struct { at: [2]f32, life: f32, age: f32 };
pub const Clump = extern struct { at: [3]f32, age: f32, velocity: [3]f32, size: f32 };

pub const Pour = struct {
    at: [2]f32,
    radius: f32,
    weight: f32,
};

pub const Post = struct {
    at: [2]f32,
    radius: f32,
};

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

pub const SeaState = struct { map: [4]f32, shore: [4]f32, tide: f32, wind: [2]f32, throws: bool };

pub const Live = struct {
    on: bool = true,
    detail: Detail,
    ground: format.Ground,
    corner: [2]i32 = .{ 0, 0 },
    time: ?f64 = null,
    current: u1 = 0,
    steps: u32 = 0,
    moved: bool = false,
    foam_behind: u32 = 0,
    drawn: bool = false,
    salt: bool = false,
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
    smoothed: [levels_smoothed]gpu.Texture,
    held: gpu.Buffer,
    shape: gpu.Texture,
    flow: gpu.Texture,
    way: gpu.Texture,
    nets: gpu.Texture,
    moves: ?gpu.Texture,
    foam: gpu.Texture,
    spray: gpu.Buffer,
    flecks: gpu.Buffer,
    laid: gpu.Buffer,
    lace: ?Lace,
    none: gpu.Texture,
    spray_pipeline: gpu.ComputePipeline,
    foam_pipeline: gpu.ComputePipeline,
    clear_pipeline: gpu.ComputePipeline,
    lay_pipeline: gpu.RenderPipeline,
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
    bed_group: ?gpu.BindGroup = null,
    first_groups: [2]gpu.BindGroup,
    hold_groups: [2]gpu.BindGroup,
    smooth_groups: [levels_smoothed - 1]gpu.BindGroup,
    still_group: gpu.BindGroup,
    move_groups: [2]gpu.BindGroup,
    step_groups: [2]gpu.BindGroup,
    sides_groups: [2]gpu.BindGroup,
    look_groups: [2][4]gpu.BindGroup,

    const look_bindings = [_]gpu.Binding{ .storage, .uniform, .storage, .texture };

    pub fn init(d: *gpu.Device, ground: format.Ground, ribbon: gpu.Buffer, shore_map: ?gpu.Texture, detail: Detail) !Live {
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
            .lace = if (detail.throws) try .init(d, detail.lace_side, detail, uniform, states) else null,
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

    pub fn deinit(self: *Live, d: *gpu.Device) void {
        for ([_]gpu.Texture{ self.still, self.shape, self.flow, self.way, self.nets, self.foam, self.none } ++ self.smoothed) |t| d.destroyTexture(t);
        if (self.moves) |t| d.destroyTexture(t);
        if (self.lace) |*l| l.deinit(d);
        for ([_]gpu.Buffer{ self.uniform, self.bed, self.held, self.spray, self.flecks, self.laid } ++ self.states) |b| d.destroyBuffer(b);
    }

    pub fn liesOn(self: *Live, d: *gpu.Device, ground: bagel.Ground) !void {
        self.bed_group = try d.createBindGroup(self.bed_pipeline, &.{ .{ .buffer = self.uniform }, .{ .buffer = ground.uniform }, .{ .texture = ground.heights }, .{ .texture = self.still }, .{ .buffer = self.bed } });
    }

    pub fn setPours(self: *Live, pours: []const Pour) void {
        self.pour_count = @min(pours.len, max_pours);
        @memcpy(self.pours[0..self.pour_count], pours[0..self.pour_count]);
        self.moved = true;
    }

    pub fn setPosts(self: *Live, posts: []const Post) void {
        self.post_count = @min(posts.len, max_posts);
        @memcpy(self.posts[0..self.post_count], posts[0..self.post_count]);
        self.moved = true;
    }

    pub fn window(self: *const Live, seconds: f32) [4]f32 {
        const cell = self.detail.cell();
        return .{ cell * @as(f32, @floatFromInt(self.corner[0])), cell * @as(f32, @floatFromInt(self.corner[1])), 1.0 / @as(f32, wide), seconds };
    }

    pub fn restart(self: *Live) void {
        self.time = null;
    }

    fn wanted(detail: Detail, eye: math.Vec3, forward: math.Vec3) [2]i32 {
        const flat = @sqrt(forward[0] * forward[0] + forward[2] * forward[2]);
        var out: [2]i32 = undefined;
        inline for (0..2, .{ 0, 2 }) |i, axis| {
            const middle = (eye[axis] + ahead * wide * forward[axis] / @max(flat, 0.2)) / detail.cell();
            out[i] = @as(i32, @intFromFloat(@floor(middle))) - @as(i32, @intCast(detail.side / 2));
        }
        return out;
    }

    fn wet(self: *Live, level: f32, levels: *const format.StreamLevels) bool {
        const probes = 24;
        var fresh = false;
        self.salt = false;
        for (0..probes) |k| for (0..probes) |i| {
            const x = self.detail.cell() * @as(f32, @floatFromInt(self.corner[0])) + wide * (@as(f32, @floatFromInt(i)) + 0.5) / probes;
            const z = self.detail.cell() * @as(f32, @floatFromInt(self.corner[1])) + wide * (@as(f32, @floatFromInt(k)) + 0.5) / probes;
            self.salt = self.salt or self.ground.height(x, z) < level;
            fresh = fresh or levels.contains(.{ @intFromFloat(@floor(x / format.stream_level_side)), @intFromFloat(@floor(z / format.stream_level_side)) });
        };
        return self.salt or fresh;
    }

    pub fn prepare(self: *Live, d: *gpu.Device, eye: math.Vec3, forward: math.Vec3, seconds: f64, sea: ?SeaState, levels: *const format.StreamLevels) bool {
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
            time = seconds - step * @as(f64, if (first) warm_steps[0] else warm_steps[1]);
        } else if (far <= self.detail.side / 64) {
            shift = .{ 0, 0 };
        } else for (&shift) |*s| {
            const stride: i32 = @intCast(3 * self.detail.side / 64);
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

    pub fn draw(self: *Live, passes: *Passes, frame: *gpu.Frame, indices: gpu.Buffer, args: gpu.Buffer, chunks: usize) void {
        if (self.steps == 0) return;
        const cells = self.detail.side * self.detail.side;
        if (self.moved) {
            passes.label("live water");
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = self.still, .clear = .{ 0, 0, 0, 0 } } });
            if (chunks > 0) {
                pass.setPipeline(self.still_pipeline);
                pass.setBindGroup(self.still_group);
                pass.setIndexBuffer(indices);
                for (0..chunks) |c| pass.drawIndexedIndirect(args, @as(u64, c) * 20);
            }
            pass.end();
            self.dispatch(passes, frame, self.bed_pipeline, self.bed_group.?, cells / 64);
            self.dispatch(passes, frame, self.move_pipeline, self.move_groups[self.current], cells / 64);
            self.current = 1 - self.current;
            self.moved = false;
            self.foam_behind = 0;
        }
        for (0..self.steps) |_| {
            if (self.lively and self.foam_behind == 0) {
                for (self.smoothed, 0..) |texture, l| fill(passes, frame, texture, if (l == 0) self.first_pipeline else self.smooth_pipeline, if (l == 0) self.first_groups[self.current] else self.smooth_groups[l - 1]);
                self.dispatch(passes, frame, self.hold_pipeline, self.hold_groups[self.current], cells / 64);
            }
            self.dispatch(passes, frame, self.step_pipeline, self.step_groups[self.current], cells / 64);
            self.current = 1 - self.current;
            self.dispatch(passes, frame, self.sides_pipeline, self.sides_groups[self.current], self.detail.side * self.detail.side / 512);
            self.foam_behind += 1;
            if (self.foam_behind < self.detail.foamSteps()) continue;
            self.foam_behind = 0;
            if (self.lively) if (self.lace) |*l| l.step(passes, frame, self.current);
            if (!self.lively and !self.foamed) continue;
            self.foamed = self.lively;
            self.dispatch(passes, frame, self.clear_pipeline, self.clear_group, self.detail.foam_side * self.detail.foam_side / 256);
            if (self.lively) {
                self.dispatch(passes, frame, self.spray_pipeline, self.spray_groups[self.current], self.detail.clumps / 64);
                self.dispatch(passes, frame, self.foam_pipeline, self.foam_groups[self.current], self.detail.flecks / 64);
            }
            fill(passes, frame, self.foam, self.lay_pipeline, self.lay_group);
        }
        self.steps = 0;
        if (self.lively) if (self.lace) |*l| l.lessen(passes, frame);
        const looks: usize = if (self.lively) 4 else 2;
        for (self.look_pipelines[0..looks], self.look_groups[self.current][0..looks], ([_]gpu.Texture{ self.shape, self.flow, self.way, self.nets })[0..looks]) |pipeline, group, texture| fill(passes, frame, texture, pipeline, group);
    }

    fn dispatch(_: *const Live, passes: *Passes, frame: *gpu.Frame, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, groups: u32) void {
        passes.label("live water");
        var pass = frame.beginComputePass();
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(groups);
        pass.end();
    }
};

pub fn fill(passes: *Passes, frame: *gpu.Frame, texture: gpu.Texture, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
    passes.label("live water");
    var pass = frame.beginRenderPass(.{ .color = .{ .texture = texture } });
    pass.setPipeline(pipeline);
    pass.setBindGroup(group);
    pass.draw(3, 1);
    pass.end();
}

test "the window lies ahead of the eye, and stands under one that looks straight down" {
    const middle = 256;
    const level = Live.wanted(.{}, .{ 10, 2, -4 }, .{ 0, 0, -1 });
    try std.testing.expectEqual(80 - middle, level[0]);
    try std.testing.expect(level[1] < -32 - middle - 90);
    try std.testing.expectEqual([2]i32{ 80 - middle, -32 - middle }, Live.wanted(.{}, .{ 10, 2, -4 }, .{ 0, -1, 0 }));
    try std.testing.expectEqual([2]i32{ 160 - 512, -64 - 512 }, Live.wanted(.{ .side = 1024 }, .{ 10, 2, -4 }, .{ 0, -1, 0 }));
}

test "layouts match slangc's reflection" {
    inline for (.{ "metal", "spirv", "wgsl" }) |kind| {
        const reflection = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/livesides/" ++ kind), .{});
        defer reflection.deinit();
        try bagel.expectLayout(Uniform, reflection.value, "live");
        try bagel.expectLayout(Cell, reflection.value, "from");
    }
}
