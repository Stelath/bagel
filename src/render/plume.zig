//! A thick cloud of what is thrown up fast: powder snow behind a machine or a skier, dust behind a car, ash. A box of air goes
//! with the camera, far longer and finer than the one all grains fly in (flow.zig), and carries its matter in cells half as wide:
//! jets drive it and fill it, what it holds weighs it down, it rolls up, stops at the ground and thins out
//! (shaders/plumestep.slang, plumecarry.slang; the pressure is flow.zig's). The sun goes through it to each cell
//! (plumelight.slang), is thrown on inside it (volume.zig), and the view goes through it at the picture's own size, its edges torn finer than its cells by noise that
//! goes with the matter, as film's clouds have it (plumeview.slang). It lies over the finished picture, before the lens and under
//! the grains. A game that asks for none pays nothing, nor does one while there is none about.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const flow = @import("flow.zig");
const volume = @import("volume.zig");
const viewOf = @import("grains.zig").viewOf;
const Groups = @import("lens.zig").Lens.Groups;
const Environment = @import("environment.zig").Environment;

/// The box about the camera and what is in it. The first four are its own; the rest may change as it goes (`Plume.box`).
pub const Box = struct {
    /// Cells of its air along x, y and z, x a multiple of 2; and metres of one. What it carries has cells half as wide.
    cells: [3]u32 = .{ 96, 48, 320 },
    cell: f32 = 0.14,
    /// Metres from the camera to its lowest corner; along y from the ground.
    from: math.Vec3 = .{ -6.7, -0.14, -22.4 },
    /// Turns its pressure is gone over a frame.
    turns: u32 = 24,
    /// How high the ground lies.
    ground: f32 = 0,
    /// The share of light its grains send on.
    colour: [3]f32 = .{ 0.9999, 0.99995, 0.99999 },
    /// Metres a second that it sinks through still air, and the share of it that thins out a second.
    sinks: f32 = 0.35,
    thins: f32 = 0.12,
    /// How far noise tears its edges, 0 to 1.
    torn: f32 = 0.7,
};

/// Where it is thrown up this frame; a jet that keeps on is given every frame.
pub const Jet = struct {
    at: math.Vec3,
    /// From `at` to either end of the edge it comes off.
    along: math.Vec3 = @splat(0),
    /// Metres round about it: at least two of the box's cells.
    round: f32 = 0.4,
    /// The way it has gone since the last frame, all along which it throws.
    moved: math.Vec3 = @splat(0),
    /// Metres a second, and of its own turmoil.
    velocity: math.Vec3,
    turmoil: f32 = 1,
    /// How thick it leaves: optical depths a metre. Powder snow at half a kilogram a cubic metre has 8.
    thick: f32 = 8,
    /// 0 for an even jet, 1 for one torn into clots.
    uneven: f32 = 0.6,
};

pub const max_jets = 16;
const noise_side = 128;
/// Pairs of rounds a frame that its light is handed on: a wall two metres thick settles in some ten frames.
const light_rounds = 3;
/// Metres past its box that it lights the ground.
const lights = 8;

const JetRow = extern struct { at: [4]f32, along: [4]f32, moved: [4]f32, velocity: [4]f32 };
/// Mirrors `Plume` in shaders/plume.slang.
pub const Row = extern struct {
    corner: [4]f32 = @splat(0),
    was: [4]f32 = @splat(0),
    wind: [4]f32 = @splat(0),
    colour: [4]f32 = @splat(0),
    size: [4]u32 = @splat(0),
    turn: [4]u32 = @splat(0),
    shift: [4]i32 = @splat(0),
    clock: [4]f32 = @splat(0),
    scene: [4]f32 = @splat(1),
    veil: [3][4]f32 = @splat(@splat(0)),
    glow: [4]f32 = @splat(0),
    sun: [4]f32 = @splat(0),
    jets: [max_jets]JetRow = undefined,
};

pub const Plume = struct {
    box: Box,
    row: Row = .{},
    jet_count: u32 = 0,
    fresh: bool = true,
    /// The box's lowest corner, in cells from the world's middle.
    at: [3]i32 = @splat(0),
    time: f32 = 0,
    /// Seconds till what was thrown last is gone.
    left: f32 = 0,
    uniform: gpu.Buffer,
    view: gpu.Buffer,
    air: gpu.Texture,
    next: gpu.Texture,
    /// In turns: `now` is this frame's.
    matter: [2]gpu.Texture,
    now: u1 = 0,
    lit: gpu.Texture,
    /// Its light thrown many times, in cells two of its air's wide.
    light: volume.Grid,
    cells: gpu.ComputePipeline,
    cells_groups: ?[2]gpu.BindGroup = null,
    noise: gpu.Texture,
    clamped: gpu.Sampler,
    tiled: gpu.Sampler,
    projection: flow.Projection,
    step_pipeline: gpu.ComputePipeline,
    carry: gpu.ComputePipeline,
    make_noise: gpu.ComputePipeline,
    noise_group: gpu.BindGroup,
    noisy: bool = false,
    step_groups: [2]gpu.BindGroup,
    carry_groups: [2]gpu.BindGroup,
    veil_pipeline: gpu.RenderPipeline,
    veil_groups: [2]gpu.BindGroup,
    /// Without and with weather, each by the matter it reads.
    light_pipelines: [2]gpu.ComputePipeline,
    light_groups: ?[2][2]gpu.BindGroup = null,
    draw_pipelines: [2]gpu.RenderPipeline,
    canvas: ?struct { size: [2]u32, picture: gpu.Texture, depth: gpu.Texture } = null,
    /// Likewise, for one depth.
    draw_groups: [2][2]Groups = @splat(@splat(.{})),
    depth: ?gpu.Texture = null,

    pub fn init(d: *gpu.Device, box: Box, sky_bindings: []const gpu.Binding) !Plume {
        const count = box.cells[0] * box.cells[1] * box.cells[2];
        if (count == 0 or box.cells[0] % 2 != 0 or box.cells[1] % 2 != 0 or box.cells[2] % 2 != 0 or count % 128 != 0) return error.PlumeCells;
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Row), .usage = .{ .uniform = true, .copy_dst = true } });
        const fine: [3]u32 = .{ box.cells[0] * 2, box.cells[1] * 2, box.cells[2] * 2 };
        const air = try flow.volume(d, box.cells);
        const next = try flow.volume(d, box.cells);
        const matter: [2]gpu.Texture = .{ try flow.volume(d, fine), try flow.volume(d, fine) };
        const noise = try flow.volume(d, @splat(noise_side));
        const clamped = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge });
        const tiled = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .repeat });
        const step_pipeline = try flow.compute(d, @embedFile("shaders/plumestep"), &.{ .uniform, .texture, .texture, .texture, .sampler, .sampler, .image }, &.{});
        const carry = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plumecarry")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .uniform, .texture, .texture, .texture, .sampler, .sampler, .image } });
        const make_noise = try flow.compute(d, @embedFile("shaders/plumenoise"), &.{.image}, &.{});
        const veil_pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plumeveil")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &.{ .uniform, .texture, .texture, .texture, .sampler } });
        const lit = try flow.volume(d, box.cells);
        const light: volume.Grid = try .init(d, .{ box.cells[0] / 2, box.cells[1] / 2, box.cells[2] / 2 }, clamped);
        var veil_groups: [2]gpu.BindGroup = undefined;
        for (&veil_groups, matter) |*g, m| g.* = try d.createBindGroup(veil_pipeline, &.{ .{ .buffer = uniform }, .{ .texture = m }, .{ .texture = lit }, .{ .texture = light.many }, .{ .sampler = clamped } });
        var step_groups: [2]gpu.BindGroup = undefined;
        var carry_groups: [2]gpu.BindGroup = undefined;
        for (&step_groups, &carry_groups, 0..) |*s, *c, k| {
            s.* = try d.createBindGroup(step_pipeline, &.{ .{ .buffer = uniform }, .{ .texture = air }, .{ .texture = matter[k] }, .{ .texture = noise }, .{ .sampler = clamped }, .{ .sampler = tiled }, .{ .texture = next } });
            c.* = try d.createBindGroup(carry, &.{ .{ .buffer = uniform }, .{ .texture = air }, .{ .texture = matter[k] }, .{ .texture = noise }, .{ .sampler = clamped }, .{ .sampler = tiled }, .{ .texture = matter[1 - k] } });
        }
        var light_pipelines: [2]gpu.ComputePipeline = undefined;
        var draw_pipelines: [2]gpu.RenderPipeline = undefined;
        const own = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture, .texture, .texture, .texture, .texture, .sampler, .sampler };
        var all: [32]gpu.Binding = undefined;
        @memcpy(all[0..own.len], &own);
        @memcpy(all[own.len..][0..sky_bindings.len], sky_bindings);
        inline for (&light_pipelines, &draw_pipelines, .{ "", "_weather" }) |*l, *v, suffix| {
            l.* = try flow.compute(d, @embedFile("shaders/plumelight" ++ suffix), &.{ .uniform, .texture, .texture, .sampler, .sampler, .image }, sky_bindings);
            v.* = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/plumeview" ++ suffix)), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .depth = .{ .compare = .always, .write = true }, .cull_mode = .none, .bindings = all[0 .. own.len + sky_bindings.len] });
        }
        var projection: flow.Projection = try .init(d, uniform, next, air, count, "_plume");
        projection.turns = box.turns;
        return .{
            .box = box,
            .uniform = uniform,
            .view = try d.createBuffer(.{ .size = @sizeOf(shared.View), .usage = .{ .uniform = true, .copy_dst = true } }),
            .air = air,
            .next = next,
            .matter = matter,
            .lit = lit,
            .light = light,
            .cells = try flow.compute(d, @embedFile("shaders/plumecells"), &.{ .uniform, .texture, .texture, .texture, .sampler, .image }, sky_bindings),
            .noise = noise,
            .clamped = clamped,
            .tiled = tiled,
            .projection = projection,
            .step_pipeline = step_pipeline,
            .carry = carry,
            .make_noise = make_noise,
            .noise_group = try d.createBindGroup(make_noise, &.{.{ .texture = noise }}),
            .step_groups = step_groups,
            .carry_groups = carry_groups,
            .veil_pipeline = veil_pipeline,
            .veil_groups = veil_groups,
            .light_pipelines = light_pipelines,
            .draw_pipelines = draw_pipelines,
        };
    }

    pub fn deinit(self: *Plume, d: *gpu.Device) void {
        for ([_]gpu.Texture{ self.air, self.next, self.matter[0], self.matter[1], self.lit, self.noise }) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.view, self.projection.buffer }) |b| d.destroyBuffer(b);
        self.light.deinit(d);
        if (self.canvas) |c| for ([_]gpu.Texture{ c.picture, c.depth }) |t| d.destroyTexture(t);
    }

    /// Past `max_jets` a frame the rest are left out.
    pub fn throw(self: *Plume, j: Jet) void {
        if (self.jet_count == max_jets) return;
        self.row.jets[self.jet_count] = .{ .at = vec4(j.at, j.round), .along = vec4(j.along, j.uneven), .moved = vec4(j.moved, j.turmoil), .velocity = vec4(j.velocity, j.thick) };
        self.jet_count += 1;
        if (self.left <= 0) self.fresh = true;
        // Till under a hundredth is left of the thickest.
        self.left = 6 / @max(self.box.thins, 0.05);
    }

    /// Away with all there is of it.
    pub fn sweep(self: *Plume) void {
        self.fresh = true;
        self.left = 0;
        self.jet_count = 0;
    }

    pub fn about(self: *const Plume) bool {
        return self.left > 0;
    }

    /// The cell its lowest corner lies in about `eye`.
    fn cornerAt(box: Box, eye: math.Vec3) [3]i32 {
        var at: [3]i32 = undefined;
        inline for (&at, 0..) |*c, a| c.* = @intFromFloat(@floor((if (a == 1) box.ground + box.from[1] else eye[a] + box.from[a]) / box.cell));
        return at;
    }

    /// Rows from the world to a map of `box` as the sun sees it, its long side along the map's: across, along, and towards `sun`.
    fn veilOf(b: Box, corner: math.Vec3, sun: math.Vec3) [3][4]f32 {
        var side: math.Vec3 = undefined;
        inline for (0..3) |a| side[a] = @as(f32, @floatFromInt(b.cells[a])) * b.cell;
        const long: math.Vec3 = if (side[2] * side[2] * (1 - sun[2] * sun[2]) > side[0] * side[0] * (1 - sun[0] * sun[0])) .{ 0, 0, 1 } else .{ 1, 0, 0 };
        const along = math.normalize(long - sun * @as(math.Vec3, @splat(math.dot(long, sun))));
        var rows: [3][4]f32 = undefined;
        for (&rows, [_]math.Vec3{ math.cross(sun, along), along, sun }) |*row, axis| {
            var low = math.dot(axis, corner);
            var length: f32 = 0;
            inline for (0..3) |a| {
                low += @min(axis[a] * side[a], 0);
                length += @abs(axis[a] * side[a]);
            }
            row.* = vec4(axis / @as(math.Vec3, @splat(length)), -low / length);
        }
        return rows;
    }

    /// A frame on, before the scene is drawn.
    pub fn step(self: *Plume, d: *gpu.Device, frame: *gpu.Frame, r: *render.Renderer, eye: math.Vec3, e: Environment) !void {
        const b = self.box;
        const seconds = @min(r.frame_seconds, 0.05);
        self.left -= seconds;
        const last = self.at;
        self.at = cornerAt(b, eye);
        self.time = @mod(self.time + seconds, 1000);
        const row = &self.row;
        row.was = row.corner;
        row.was[3] = b.ground;
        for (0..3) |a| {
            const by = self.at[a] - last[a];
            row.corner[a] = @as(f32, @floatFromInt(self.at[a])) * b.cell;
            row.shift[a] = by;
            // Pressures of cells that stay in the box stay where they are kept.
            row.turn[a] = @intCast(@mod(self.at[a], @as(i32, @intCast(b.cells[a]))));
        }
        row.corner[3] = b.cell;
        if (self.fresh) row.was = row.corner[0..3].* ++ .{b.ground};
        const speed = e.weather.wind_speed;
        row.wind = .{ speed * @cos(e.weather.wind_direction), 0, speed * @sin(e.weather.wind_direction), b.thins };
        row.colour = b.colour ++ .{0};
        row.size = b.cells ++ .{self.jet_count};
        row.turn[3] = @intFromBool(self.fresh);
        const sides: [2]f32 = .{ @as(f32, @floatFromInt(b.cells[0])) * b.cell + 2 * lights, @as(f32, @floatFromInt(b.cells[2])) * b.cell + 2 * lights };
        row.glow = .{ row.corner[0] - lights, row.corner[2] - lights, 1 / sides[0], 1 / sides[1] };
        row.sun = vec4(e.sunLight(@max(eye[1], 0)) / @as(math.Vec3, @splat(render.light_unit)), 0);
        row.clock = .{ seconds, b.sinks, b.torn, 0 };
        if (r.targets) |t| row.scene = .{ @floatFromInt(t.size[0]), @floatFromInt(t.size[1]), self.time, 0 };
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(row));
        const count = b.cells[0] * b.cells[1] * b.cells[2];
        if (!self.noisy) flow.run(frame, r, "plume noise", self.make_noise, self.noise_group, noise_side * noise_side * noise_side / 64);
        self.noisy = true;
        flow.run(frame, r, "plume air", self.step_pipeline, self.step_groups[self.now], count / 64);
        self.projection.draw(frame, r, count, "plume pressure");
        flow.run(frame, r, "plume matter", self.carry, self.carry_groups[self.now], (count * 8 + 255) / 256);
        self.now = ~self.now;
        row.veil = veilOf(b, row.corner[0..3].*, e.sunDirection());
        d.writeBuffer(self.uniform, @offsetOf(Row, "veil"), std.mem.asBytes(&row.veil));
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = r.sky.tables, .load = .load } });
        r.label("plume shadow");
        pass.setPipeline(self.veil_pipeline);
        pass.setBindGroup(self.veil_groups[self.now]);
        pass.draw(12, 1);
        pass.end();
        self.fresh = false;
        self.jet_count = 0;
    }

    /// Lays it over `from`, the frame's picture at the surface's size, before what `depth` shows of the scene, once the frame's
    /// shadows are drawn. What it returns is good until the next frame.
    pub fn draw(self: *Plume, d: *gpu.Device, frame: *gpu.Frame, r: *render.Renderer, view: render.View, from: gpu.Texture, depth: gpu.Texture, weather: bool) !gpu.Texture {
        const out = d.size();
        d.writeBuffer(self.view, 0, std.mem.asBytes(&viewOf(view, out)));
        if (self.light_groups == null) {
            var groups: [2][2]gpu.BindGroup = undefined;
            for (0..2) |w| for (0..2) |k| {
                groups[w][k] = try d.createBindGroup(self.light_pipelines[w], &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .texture = self.matter[k] }, .{ .texture = self.noise }, .{ .sampler = self.clamped }, .{ .sampler = self.tiled }, .{ .texture = self.lit } } ++ r.sky.resources()));
            };
            self.light_groups = groups;
            var cells: [2]gpu.BindGroup = undefined;
            for (&cells, self.matter) |*g, m| g.* = try d.createBindGroup(self.cells, &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .texture = m }, .{ .texture = self.lit }, .{ .texture = self.light.many }, .{ .sampler = self.clamped }, .{ .texture = self.light.cells } } ++ r.sky.resources()));
            self.cells_groups = cells;
        }
        if (self.canvas) |c| if (!std.meta.eql(c.size, out)) {
            for ([_]gpu.Texture{ c.picture, c.depth }) |t| d.destroyTexture(t);
            self.canvas = null;
        };
        if (self.canvas == null) self.canvas = .{ .size = out, .picture = try d.createTexture(.{ .width = out[0], .height = out[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }), .depth = try d.createTexture(.{ .width = out[0], .height = out[1], .format = .depth32_float, .usage = .{ .render_target = true, .sampled = true } }) };
        const w = @intFromBool(weather);
        flow.run(frame, r, "plume light", self.light_pipelines[w], self.light_groups.?[w][self.now], self.box.cells[0] * self.box.cells[1] * self.box.cells[2] / 64);
        flow.run(frame, r, "plume cells", self.cells, self.cells_groups.?[self.now], (self.box.cells[0] * self.box.cells[1] * self.box.cells[2] / 8 + 63) / 64);
        var moved: [3]f32 = undefined;
        for (&moved, self.row.shift[0..3]) |*m, by| m.* = 0.5 * @as(f32, @floatFromInt(by));
        const kept: [3]f32 = @as(math.Vec3, @splat(1)) - @as(math.Vec3, self.box.colour);
        self.light.spread(d, frame, r, 2 * self.box.cell, if (self.row.turn[3] != 0) null else moved, kept, light_rounds);
        if (self.depth == null or !std.meta.eql(self.depth.?, depth)) {
            self.draw_groups = @splat(@splat(.{}));
            self.depth = depth;
        }
        const group = try self.draw_groups[w][self.now].get(d, self.draw_pipelines[w], from, &([_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .buffer = self.view }, .{ .texture = depth }, .{ .texture = from }, .{ .texture = self.matter[self.now] }, .{ .texture = self.lit }, .{ .texture = self.light.many }, .{ .texture = self.noise }, .{ .sampler = self.clamped }, .{ .sampler = self.tiled } } ++ r.sky.resources()));
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = self.canvas.?.picture }, .depth = .{ .texture = self.canvas.?.depth } });
        r.label("plume");
        pass.setPipeline(self.draw_pipelines[w]);
        pass.setBindGroup(group);
        pass.draw(3, 1);
        pass.end();
        return self.canvas.?.picture;
    }

    /// Once drawn, the depth of what shows of the scene, `size` pixels of it, and of the cloud where that hides it.
    /// shortcut: null at any scale but the picture's own, and grains then show before the cloud; draw it at the scene's size once a game needs both.
    pub fn seen(self: *const Plume, size: [2]u32) ?gpu.Texture {
        return if (std.meta.eql(self.canvas.?.size, size)) self.canvas.?.depth else null;
    }
};

fn vec4(v: math.Vec3, w: f32) [4]f32 {
    return .{ v[0], v[1], v[2], w };
}

test "the sun's map of a plume's box holds its corners" {
    const box: Box = .{};
    for ([_]math.Vec3{ .{ -0.989, 0.148, 0 }, .{ 0, 0.6, -0.8 }, .{ 0, 1, 0 } }) |sun| {
        const rows = Plume.veilOf(box, .{ 5, 6, 7 }, sun);
        for (0..8) |k| for (rows) |r| {
            var at = r[3];
            inline for (0..3) |a| at += r[a] * (([3]f32{ 5, 6, 7 })[a] + if (k >> a & 1 != 0) @as(f32, @floatFromInt(box.cells[a])) * box.cell else 0);
            try std.testing.expect(at > -1e-3 and at < 1.001);
        };
    }
}

test "a plume's box goes by whole cells and stands on the ground" {
    const box: Box = .{ .cell = 0.5, .from = .{ -4, -0.5, -8 }, .ground = 100 };
    try std.testing.expectEqual([3]i32{ -8, 199, -16 }, Plume.cornerAt(box, .{ 0.1, 50, 0.2 }));
    try std.testing.expectEqual([3]i32{ -7, 199, -17 }, Plume.cornerAt(box, .{ 0.6, 70, -0.2 }));
    try shared.expectMirrored("plume.slang", .{ .{ "PLUME_JETS", max_jets }, .{ "PLUME_NOISE", noise_side } });
}
