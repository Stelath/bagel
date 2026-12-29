//! The self-test's checks of the wind (src/render/wind.zig), after the weather's: the game's first baked mesh as a
//! forest of 7 by 7 trees moving as the sample's trees do, a tall card far from it, and bars of its own.
//!
//! (n1) Bindings: the wind variants of the resolve, the anti-aliasing, the visibility pass and selection, and of the two
//! passes that draw far trees' voxels and their motion, within core WebGPU's 16 sampled textures and 8 storage buffers a
//! stage. (n2) Bounds: at `strong` m/s, over `bound_frames` frames
//! from each of its cameras, culling on and off draw the same scene's light, the moving spheres holding all that
//! moved. Where they do not, no pixel of the whole picture may differ in depth, and `max_ties` in light alone: of two leaves at
//! the very same depth the one drawn first shows.
//! (n3) Rest-position shadows: a card `card_size` m tall facing the sun, bent away from it by the wind, keeps at
//! least `min_rest_light` of its still light over its upper half: it looks its shadow up where it stands still, as the
//! cascades drew it, and not behind itself. (n4) Reprojection: bars bending in the wind before a still camera, after
//! `frames` frames a slow frame apart (`barStep`), are at most `max_wind_difference` of the frame drawn at pixel centres' error
//! from a 4x4 supersampled reference of the last instant (as src/render/taatest.zig's): the history followed them.
//! (n6), after (n3): the shadows two cards cast on a wall that stands still, one card giving way to the wind and one not:
//! by still air's light the first's moves by `min_shade_moved` of it on average, the second's by at most a tenth of that.
//! (n5) Still air: a frame back at no wind after all that has the scene's light of the first, bit for bit but for the ties
//! that (n2) allows, drawn with the variants without wind. (n7) Speed: of `probes` times 512 points in crowns at `strong` m/s, moved as leaves
//! and as far voxels, none goes faster than shaders/shared.slang's `windSpeed`, below which the history does not follow a point, and the fastest of the bend, of the
//! boughs and of the leaves goes at least half that: far too high a speed costs time in every windy frame. (n8) Reach: none
//! of them is moved farther than `windReach`, by which culling grows what it tests. (n9) The table: what shaders/windstand.slang left
//! of the last frame of (n4), its own wind and the one before, moves none of them more than `max_apart` metres otherwise than the
//! wind worked out on the spot.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const render = @import("renderer.zig");
const sky = @import("sky.zig");
const taa = @import("taa.zig");
const wind = @import("wind.zig");
const selftest = @import("selftest.zig");
const shared = @import("shared.zig");
const Environment = @import("environment.zig").Environment;

/// Metres a second: twice the sample's strongest preset.
const strong = 20;
/// Times the sample's trees' response, so what the wind moves leaves still bounds by metres.
const loose = 3;
const bound_frames = 4;
/// As src/render/occlusiontest.zig's `min_differing`. The depth alone would not tell that one of two sheets which lie on each
/// other was left out.
const max_ties = 2;
/// When the checks start, and the seconds between frames that move: a slow frame's.
const start_seconds = 1000;
const step_seconds = 1.0 / 30.0;
/// Frames drawn before a frame of the forest is read.
const settle = 4;
const forest_side = 7;
const spacing = 25;
/// The forest's cameras: from its edge, from above, and from inside it four ways, looking up into the crowns, whose
/// frames' edges cut the nearest trees.
const cameras = [_][2]math.Vec3{
    .{ .{ 0, 8, -110 }, .{ 0, 6, 0 } },
    .{ .{ 150, 120, 150 }, .{ 0, 0, 0 } },
    .{ .{ 12.5, 4, 12.5 }, .{ 60, 6, 40 } },
    .{ .{ 12.5, 4, 12.5 }, .{ -40, 16, 12.5 } },
    .{ .{ 12.5, 4, 12.5 }, .{ 12.5, 16, -40 } },
    .{ .{ 12.5, 4, 12.5 }, .{ 12.5, 16, 60 } },
};
/// The wind for (n2): across the edge camera's frame from its left, so trees beyond that edge lean into it.
const bound_direction = std.math.pi;

/// (n3): the card, standing on y 0 far from the forest, seen from `card_distance` towards the sun.
const card_size = 30;
const card_at: math.Vec3 = .{ 0, card_size / 2, 4000 };
const card_distance = 40;
const min_rest_light = 0.95;

/// (n6): the wall, another card, as far from the rest; the cards `caster_scale` of its size, their shadows' middles
/// `shade_apart` metres either side of its own, `shade_reach` metres down the sun from them.
const wall_at: math.Vec3 = .{ 0, card_size / 2, 4400 };
const caster_scale = 0.1;
const shade_apart = 4;
const shade_reach = 9;
const min_shade_moved = 0.01;

/// (n4), as src/render/taatest.zig's: bars `bar_distance` before the eye, 0.2 to 3 pixels wide, standing on their
/// foot so they bend from it, `rows` segments tall so the wind bends them smoothly.
const bars = 24;
const rows = 16;
const bar_distance: f32 = 10;
const eye_height = 1.7;
const fov_y: f32 = std.math.pi / 3.0;
const frames = 16;
const edge = 2;
const max_wind_difference = 0.8;
const quads_per_cluster = 64;

/// (n7) to (n9): what shaders/windprobe.slang answers, the fastest, the farthest moved and the farthest apart of 512 points each.
const probes = 1536;
const max_apart = 0.001;

const Step = enum { first, culled, unculled, depths, rest_still, rest_wind, shade_still, shade_wind, reference, single, windy, again, again_depths, speed, done };

pub const WindTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    /// The forest and the card, without anti-aliasing; and the bars, with it.
    forest: render.Renderer,
    bars: render.Renderer,
    step: Step = .first,
    /// Frames drawn in this step, and the camera and frame of (n2).
    index: usize = 0,
    camera: usize = 0,
    frame_index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    /// (n2): pixels that moved from one culled frame to the next; and of the pictures whose light differs culled against
    /// unculled, the pixels whose depth does, those whose light alone does, and the most of these in one.
    moved: usize = 0,
    apart: usize = 0,
    ties: usize = 0,
    most_ties: usize = 0,
    /// The depths of (n2)'s culled frame, of its unculled one, of the first frame and of (n5)'s, copied as each is drawn.
    depths: struct { pipeline: gpu.ComputePipeline, level: gpu.Buffer, kept: gpu.Buffer, group: ?gpu.BindGroup = null },
    /// The first frame's scene light; (n2)'s last culled frame's; (n3)'s still light; (n6)'s still frame.
    first: []u8 = &.{},
    culled_frame: []u8 = &.{},
    unculled_frame: []u8 = &.{},
    last_culled: []u8 = &.{},
    still_light: f64 = 0,
    still_shade: []u8 = &.{},
    /// (n4): as src/render/taatest.zig's.
    sums: []u32 = &.{},
    reference: []u8 = &.{},
    edges: []bool = &.{},
    single: f64 = 0,
    /// (n7) to (n9)
    probe: struct { pipeline: gpu.ComputePipeline, results: gpu.Buffer },

    /// In place, as the self-test is: the renderers are large.
    pub fn init(self: *WindTest, allocator: std.mem.Allocator, device: *gpu.Device, tree: baked.Mesh) !void {
        self.* = .{ .allocator = allocator, .device = device, .forest = undefined, .bars = undefined, .probe = undefined, .depths = undefined };
        self.forest = try render.Renderer.init(device);
        errdefer self.forest.deinit(allocator);
        const f = &self.forest;
        f.taa.on = false;
        f.gi.enabled = false;
        f.meter.on = false;
        f.far.switch_px = 0;
        // Frames compared one with another each draw every shadow cascade for their own camera.
        f.shadows.cache = false;
        const tree_id = try f.addBakedMesh(allocator, tree);
        for (tree.materials, 0..) |m, i| f.setWind(tree_id, @intCast(i), if (m.alpha_cutoff > 0 or m.two_sided != 0) .{ .bend = loose, .branch = loose, .flutter = loose } else .{ .bend = loose, .branch = loose });
        var trees: [forest_side * forest_side]render.Instance = undefined;
        for (&trees, 0..) |*t, i| {
            const x: f32 = @floatFromInt(i % forest_side);
            const z: f32 = @floatFromInt(i / forest_side);
            t.* = .{ .position = .{ (x - 3) * spacing + @mod(z * 7, 5), 0, (z - 3) * spacing + @mod(x * 3, 5) }, .scale = 1, .rotation = math.axisAngle(.{ 0, 1, 0 }, x + 2 * z) };
        }
        try f.addInstances(allocator, tree_id, &trees);
        const card: selftest.GridMesh(8) = .init(card_size, .{ .base_color_factor = .{ 0.6, 0.6, 0.6, 1 }, .metallic_factor = 0, .roughness_factor = 0.8 });
        const card_id = try f.addBakedMesh(allocator, card.mesh());
        f.setWind(card_id, 0, .{ .bend = loose });
        const sun = sunAcross();
        const facing = math.axisAngle(.{ 0, 1, 0 }, std.math.atan2(sun[0], sun[2]));
        const wall_id = try f.addBakedMesh(allocator, card.mesh());
        const up_sun = (Environment{}).sunDirection() * @as(math.Vec3, @splat(shade_reach));
        try f.addInstances(allocator, card_id, &.{ .{ .position = card_at, .scale = 1, .rotation = facing }, .{ .position = shadeAt(-1) + up_sun, .scale = caster_scale, .rotation = facing } });
        try f.addInstances(allocator, wall_id, &.{ .{ .position = wall_at, .scale = 1, .rotation = facing }, .{ .position = shadeAt(1) + up_sun, .scale = caster_scale, .rotation = facing } });

        self.bars = try render.Renderer.init(device);
        errdefer self.bars.deinit(allocator);
        const b = &self.bars;
        b.shadows.enabled = false; // a cascade redrawn mid-sequence would count as a change between frames
        b.gi.enabled = false;
        b.taa.scale = 1; // the history follows the wind, not the upscale, which src/render/taatest.zig checks
        const m = try barMesh(allocator, device.size());
        defer m.deinit(allocator);
        const bars_id = try b.addBakedMesh(allocator, m.mesh());
        b.setWind(bars_id, 0, .foliage);
        try b.addInstances(allocator, bars_id, &.{.{ .position = .{ 0, eye_height - barHeight(device.size()) / 2, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }});
        self.checkBindings();

        const probe = try device.createComputePipeline(.{ .module = try device.createShaderModule(@embedFile("shaders/windprobe")), .entry = "cs_main", .workgroup_size = 64, .bindings = &.{ .storage, .uniform, .uniform, .storage } });
        const results = try device.createBuffer(.{ .size = probes * 12, .usage = .{ .storage = true, .copy_src = true } });
        self.probe = .{ .pipeline = probe, .results = results };
        self.depths = .{
            .pipeline = try device.createComputePipeline(.{ .module = try device.createShaderModule(@embedFile("shaders/pyramid")), .entry = "cs_copy", .workgroup_size = 64, .bindings = &.{ .uniform, .storage, .texture } }),
            .level = try device.createBuffer(.{ .size = @sizeOf(shared.PyramidLevel), .usage = .{ .uniform = true, .copy_dst = true } }),
            .kept = try device.createBuffer(.{ .size = 2 * self.depthBytes(), .usage = .{ .storage = true, .copy_src = true } }),
        };
    }

    pub fn deinit(self: *WindTest) void {
        for ([_][]u8{ self.first, self.culled_frame, self.unculled_frame, self.last_culled, self.still_shade, self.reference }) |x| self.allocator.free(x);
        self.allocator.free(self.sums);
        self.allocator.free(self.edges);
        self.forest.deinit(self.allocator);
        self.bars.deinit(self.allocator);
    }

    /// One frame. Null while checks remain, then whether all passed.
    pub fn frame(self: *WindTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) if (d.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        if (self.step == .done) return !self.failed;
        if (self.pending) return null;
        if (self.step == .speed) {
            const b = &self.bars;
            const group = try d.createBindGroup(self.probe.pipeline, &.{ .{ .buffer = self.probe.results }, .{ .buffer = b.view_buffer }, .{ .buffer = b.wind_pipelines.?.last }, .{ .buffer = b.stream.?.instances } });
            var pass = f.beginComputePass();
            pass.setPipeline(self.probe.pipeline);
            pass.setBindGroup(group);
            pass.dispatch(probes / 64);
            pass.end();
            f.readBuffer(self.probe.results, 0, probes * 12);
            self.pending = true;
            return null;
        }
        if (self.step == .depths or self.step == .again_depths) {
            f.readBuffer(self.depths.kept, if (self.step == .depths) 0 else self.depthBytes(), self.depthBytes());
            self.pending = true;
            return null;
        }
        const r = if (self.onBars()) &self.bars else &self.forest;
        if (self.index == 0) switch (self.step) {
            .reference, .single => r.taa.on = false,
            .windy => {
                r.taa.on = true;
                r.taa.cut();
            },
            else => {},
        };
        r.culling = if (self.step == .unculled) .{ .instances = false, .clusters = false, .frustum = false, .cones = false } else .{};
        try r.render(self.allocator, &f, self.view(), self.environment());
        switch (self.step) {
            .culled => try self.keepDepth(&f, 0),
            .unculled => try self.keepDepth(&f, 1),
            .first => try self.keepDepth(&f, 2),
            .again => try self.keepDepth(&f, 3),
            else => {},
        }
        self.index += 1;
        const count: usize = switch (self.step) {
            .first, .rest_still, .rest_wind, .shade_still, .shade_wind, .again => settle,
            .windy => frames,
            else => 1,
        };
        if (self.index < count) return null;
        if (self.onBars()) f.readPixels() else f.readTexture(r.targets.?.scene);
        self.pending = true;
        return null;
    }

    /// Of two frames' depths.
    fn depthBytes(self: *const WindTest) u64 {
        const size = self.device.size();
        return 2 * @as(u64, size[0]) * size[1] * 4;
    }

    /// Copies the depth of the frame just drawn to its `place` in `depths.kept`.
    fn keepDepth(self: *WindTest, f: *gpu.Frame, place: u32) !void {
        const d = self.device;
        const size = d.size();
        const c = &self.depths;
        if (c.group == null) c.group = try d.createBindGroup(c.pipeline, &.{ .{ .buffer = c.level }, .{ .buffer = c.kept }, .{ .texture = self.forest.targets.?.depth } });
        d.writeBuffer(c.level, 0, std.mem.asBytes(&shared.PyramidLevel{ .src_size = size, .dst_size = size, .src_offset = 0, .dst_offset = place * size[0] * size[1] }));
        var pass = f.beginComputePass();
        pass.setPipeline(c.pipeline);
        pass.setBindGroup(c.group.?);
        pass.dispatch(std.math.divCeil(u32, size[0] * size[1], 64) catch unreachable);
        pass.end();
    }

    fn onBars(self: *const WindTest) bool {
        return switch (self.step) {
            .reference, .single, .windy => true,
            else => false,
        };
    }

    fn environment(self: *const WindTest) Environment {
        const sun = sunAcross();
        return switch (self.step) {
            .first, .again, .rest_still, .shade_still => .{ .seconds = start_seconds },
            .culled, .unculled => .{ .seconds = start_seconds + @as(f64, @floatFromInt(self.frame_index)) * step_seconds, .weather = .{ .wind_speed = strong, .wind_direction = bound_direction } },
            // Away from the sun, so the card's top leans into its own still shadow.
            .rest_wind, .shade_wind => .{ .seconds = start_seconds, .weather = .{ .wind_speed = strong, .wind_direction = std.math.atan2(-sun[2], -sun[0]) } },
            .reference, .single => .{ .seconds = end_seconds, .weather = .{ .wind_speed = strong } },
            .windy => .{ .seconds = end_seconds - @as(f64, @floatFromInt(frames - 1 - self.index)) * barStep(self.device.size()), .weather = .{ .wind_speed = strong } },
            .depths, .again_depths, .speed, .done => .{},
        };
    }

    const end_seconds = start_seconds + 100;

    fn view(self: *const WindTest) render.View {
        const size = self.device.size();
        switch (self.step) {
            .reference, .single, .windy => {
                const v: render.View = .init(size, .{ 0, eye_height, bar_distance }, .{ 0, eye_height, 0 }, fov_y, 0.1);
                if (self.step != .reference) return v;
                const k: f32 = @floatFromInt(if (self.sums.len == 0) 0 else self.sums[self.sums.len - 1]);
                return taa.jittered(v, size, .{ (@mod(k, 4) + 0.5) / 4 - 0.5, (@floor(k / 4) + 0.5) / 4 - 0.5 });
            },
            .rest_still, .rest_wind => return cardView(size),
            .shade_still, .shade_wind => return shadeView(size),
            else => {
                const c = cameras[if (self.step == .culled or self.step == .unculled) self.camera else 0];
                var v: render.View = .init(size, c[0], c[1], std.math.pi / 3.0, 0.1);
                // A plane of (0, 0, 0, 1) keeps everything, so culling off runs the same passes.
                if (self.step == .unculled) v.lod.planes = @splat(.{ 0, 0, 0, 1 });
                return v;
            },
        }
    }

    /// (n1): what each wind variant binds, as core WebGPU counts them per stage.
    fn checkBindings(self: *WindTest) void {
        const resolve = bound(&(render.Renderer.resolve_bindings ++ sky.bindings));
        const aa = bound(&taa.Taa.sway_bindings);
        const visibility = bound(&render.Renderer.visibility_alpha_bindings);
        const far_aa = bound(&taa.Taa.far_bindings);
        const far = bound(&render.Renderer.voxel_bindings);
        const select = bound(&render.Renderer.select_bindings);
        const ok = @max(resolve[0], aa[0], visibility[0], far_aa[0], far[0]) <= 16 and @max(resolve[1], aa[1], visibility[1], select[1], far_aa[1], far[1]) <= 8;
        self.report(ok, "wind (n1): the wind variants bind, in sampled textures and storage buffers: the resolve {d} and {d}, the anti-aliasing {d} and {d}, the visibility pass {d} and {d}, selection {d} and {d}, and for far trees the anti-aliasing {d} and {d}, the visibility pass {d} and {d} (16 and 8 allowed)", .{ resolve[0], resolve[1], aa[0], aa[1], visibility[0], visibility[1], select[0], select[1], far_aa[0], far_aa[1], far[0], far[1] });
    }

    fn bound(list: []const gpu.Binding) [2]u32 {
        var c: [2]u32 = @splat(0);
        for (list) |b| switch (b) {
            .texture => c[0] += 1,
            .storage => c[1] += 1,
            else => {},
        };
        return c;
    }

    fn check(self: *WindTest, bytes: []const u8) !void {
        const a = self.allocator;
        self.index = 0;
        switch (self.step) {
            .first => {
                self.first = try a.dupe(u8, bytes);
                self.step = .culled;
            },
            .culled => {
                self.allocator.free(self.culled_frame);
                self.culled_frame = try a.dupe(u8, bytes);
                if (self.frame_index > 0) self.moved += differing(bytes, self.last_culled);
                self.step = .unculled;
            },
            .unculled => {
                if (differing(bytes, self.culled_frame) == 0) return self.nextPicture();
                a.free(self.unculled_frame);
                self.unculled_frame = try a.dupe(u8, bytes);
                self.step = .depths;
            },
            .depths => {
                const n = apartOrTied(bytes, self.culled_frame, self.unculled_frame);
                self.apart += n[0];
                self.ties += n[1];
                self.most_ties = @max(self.most_ties, n[1]);
                self.nextPicture();
            },
            .rest_still => {
                self.still_light = cardLight(bytes, self.device.size());
                self.step = .rest_wind;
            },
            .rest_wind => {
                const share = cardLight(bytes, self.device.size()) / self.still_light;
                self.report(share >= min_rest_light, "wind (n3): a card {d} m tall facing the sun, bent away from it by a {d} m/s wind: its upper half's light {d:.3} of still (at least {d} allowed: it must not stand in the shadow it cast before)", .{ card_size, strong, share, min_rest_light });
                self.step = .shade_still;
            },
            .shade_still => {
                self.still_shade = try a.dupe(u8, bytes);
                self.step = .shade_wind;
            },
            .shade_wind => {
                const gives = shadeMoved(bytes, self.still_shade, self.device.size(), -1);
                const stands = shadeMoved(bytes, self.still_shade, self.device.size(), 1);
                self.report(gives >= min_shade_moved and stands <= min_shade_moved / 10.0, "wind (n6): on a wall that stands still, a {d} m/s wind moves the shadow of a card that gives way to it by {d:.4} of still air's light on average (at least {d} wanted), and of one that does not by {d:.4} (a tenth of that allowed)", .{ strong, gives, min_shade_moved, stands });
                self.step = .reference;
            },
            .reference => {
                if (self.sums.len == 0) {
                    self.sums = try a.alloc(u32, bytes.len + 1);
                    @memset(self.sums, 0);
                }
                for (self.sums[0..bytes.len], bytes) |*s, b| s.* += b;
                self.sums[bytes.len] += 1;
                if (self.sums[bytes.len] < 16) return;
                self.reference = try a.alloc(u8, bytes.len);
                for (self.reference, self.sums[0..bytes.len]) |*to, s| to.* = @intCast((s + 8) / 16);
                self.step = .single;
            },
            .single => {
                self.edges = try a.alloc(bool, bytes.len / 4);
                for (self.edges, 0..) |*e, p| {
                    e.* = false;
                    for (bytes[p * 4 ..][0..3], self.reference[p * 4 ..][0..3]) |x, y| e.* = e.* or @max(x, y) - @min(x, y) > edge;
                }
                self.single = self.difference(bytes, self.reference);
                self.step = .windy;
            },
            .windy => {
                const got = self.difference(bytes, self.reference);
                self.report(self.edgeCount() > 0 and got <= max_wind_difference * self.single, "wind (n4): bars bending in a {d} m/s wind before a still camera, {d} frames {d:.4} s apart: {d:.2} of 255 from the last instant's 4x4 supersampled reference over {d} edge pixels, against {d:.2} for the frame drawn at pixel centres (at most {d:.2} allowed)", .{ strong, frames, barStep(self.device.size()), got, self.edgeCount(), self.single, max_wind_difference * self.single });
                self.step = .again;
            },
            .again => {
                if (differing(bytes, self.first) == 0) return self.backStill(.{ 0, 0 });
                a.free(self.unculled_frame);
                self.unculled_frame = try a.dupe(u8, bytes);
                self.step = .again_depths;
            },
            .again_depths => self.backStill(apartOrTied(bytes, self.first, self.unculled_frame)),
            .speed => {
                var most: [3]f32 = @splat(0);
                var reach: [3]f32 = @splat(0);
                var apart: f32 = 0;
                for (std.mem.bytesAsSlice([3]f32, bytes), 0..) |x, i| {
                    apart = @max(apart, x[2]);
                    most[i % 3] = @max(most[i % 3], x[0]);
                    reach[i % 3] = @max(reach[i % 3], x[1]);
                }
                self.report(std.mem.max(f32, &most) <= 1 and std.mem.min(f32, &most) >= 0.5, "wind (n7): the fastest of {d} points at {d} m/s, as shares of the bound the anti-aliasing takes: {d:.2} by the bend, {d:.2} by the boughs, {d:.2} by the leaves (0.5 to 1 allowed)", .{ probes * 512, strong, most[0], most[1], most[2] });
                self.report(std.mem.max(f32, &reach) <= 1 and std.mem.min(f32, &reach) > 0, "wind (n8): the farthest any of them is moved, as shares of the bound culling takes: {d:.2} by the bend, {d:.2} by the boughs, {d:.2} by the leaves (at most 1 allowed)", .{ reach[0], reach[1], reach[2] });
                self.report(apart <= max_apart, "wind (n9): the farthest any of them stands from there by the winds that were worked out once a frame: {d:.6} m (at most {d} allowed)", .{ apart, max_apart });
                self.step = .done;
            },
            .done => unreachable,
        }
    }

    fn edgeCount(self: *const WindTest) usize {
        var n: usize = 0;
        for (self.edges) |e| n += @intFromBool(e);
        return n;
    }

    /// (n2): on to the next pair of frames, or past the last.
    fn nextPicture(self: *WindTest) void {
        std.mem.swap([]u8, &self.last_culled, &self.culled_frame);
        self.step = .culled;
        self.frame_index += 1;
        if (self.frame_index < bound_frames) return;
        self.frame_index = 0;
        self.camera += 1;
        // Each camera's frames are compared among themselves.
        self.allocator.free(self.last_culled);
        self.last_culled = &.{};
        if (self.camera < cameras.len) return;
        self.report(self.apart == 0 and self.most_ties <= max_ties and self.moved > 0, "wind (n2): at {d} m/s, culling on and off over {d} frames from {d} cameras: where the scene's light differs, {d} pixels differ in depth (none allowed) and {d} in light alone, as two leaves at one depth do, at most {d} in one frame ({d} allowed); the wind moved {d} pixels from frame to frame (some wanted)", .{ strong, bound_frames, cameras.len, self.apart, self.ties, self.most_ties, max_ties, self.moved });
        self.step = .rest_still;
    }

    /// (n5): what `apartOrTied` makes of the first still frame and the last.
    fn backStill(self: *WindTest, n: [2]usize) void {
        const variants = wind.on(self.forest.wind_now);
        self.report(n[0] == 0 and n[1] <= max_ties and !variants, "wind (n5): back in still air after wind, where the scene's light differs from the first still frame's, {d} pixels differ in depth (none allowed) and {d} in light alone, as two leaves at one depth do ({d} allowed), drawn with the {s} variants", .{ n[0], n[1], max_ties, if (variants) "wind" else "still" });
        self.step = .speed;
    }

    /// Mean absolute difference over the edge pixels, of 255 per channel.
    fn difference(self: *const WindTest, x: []const u8, y: []const u8) f64 {
        var sum: u64 = 0;
        for (self.edges, 0..) |e, p| if (e) for (x[p * 4 ..][0..3], y[p * 4 ..][0..3]) |a, b| {
            sum += @max(a, b) - @min(a, b);
        };
        return @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(@max(3 * self.edgeCount(), 1)));
    }

    fn report(self: *WindTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

/// Of two frames' depths, one after the other, and their light: the pixels whose depth differs, then those whose light alone does.
fn apartOrTied(depths: []const u8, x: []const u8, y: []const u8) [2]usize {
    const both = std.mem.bytesAsSlice(u32, depths);
    var n: [2]usize = @splat(0);
    for (both[0 .. both.len / 2], both[both.len / 2 ..], std.mem.bytesAsSlice([4]u16, x), std.mem.bytesAsSlice([4]u16, y)) |d, e, a, b| {
        if (d != e) n[0] += 1 else n[1] += @intFromBool(!std.meta.eql(a, b));
    }
    return n;
}

/// Texels of two scenes' light (rgba16f) that differ.
fn differing(x: []const u8, y: []const u8) usize {
    if (x.len != y.len) return x.len / 8 + 1;
    var n: usize = 0;
    for (std.mem.bytesAsSlice([4]u16, x), std.mem.bytesAsSlice([4]u16, y)) |a, b| n += @intFromBool(!std.meta.eql(a, b));
    return n;
}

/// The sun's direction across the ground, unit.
fn sunAcross() math.Vec3 {
    const l = (Environment{}).sunDirection();
    return math.normalize(.{ l[0], 0, l[2] });
}

fn cardView(size: [2]u32) render.View {
    const target = card_at + math.Vec3{ 0, card_size / 4, 0 };
    return .init(size, target + sunAcross() * @as(math.Vec3, @splat(card_distance)), target, std.math.pi / 3.0, 0.1);
}

/// (n3): the mean light over the middle of the card's upper half, which the wind leaves covered.
fn cardLight(bytes: []const u8, size: [2]u32) f64 {
    const v = cardView(size);
    const across = math.normalize(math.cross(sunAcross(), .{ 0, 1, 0 }));
    const middle = card_at + math.Vec3{ 0, card_size * 0.325, 0 };
    const box = boxOf(v, size, middle, across * @as(math.Vec3, @splat(card_size / 3)), card_size * 0.125);
    const texels = std.mem.bytesAsSlice([4]f16, bytes);
    var sum: f64 = 0;
    var n: f64 = 0;
    for (box[1]..box[3]) |y| for (texels[y * size[0] ..][box[0]..box[2]]) |s| {
        sum += lightOf(s);
        n += 1;
    };
    return sum / @max(n, 1);
}

/// (n6): the middle of the shadow on the wall's `side`.
fn shadeAt(side: f32) math.Vec3 {
    return wall_at + math.normalize(math.cross(sunAcross(), .{ 0, 1, 0 })) * @as(math.Vec3, @splat(side * shade_apart));
}

fn shadeView(size: [2]u32) render.View {
    return .init(size, wall_at + sunAcross() * @as(math.Vec3, @splat(card_distance / 2)), wall_at, std.math.pi / 3.0, 0.1);
}

/// (n6): the mean difference between two frames' light around the shadow on that `side`, by the second's mean light.
fn shadeMoved(x: []const u8, still: []const u8, size: [2]u32, side: f32) f64 {
    const across = math.normalize(math.cross(sunAcross(), .{ 0, 1, 0 }));
    const half = card_size * caster_scale * 0.5 + 0.6;
    const box = boxOf(shadeView(size), size, shadeAt(side), across * @as(math.Vec3, @splat(half)), half);
    var moved: f64 = 0;
    var light: f64 = 0;
    for (box[1]..box[3]) |row| for (std.mem.bytesAsSlice([4]f16, x)[row * size[0] ..][box[0]..box[2]], std.mem.bytesAsSlice([4]f16, still)[row * size[0] ..][box[0]..box[2]]) |a, b| {
        moved += @abs(lightOf(a) - lightOf(b));
        light += lightOf(b);
    };
    return moved / @max(light, 1e-9);
}

fn lightOf(t: [4]f16) f64 {
    return 0.2126 * @as(f32, t[0]) + 0.7152 * @as(f32, t[1]) + 0.0722 * @as(f32, t[2]);
}

/// The pixels, left, top, right and bottom, of `middle` give or take `across` and `up` metres of height.
fn boxOf(v: render.View, size: [2]u32, middle: math.Vec3, across: math.Vec3, up: f32) [4]u32 {
    var box: [4]u32 = .{ size[0], size[1], 0, 0 };
    for ([_]f32{ -1, 1 }) |sx| for ([_]f32{ -1, 1 }) |sy| {
        const p = middle + across * @as(math.Vec3, @splat(sx)) + math.Vec3{ 0, sy * up, 0 };
        const c = math.mulVec(v.view_proj, .{ p[0], p[1], p[2], 1 });
        const s: [2]f32 = .{ (c[0] / c[3] * 0.5 + 0.5) * @as(f32, @floatFromInt(size[0])), (0.5 - c[1] / c[3] * 0.5) * @as(f32, @floatFromInt(size[1])) };
        for (0..2) |k| {
            const at: u32 = @intFromFloat(std.math.clamp(s[k], 0, @as(f32, @floatFromInt(size[k]))));
            box[k] = @min(box[k], at);
            box[k + 2] = @max(box[k + 2], at);
        }
    };
    return box;
}

/// (n4)'s seconds between frames: shorter on a taller surface, so the bars move as many of its pixels a frame.
fn barStep(size: [2]u32) f64 {
    return step_seconds * 720 / @as(f64, @floatFromInt(size[1]));
}

/// The size of a pixel at the bars, in metres.
fn pixelMetres(size: [2]u32) f32 {
    return 2 * bar_distance * @tan(fov_y / 2) / @as(f32, @floatFromInt(size[1]));
}

fn barHeight(size: [2]u32) f32 {
    return 0.8 * pixelMetres(size) * @as(f32, @floatFromInt(size[1]));
}

const BarMesh = struct {
    vertices: []baked.Vertex,
    indices: []u32,
    clusters: []baked.Cluster,
    materials: [1]baked.Material = .{.{ .metallic_factor = 0, .roughness_factor = 1 }},

    fn mesh(m: *const BarMesh) baked.Mesh {
        return .{ .bounds = m.clusters[0].self_sphere, .vertices = m.vertices, .indices = m.indices, .clusters = m.clusters, .materials = &m.materials, .textures = &.{}, .texture_data = &.{} };
    }

    fn deinit(m: BarMesh, allocator: std.mem.Allocator) void {
        allocator.free(m.vertices);
        allocator.free(m.indices);
        allocator.free(m.clusters);
    }
};

/// The bars in the plane z = 0 facing +z, standing on y = 0, sized in pixels of a surface of `size` seen from
/// `bar_distance`, `quads_per_cluster` quads a cluster.
fn barMesh(allocator: std.mem.Allocator, size: [2]u32) !BarMesh {
    const quads = bars * rows;
    const m: BarMesh = .{
        .vertices = try allocator.alloc(baked.Vertex, quads * 4),
        .indices = try allocator.alloc(u32, quads * 6),
        .clusters = try allocator.alloc(baked.Cluster, quads / quads_per_cluster),
    };
    const px = pixelMetres(size);
    const width = px * @as(f32, @floatFromInt(size[0]));
    const height = barHeight(size);
    const sphere: [4]f32 = .{ 0, height / 2, 0, width };
    for (0..bars) |k| {
        const t: f32 = @floatFromInt(k);
        const x = (t / (bars - 1) - 0.5) * 0.9 * width;
        const half_width = (0.2 + 0.12 * t) * px / 2;
        for (0..rows) |row| {
            const q = k * rows + row;
            const y0 = height * @as(f32, @floatFromInt(row)) / rows;
            const y1 = height * @as(f32, @floatFromInt(row + 1)) / rows;
            // Top left, top right, bottom left, bottom right, as selftest.zig's grids.
            const corners = [4][2]f32{ .{ x - half_width, y1 }, .{ x + half_width, y1 }, .{ x - half_width, y0 }, .{ x + half_width, y0 } };
            for (corners, 0..) |p, j| m.vertices[q * 4 + j] = .{ .position = .{ p[0], p[1], 0 }, .normal = .{ 0, 0, 1 }, .u = @floatFromInt(j % 2), .v = @floatFromInt(j / 2) };
            const v: u32 = @intCast(q * 4);
            m.indices[q * 6 ..][0..6].* = .{ v, v + 2, v + 3, v, v + 3, v + 1 };
        }
    }
    for (m.clusters, 0..) |*c, i| c.* = .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0, .parent_error = std.math.floatMax(f32), .index_offset = @intCast(i * quads_per_cluster * 6), .triangle_count_material = baked.Cluster.pack(quads_per_cluster * 2, 0) };
    return m;
}
