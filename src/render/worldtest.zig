const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("math");
const lod = @import("lod.zig");
const shared = @import("shared.zig");
const render = @import("realistic.zig");
const lighting = @import("lighting.zig");
const shadowmaps = @import("shadowmaps.zig");
const View = @import("view.zig").View;
const terrain = @import("terrain.zig");
const World = @import("../world/world.zig").World;
const world_files = @import("../world/files.zig");
const Environment = @import("environment.zig").Environment;
const shadow = @import("shadow.zig");
const occlusion_test = @import("occlusiontest.zig");
const selftest = @import("selftest.zig");
const ground_test = @import("groundtest.zig");
const canopy = @import("canopy.zig");
const format = @import("world_format");

const environment: Environment = .{};
const radius = 512;
/// A GPU may fuse a multiply and an add.
const height_tolerance = 0.001;
const depth_tolerance = 0.01;
const max_triangles = 3_000_000;
const walk_step = 2;
const walk_steps = 250;
const max_pop_px = 0.25;
const probe_count = 4096;
const probe_samples = 1024;
const probe_between = 1024;
const flight_steps = 30;
const pair_tolerance = 1e-4;

const Step = enum { probe, holes, shadows, flight, flight_pairs, flight_far, occlusion, canopy_ids, canopy_args, canopy_far, done };
const canopy_top = 20;
const meadow_centre = [2]f32{ 0, -700 };
const meadow_radius = 150;
const meadow_margin = 20;
const band_margin = 10;
const tree_side = 6;
const tree_top = 15;
const tree_cover = 191;
const crown_half = 4;
const crown_low = 3;
const crown_high = 12;
/// Core WebGPU's least limits per shader stage.
const core_limits = .{ .textures = 16, .samplers = 16, .storage = 8, .uniforms = 12 };
const shadow_suns = [_]f32{ 12, 7 };
const occlusion_flight_steps = 8;

pub const WorldTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    world: *World,
    renderer: render.Renderer,
    cameras: [3]Camera,
    probe: struct { pipeline: gpu.ComputePipeline, group: gpu.BindGroup, points: gpu.Buffer, results: gpu.Buffer },
    points: [probe_count][2]f32 = undefined,
    depth: struct { pipeline: gpu.RenderPipeline, group: gpu.BindGroup, ids: ?gpu.Texture = null, target: ?gpu.Texture = null, size: [2]u32 = .{ 0, 0 } },
    step: Step = .probe,
    index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    released: bool = false,
    flight_counts: shared.Counts = undefined,
    shadow_stats: [shadowmaps.cascade_count]shadow.Stats = undefined,
    flight_far: [shared.far_slots / 2]u32 = undefined,
    with_pairs: std.DynamicBitSetUnmanaged = .{},
    occlusion: ?occlusion_test.OcclusionTest = null,
    occlusion_shots: std.ArrayList(occlusion_test.Shot) = .empty,
    first_flight_shot: usize = 0,
    canopy_counts: shared.Counts = undefined,

    const Camera = struct { eye: math.Vec3, target: math.Vec3 };

    pub fn init(allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device, mesh: baked.Mesh) !?WorldTest {
        if (!@import("world_files").present) return null;
        const w = try allocator.create(World);
        errdefer allocator.destroy(w);
        w.* = try World.open(allocator, io, try world_files.source(io), radius);
        errdefer w.deinit();
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.steps.smoothing.on = false;
        r.steps.bounce.settings.enabled = false;
        r.steps.solids.texture_size = 16;
        r.steps.solids.culling = .{ .instances = false, .clusters = false };
        r.steps.shadows.settings.cache = false;
        const id = try r.steps.solids.addBakedMesh(allocator, mesh);
        const kinds = try allocator.alloc(@import("streamed.zig").Kind, w.index.kinds.count);
        defer allocator.free(kinds);
        for (kinds, 0..) |*k, i| k.* = .{ .mesh = if (i + 1 < kinds.len) r.steps.solids.meshes.items[id].baked else null, .scale = if (i == 0) 0.5 else 1 };
        const set = try ground_test.Set.init(allocator, .{ .colour = .{ 0.1, 0.1, 0.1 }, .pattern = 0 });
        defer set.deinit(allocator);
        const weights = try allocator.alloc(u8, @as(usize, w.index.texels) * w.index.texels);
        defer allocator.free(weights);
        @memset(weights, 255);
        try r.steps.drawWorld(allocator, w, kinds, &.{.{ .set = set.mesh(), .weights = weights }});
        const t = &r.steps.terrain.?;

        const g = w.ground;
        const half = w.index.size / 2;
        var top: math.Vec3 = .{ 0, -std.math.inf(f32), 0 };
        var z = -half * 0.7;
        while (z < half * 0.7) : (z += 8) {
            var x = -half * 0.7;
            while (x < half * 0.7) : (x += 8) if (g.height(x, z) > top[1]) {
                top = .{ x, g.height(x, z), z };
            };
        }
        const toward_centre = if (@abs(top[0]) + @abs(top[2]) > 1) math.normalize(.{ -top[0], 0, -top[2] }) else math.Vec3{ 0, 0, -1 };
        const centre: math.Vec3 = .{ 0, g.height(0, 0), 0 };
        const air: math.Vec3 = .{ 0, g.height(0, half * 0.5) + 600, half * 0.5 };

        const probe_pipeline = try device.createComputePipeline(.{
            .module = try device.createShaderModule(@embedFile("shaders/heightprobe")),
            .entry = "cs_main",
            .workgroup_size = 64,
            .bindings = &.{ .uniform, .texture, .storage, .storage },
        });
        const points = try device.createBuffer(.{ .size = probe_count * 8, .usage = .{ .storage = true, .copy_dst = true } });
        const results = try device.createBuffer(.{ .size = probe_count * 4, .usage = .{ .storage = true, .copy_src = true } });
        const depth_pipeline = try device.createRenderPipeline(.{
            .module = try device.createShaderModule(@embedFile("shaders/terrain")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_depth",
            .color_format = .r32_uint,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .back,
            .bindings = terrain.Terrain.bindings[0..terrain.Terrain.height_bindings],
        });
        return .{
            .allocator = allocator,
            .device = device,
            .world = w,
            .renderer = r,
            .cameras = .{
                .{ .eye = centre + math.Vec3{ 0, 1.7, 0 }, .target = centre + math.Vec3{ 0, 1.6, -1 } },
                .{ .eye = top + math.Vec3{ 0, 14, 0 }, .target = top + math.Vec3{ 0, 13.8, 0 } + toward_centre },
                .{ .eye = air, .target = air + math.Vec3{ 0, -0.35, -1 } },
            },
            .probe = .{
                .pipeline = probe_pipeline,
                .group = try device.createBindGroup(probe_pipeline, &.{ .{ .buffer = t.uniform_buffer }, .{ .texture = t.heights }, .{ .buffer = points }, .{ .buffer = results } }),
                .points = points,
                .results = results,
            },
            .depth = .{
                .pipeline = depth_pipeline,
                .group = try device.createBindGroup(depth_pipeline, &.{ .{ .buffer = t.view_buffer }, .{ .buffer = t.uniform_buffer }, .{ .buffer = t.patch_buffer }, .{ .texture = t.heights } }),
            },
        };
    }

    pub fn deinit(self: *WorldTest) void {
        if (self.occlusion) |*o| o.deinit();
        self.occlusion_shots.deinit(self.allocator);
        self.with_pairs.deinit(self.allocator);
        self.renderer.deinit(self.allocator);
        self.world.deinit();
        self.allocator.destroy(self.world);
    }

    pub fn frame(self: *WorldTest) !?bool {
        const d = self.device;
        if (self.step == .occlusion) {
            const o = &self.occlusion.?;
            if (o.starting() and o.index >= self.first_flight_shot) {
                var released = false;
                var quiet: u32 = 0;
                while (quiet < 2) {
                    const changes = try self.world.update(o.shots[o.index].eye);
                    for (changes) |c| released = released or c.region == null;
                    self.renderer.applyWorld(changes);
                    self.world.wait();
                    quiet = if (changes.len == 0) quiet + 1 else 0;
                }
                o.note = if (released) " after a release" else "";
            }
            const passed = try o.frame() orelse return null;
            self.failed = self.failed or !passed;
            try self.startCanopy();
            self.step = .canopy_ids;
            return null;
        }
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) if (d.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        if (self.step == .done) return !self.failed;
        if (self.pending or self.step == .occlusion) return null;
        self.pending = true;
        switch (self.step) {
            .probe => {
                try self.placeProbes();
                d.writeBuffer(self.probe.points, 0, std.mem.sliceAsBytes(&self.points));
                const t = &self.renderer.steps.terrain.?;
                t.selection.setRanges(self.view().lod.proj_px);
                d.writeBuffer(t.uniform_buffer, 0, std.mem.asBytes(&t.selection.uniform));
                var pass = f.beginComputePass();
                pass.setPipeline(self.probe.pipeline);
                pass.setBindGroup(self.probe.group);
                pass.dispatch(probe_count / 64);
                pass.end();
                f.readBuffer(self.probe.results, 0, probe_count * 4);
            },
            .holes => {
                const size = d.size();
                if (!std.meta.eql(self.depth.size, size)) {
                    if (self.depth.ids) |t| d.destroyTexture(t);
                    if (self.depth.target) |t| d.destroyTexture(t);
                    self.depth.ids = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .r32_uint, .usage = .{ .render_target = true, .copy_src = true } });
                    self.depth.target = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .depth32_float, .usage = .{ .render_target = true } });
                    self.depth.size = size;
                }
                const v = self.view();
                const t = &self.renderer.steps.terrain.?;
                t.prepare(d, v.view_proj, v.lod, v.ray, size, .{});
                var pass = f.beginRenderPass(.{ .color = .{ .texture = self.depth.ids, .clear = @splat(shared.no_id) }, .depth = .{ .texture = self.depth.target.? } });
                t.draw(&pass, self.depth.pipeline, self.depth.group);
                pass.end();
                f.readTexture(self.depth.ids.?);
            },
            .shadows => {
                const r = &self.renderer;
                try r.render(self.allocator, &f, self.view(), .{ .time_of_day = shadow_suns[self.index / shadowmaps.cascade_count] });
                f.readBuffer(r.steps.shadows.counts[self.index % shadowmaps.cascade_count], 0, @sizeOf(shared.Counts));
            },
            .flight, .flight_pairs, .flight_far => {
                const r = &self.renderer;
                if (self.step == .flight) {
                    self.released = false;
                    for (0..2) |_| {
                        const changes = try self.world.update(self.view().lod.eye);
                        for (changes) |c| self.released = self.released or c.region == null;
                        r.applyWorld(changes);
                        self.world.wait();
                    }
                }
                try r.render(self.allocator, &f, self.view(), environment);
                switch (self.step) {
                    .flight => {
                        f.readBuffer(r.steps.solids.stream.?.args, 0, @sizeOf(shared.Counts));
                        r.steps.solids.freeze = true;
                    },
                    .flight_pairs => f.readBuffer(r.steps.solids.stream.?.draws, 0, shared.list_count * shared.pair_capacity * @sizeOf(shared.Pair)),
                    else => f.readBuffer(r.steps.solids.stream.?.far_list, 0, (shared.far_header + @as(u64, r.steps.solids.stream.?.instance_count)) * 4),
                }
            },
            .canopy_ids, .canopy_args, .canopy_far => {
                const r = &self.renderer;
                try r.render(self.allocator, &f, self.view(), environment);
                const st = r.steps.solids.stream.?;
                switch (self.step) {
                    .canopy_ids => f.readTexture(r.steps.solids.targets.?.ids),
                    .canopy_args => {
                        f.readBuffer(st.args, 0, @sizeOf(shared.Counts));
                        r.steps.solids.freeze = true;
                    },
                    else => f.readBuffer(st.far_list, 0, (shared.far_header + @as(u64, st.instance_count)) * 4),
                }
            },
            .occlusion, .done => unreachable,
        }
        return null;
    }

    fn view(self: *const WorldTest) View {
        const c: Camera = switch (self.step) {
            .flight, .flight_pairs, .flight_far => flight: {
                const half = self.world.index.size / 2 * 0.8;
                const t = @as(f32, @floatFromInt(self.index)) / (flight_steps - 1);
                const x = -half + 2 * half * t;
                const z = -half + 2 * half * t * 0.7;
                const eye: math.Vec3 = .{ x, self.world.ground.height(x, z) + 60, z };
                break :flight .{ .eye = eye, .target = eye + math.Vec3{ 1, -0.4, 0.7 } };
            },
            .shadows => self.cameras[0],
            .canopy_ids, .canopy_args, .canopy_far => self.canopyCamera(),
            else => self.cameras[@min(self.index, 2)],
        };
        var v: View = .init(self.device.size(), c.eye, c.target, std.math.pi / 3.0, 0.1);
        if (self.step == .flight or self.step == .flight_pairs or self.step == .flight_far) {
            v.lod.planes = @splat(.{ 0, 0, 0, 1 });
            v.lod.threshold_px = v.lod.proj_px / (720.0 / (2.0 * @tan(std.math.pi / 6.0)));
        }
        return v;
    }

    fn placeProbes(self: *WorldTest) !void {
        const g = self.world.ground;
        var prng: std.Random.DefaultPrng = .init(11);
        const random = prng.random();
        for (self.points[0..probe_samples]) |*p| {
            const i: f32 = @floatFromInt(random.uintLessThan(usize, g.n));
            const k: f32 = @floatFromInt(random.uintLessThan(usize, g.n));
            p.* = .{ g.origin + i * g.spacing, g.origin + k * g.spacing };
        }
        const size = self.world.index.size;
        for (self.points[probe_samples..][0..probe_between]) |*p| p.* = .{ g.origin + random.float(f32) * size, g.origin + random.float(f32) * size };
        const w = self.world;
        const r = &self.renderer;
        r.applyWorld(try w.update(.{ 0, 0, 0 }));
        var quiet: u32 = 0;
        while (quiet < 2) {
            w.wait();
            const changes = try w.update(.{ 0, 0, 0 });
            r.applyWorld(changes);
            quiet = if (changes.len == 0) quiet + 1 else 0;
        }
        const s = &r.steps.solids.streamed.?;
        var loaded: usize = 0;
        var exact: usize = 0;
        var first_wrong: ?shared.Instance = null;
        for (0..w.slot_count) |slot| {
            const st = s.slotStarts(slot);
            for (w.instances[st[0]..st[st.len - 1]]) |inst| {
                loaded += 1;
                if (g.height(inst.position[0], inst.position[2]) == inst.position[1]) exact += 1 else if (first_wrong == null) first_wrong = inst;
            }
        }
        self.report(loaded > 0 and exact == loaded, "instances stand on the ground: {d} of {d} loaded instances' stored heights equal Ground.height to the bit (first other {any})", .{ exact, loaded, first_wrong });
        const under = self.points[probe_samples + probe_between ..];
        var n: usize = 0;
        for (0..w.slot_count) |slot| {
            const st = s.slotStarts(slot);
            for (w.instances[st[0]..st[st.len - 1]]) |inst| {
                under[n % under.len] = .{ inst.position[0], inst.position[2] };
                n += 1;
            }
        }
        if (n < under.len) for (under[n..], 0..) |*p, i| {
            p.* = under[i % @max(n, 1)];
        };
    }

    fn check(self: *WorldTest, bytes: []const u8) !void {
        switch (self.step) {
            .probe => {
                const got = std.mem.bytesAsSlice(f32, bytes);
                const g = self.world.ground;
                var same: usize = 0;
                for (self.points[0..probe_samples], got[0..probe_samples]) |p, h| same += @intFromBool(g.height(p[0], p[1]) == h);
                self.report(same == probe_samples, "ground height on the GPU: {d} of {d} height samples equal Ground.height to the bit", .{ same, probe_samples });
                var worst: f32 = 0;
                for (self.points[probe_samples..][0..probe_between], got[probe_samples..][0..probe_between]) |p, h| worst = @max(worst, @abs(g.height(p[0], p[1]) - h));
                self.report(worst <= height_tolerance, "ground height on the GPU between samples: {d} points, at most {d:.6} m from Ground.height (at most {d} m allowed)", .{ probe_between, worst, height_tolerance });
                worst = 0;
                const under = self.points[probe_samples + probe_between ..];
                for (under, got[probe_samples + probe_between ..]) |p, h| worst = @max(worst, @abs(g.height(p[0], p[1]) - h));
                self.report(worst <= height_tolerance, "instances stand on the ground: under {d} of them the GPU's ground is at most {d:.6} m from their stored height (at most {d} m allowed)", .{ under.len, worst, height_tolerance });
                self.step = .holes;
                self.index = 0;
            },
            .holes => {
                self.checkHoles(std.mem.bytesAsSlice(u32, bytes));
                self.index += 1;
                if (self.index == self.cameras.len) {
                    self.checkPops();
                    self.step = .shadows;
                    self.index = 0;
                }
            },
            .shadows => {
                const k = self.index % shadowmaps.cascade_count;
                self.shadow_stats[k] = .of(std.mem.bytesToValue(shared.Counts, bytes));
                self.index += 1;
                if (k + 1 < shadowmaps.cascade_count) return;
                var overflow = false;
                for (self.shadow_stats) |s| overflow = overflow or s.overflow;
                const st = self.shadow_stats;
                self.report(!overflow, "world shadows (w8) at {d:.0}:00 from the ground at the centre: cluster pairs {d} / {d} / {d} / {d} and voxel instances {d} / {d} / {d} / {d} in the four cascades; a list overflowed: {}", .{
                    shadow_suns[self.index / shadowmaps.cascade_count - 1], st[0].pairs, st[1].pairs, st[2].pairs, st[3].pairs, st[0].far_instances, st[1].far_instances, st[2].far_instances, st[3].far_instances, overflow,
                });
                if (self.index == shadow_suns.len * shadowmaps.cascade_count) {
                    self.step = .flight;
                    self.index = 0;
                }
            },
            .flight => {
                self.flight_counts = std.mem.bytesToValue(shared.Counts, bytes);
                var pairs: u32 = 0;
                var kept: u32 = 0;
                var triangles: u32 = 0;
                for (self.flight_counts.lists) |a| {
                    pairs += a.pairs;
                    kept += a.draw.instance_count;
                    triangles += a.triangles;
                }
                const v = self.view();
                const r = &self.renderer;
                const s = &r.steps.solids.streamed.?;
                var want: u32 = 0;
                var drawn: usize = 0;
                var scratch: [1]shared.Instance = undefined;
                self.flight_far = @splat(0);
                for (0..s.instances.len) |i| if (s.drawn(i)) |e| {
                    scratch[0] = e[0];
                    const far = r.steps.solids.farOf(e[1]);
                    want += lod.countPairs(v.lod, r.steps.solids.baked.items[e[1]], far, r.steps.solids.bounds.items[e[1]], &scratch);
                    lod.countFar(v.lod, r.steps.solids.baked.items[e[1]], far, &scratch, &self.flight_far);
                    drawn += 1;
                };
                const apart = @as(f32, @floatFromInt(@max(pairs, want) - @min(pairs, want)));
                self.report(apart <= pair_tolerance * @as(f32, @floatFromInt(want)) and kept == pairs, "world flight step {d}: pairs: GPU {d} ({d} kept, {d} triangles), CPU {d} (at most {d}% apart), over {d} loaded instances of drawn kinds", .{ self.index, pairs, kept, triangles, want, pair_tolerance * 100, drawn });
                self.step = .flight_pairs;
            },
            .flight_pairs => {
                const pairs = std.mem.bytesAsSlice(shared.Pair, bytes);
                const s = &self.renderer.steps.solids.streamed.?;
                const base = self.renderer.steps.solids.baked_instances.items.len;
                var outside: usize = 0;
                var checked: usize = 0;
                try self.with_pairs.resize(self.allocator, self.renderer.steps.solids.stream.?.instance_count, false);
                self.with_pairs.unsetAll();
                for (self.flight_counts.lists[0..shared.list_count], 0..) |a, l| for (pairs[l * shared.pair_capacity ..][0..a.draw.instance_count]) |p| {
                    checked += 1;
                    outside += @intFromBool(p.instance < base or s.drawn(p.instance - base) == null);
                    if (p.instance < self.with_pairs.bit_length) self.with_pairs.set(p.instance);
                };
                if (self.released) self.report(outside == 0, "world flight step {d}, after a release: {d} of {d} pairs name an instance outside the loaded slots' drawn kinds", .{ self.index, outside, checked });
                self.step = .flight_far;
            },
            .flight_far => try self.checkFlightFar(std.mem.bytesAsSlice(u32, bytes)),
            .canopy_ids => {
                self.checkCanopyPixels(std.mem.bytesAsSlice(u32, bytes));
                self.step = .canopy_args;
            },
            .canopy_args => {
                self.canopy_counts = std.mem.bytesToValue(shared.Counts, bytes);
                self.step = .canopy_far;
            },
            .canopy_far => {
                const far_list = std.mem.bytesAsSlice(u32, bytes);
                var past: usize = 0;
                var drawn: usize = 0;
                for (self.canopy_counts.far, 0..) |a, slot| if (a.draw.instance_count > 0) for (far_list[shared.far_header + far_list[slot] ..][0..a.draw.instance_count]) |i| {
                    drawn += 1;
                    past += @intFromBool(self.pastBand(i));
                };
                self.report(drawn > 0 and past == 0, "canopy (w9): {d} of {d} instances drawn as voxels are past the hand-over's band", .{ past, drawn });
                self.renderer.steps.solids.freeze = false;
                self.step = .done;
            },
            .occlusion, .done => unreachable,
        }
    }

    fn checkFlightFar(self: *WorldTest, far_list: []align(1) const u32) !void {
        const r = &self.renderer;
        const s = &r.steps.solids.streamed.?;
        const base = r.steps.solids.baked_instances.items.len;
        var got: [shared.far_slots / 2]u32 = @splat(0);
        var far: std.DynamicBitSetUnmanaged = try .initEmpty(self.allocator, self.with_pairs.bit_length);
        defer far.deinit(self.allocator);
        var band: std.DynamicBitSetUnmanaged = try .initEmpty(self.allocator, self.with_pairs.bit_length);
        defer band.deinit(self.allocator);
        for (self.flight_counts.far, 0..) |a, slot| {
            got[slot % shared.far_slots / 2] += a.draw.instance_count;
            if (a.draw.instance_count > 0) for (far_list[shared.far_header + far_list[slot] ..][0..a.draw.instance_count]) |i| (if (slot % 2 == 1) band else far).set(i);
        }
        var both: usize = 0;
        var neither: usize = 0;
        var in_band: usize = 0;
        for (0..s.instances.len) |i| if (s.drawn(i) != null) {
            const k = base + i;
            both += @intFromBool(far.isSet(k) and self.with_pairs.isSet(k));
            neither += @intFromBool(!far.isSet(k) and !band.isSet(k) and !self.with_pairs.isSet(k));
            in_band += @intFromBool(band.isSet(k));
        };
        const levels = r.steps.solids.baked.items[0].voxel_levels.len;
        var apart: u32 = 0;
        var total: u32 = 0;
        for (got[0..levels], self.flight_far[0..levels]) |g, w| {
            apart += @max(g, w) - @min(g, w);
            total += w;
        }
        self.report(@as(f32, @floatFromInt(apart)) <= pair_tolerance * @as(f32, @floatFromInt(total)) and total > 0 and both == 0 and neither == 0, "world flight step {d}: far instances per voxel level: GPU {any}, CPU {any}; {d} in the band; drawn both ways outside it {d}, neither way {d}", .{ self.index, got[0..levels], self.flight_far[0..levels], in_band, both, neither });
        try self.nextFlightStep();
    }

    fn nextFlightStep(self: *WorldTest) !void {
        self.renderer.steps.solids.freeze = false;
        self.index += 1;
        self.step = .flight;
        if (self.index < flight_steps) return;
        try self.startOcclusion();
        self.step = .occlusion;
    }

    fn startOcclusion(self: *WorldTest) !void {
        const w = self.world;
        const r = &self.renderer;
        const centre = self.cameras[0].eye;
        var quiet: u32 = 0;
        while (quiet < 2) {
            const changes = try w.update(centre);
            r.applyWorld(changes);
            w.wait();
            quiet = if (changes.len == 0) quiet + 1 else 0;
        }
        const a = self.allocator;
        const shots = &self.occlusion_shots;
        for (self.cameras, [_][]const u8{ "cut to the ground", "cut to a hilltop", "cut to the air" }) |c, name|
            try shots.append(a, .{ .eye = c.eye, .target = c.target, .name = name, .again = true, .reference = true });
        try selftest.turnShots(a, shots, centre);
        const s = &r.steps.solids.streamed.?;
        var nearest: ?shared.Instance = null;
        for (0..s.instances.len) |i| if (s.drawn(i)) |e| {
            if (nearest == null or math.length(e[0].position - centre) < math.length(nearest.?.position - centre)) nearest = e[0];
        };
        if (nearest) |tree| try selftest.trunkShots(a, shots, tree);
        self.first_flight_shot = shots.items.len;
        const half = w.index.size / 2 * 0.8;
        inline for (0..occlusion_flight_steps) |k| {
            const t = @as(f32, @floatFromInt(k)) / (occlusion_flight_steps - 1);
            const x = -half + 2 * half * t;
            const z = half - 2 * half * t * 0.7;
            const eye: math.Vec3 = .{ x, w.ground.height(x, z) + 30, z };
            try shots.append(a, .{ .eye = eye, .target = eye + math.Vec3{ 1, -0.3, -0.7 }, .name = std.fmt.comptimePrint("flight step {d}", .{k}), .reference = k % 3 == 2 });
        }
        self.occlusion = try .init(a, self.device, r, "world", shots.items);
        r.steps.solids.culling = .{};
    }

    fn startCanopy(self: *WorldTest) !void {
        const w = self.world;
        const r = &self.renderer;
        const eye = self.canopyCamera().eye;
        var quiet: u32 = 0;
        while (quiet < 2) {
            const changes = try w.update(eye);
            r.applyWorld(changes);
            w.wait();
            quiet = if (changes.len == 0) quiet + 1 else 0;
        }
        const all = canopy.Canopy.bindings ++ lighting.bindings;
        var n: [4]u32 = @splat(0);
        for (all) |b| n[@backingInt(b)] += 1;
        const limit = [4]u32{ core_limits.uniforms, core_limits.storage, core_limits.textures, core_limits.samplers };
        self.report(n[0] <= limit[0] and n[1] <= limit[1] and n[2] <= limit[2] and n[3] <= limit[3], "canopy (w9): its forward pipeline binds {d} uniform buffers, {d} storage buffers, {d} textures and {d} samplers (core WebGPU allows {d}, {d}, {d} and {d} a stage)", .{ n[0], n[1], n[2], n[3], limit[0], limit[1], limit[2], limit[3] });

        const texels = r.steps.terrain.?.selection.uniform.map_texels;
        const spacing = r.steps.terrain.?.selection.uniform.map_spacing;
        const origin = r.steps.terrain.?.selection.uniform.origin;
        const a = self.allocator;
        const side = 2 * texels;
        const shape = try a.alloc([4]u8, side * side);
        defer a.free(shape);
        const look = try a.alloc([4]u8, texels * texels);
        defer a.free(look);
        @memset(look, .{ 60, 90, 40, 200 });
        for (0..side) |k| for (0..side) |i| {
            const x = origin + @as(f32, @floatFromInt(i)) * spacing / 2 - meadow_centre[0];
            const z = origin + @as(f32, @floatFromInt(k)) * spacing / 2 - meadow_centre[1];
            const half: f32 = tree_side * spacing / 4;
            const top: f32, const cover: u8 = if (@abs(x) < half and @abs(z) < half) .{ tree_top, tree_cover } else if (x * x + z * z < meadow_radius * meadow_radius) .{ 0, 0 } else .{ canopy_top, 255 };
            shape[k * side + i] = .{ @intFromFloat(top / format.canopy_height_unit), cover, 128, 128 };
        };
        try r.steps.drawCanopy(a, std.mem.sliceAsBytes(shape), std.mem.sliceAsBytes(look), w.radius - r.steps.solids.far.handover_band);
        const s = &r.steps.solids.streamed.?;
        var loaded: usize = 0;
        var farthest: f32 = 0;
        const rs = w.index.region_size;
        for (0..s.instances.len) |i| if (s.drawn(i)) |e| {
            loaded += 1;
            var gap: [2]f32 = undefined;
            for (&gap, [_]f32{ e[0].position[0], e[0].position[2] }, [_]f32{ eye[0], eye[2] }) |*g, p, c| {
                const lo = @floor((p + w.index.size / 2) / rs) * rs - w.index.size / 2;
                g.* = @max(lo - c, 0, c - lo - rs);
            }
            farthest = @max(farthest, @sqrt(gap[0] * gap[0] + gap[1] * gap[1]));
        };
        const reach = self.bandEnd() + @import("../world/world.zig").hysteresis;
        self.report(loaded > 0 and farthest < reach, "canopy (w9): {d} instances loaded, in regions at most {d:.0} m from the camera on the ground (under {d:.0} m, the hand-over, its band and the release margin, asked)", .{ loaded, farthest, reach });

        r.steps.solids.culling = .{ .instances = false, .clusters = false };
    }

    fn canopyCamera(self: *const WorldTest) Camera {
        const g = self.world.ground;
        const eye: math.Vec3 = .{ 0, g.height(0, 0) + 150, 0 };
        return .{ .eye = eye, .target = .{ meadow_centre[0], g.height(meadow_centre[0], meadow_centre[1]) + 10, meadow_centre[1] } };
    }

    fn bandEnd(self: *const WorldTest) f32 {
        return self.renderer.steps.solids.far.handover + self.renderer.steps.solids.far.handover_band;
    }

    fn pastBand(self: *const WorldTest, index: u32) bool {
        const r = &self.renderer;
        const base = r.steps.solids.baked_instances.items.len;
        if (index < base) return false;
        const e = r.steps.solids.streamed.?.drawn(index - base) orelse return false;
        const mesh = r.steps.solids.baked.items[e[1]];
        const centre = @as(math.Vec3, e[0].position) + math.rotate(e[0].rotation, mesh.bounds[0..3].*) * @as(math.Vec3, @splat(e[0].scale));
        return math.length(centre - self.canopyCamera().eye) > self.bandEnd() + 0.5;
    }

    fn checkCanopyPixels(self: *WorldTest, ids: []align(1) const u32) void {
        const r = &self.renderer;
        const size = r.steps.solids.targets.?.size;
        const v = self.view();
        const g = self.world.ground;
        const eye = v.lod.eye;
        const end = self.bandEnd();
        const tree_ground = g.height(meadow_centre[0], meadow_centre[1]);
        var bare: usize = 0;
        var first_bare: ?[3]f32 = null;
        var crown: usize = 0;
        var covered: usize = 0;
        for (0..size[1]) |y| for (0..size[0]) |x| {
            const ndc: [2]f32 = .{ (@as(f32, @floatFromInt(x)) + 0.5) / @as(f32, @floatFromInt(size[0])) * 2 - 1, 1 - (@as(f32, @floatFromInt(y)) + 0.5) / @as(f32, @floatFromInt(size[1])) * 2 };
            const dir = math.normalize(v.ray[2] + v.ray[0] * @as(math.Vec3, @splat(ndc[0])) + v.ray[1] * @as(math.Vec3, @splat(ndc[1])));
            const id = ids[y * size[0] + x];
            if (hitsBox(eye, dir, .{ meadow_centre[0] - crown_half, tree_ground + crown_low, meadow_centre[1] - crown_half }, .{ meadow_centre[0] + crown_half, tree_ground + crown_high, meadow_centre[1] + crown_half })) {
                crown += 1;
                covered += @intFromBool(id == shared.canopy_id);
            }
            if (id != shared.terrain_id) continue;
            const half = self.world.index.size / 2;
            var t: f32 = 1;
            while (t < 30_000) : (t += @max(1, t * 0.005)) {
                const p = eye + dir * @as(math.Vec3, @splat(t));
                if (@abs(p[0]) > half or @abs(p[2]) > half) break;
                if (p[1] > g.height(p[0], p[2]) + canopy_top) continue;
                const mx = p[0] - meadow_centre[0];
                const mz = p[2] - meadow_centre[1];
                const reach = meadow_radius + meadow_margin;
                if (t > end + band_margin and mx * mx + mz * mz > reach * reach) {
                    bare += 1;
                    if (first_bare == null) first_bare = .{ @floatFromInt(x), @floatFromInt(y), t };
                }
                break;
            }
        };
        self.report(bare == 0, "canopy (w9): {d} pixels show the ground where their ray meets the canopy more than {d:.0} m past the hand-over's band, {d:.0} m, outside the meadow (the first at pixel and metres {any})", .{ bare, band_margin, end, first_bare });
        self.report(crown > 0 and 2 * covered >= crown, "canopy (w9): the lone tree in the meadow {d:.0} m out covers {d} of the {d} pixels of its crown (at least half asked)", .{ math.length(math.Vec3{ meadow_centre[0], tree_ground, meadow_centre[1] } - eye), covered, crown });
    }

    fn checkHoles(self: *WorldTest, depth: []align(1) const u32) void {
        const v = self.view();
        const size = self.device.size();
        const t = &self.renderer.steps.terrain.?.selection;
        const g = self.world.ground;
        const eye = v.lod.eye;
        var required: usize = 0;
        var holes: usize = 0;
        var first_hole: ?[2]usize = null;
        var compared: usize = 0;
        var worst: f32 = 0;
        for (0..size[1]) |y| {
            for (0..size[0]) |x| {
                const ndc: [2]f32 = .{ (@as(f32, @floatFromInt(x)) + 0.5) / @as(f32, @floatFromInt(size[0])) * 2 - 1, 1 - (@as(f32, @floatFromInt(y)) + 0.5) / @as(f32, @floatFromInt(size[1])) * 2 };
                const ray = v.ray[2] + v.ray[0] * @as(math.Vec3, @splat(ndc[0])) + v.ray[1] * @as(math.Vec3, @splat(ndc[1]));
                const bits = depth[y * size[0] + x];
                if (bits == shared.no_id) {
                    if (self.dipsBelowGround(eye, math.normalize(ray))) {
                        required += 1;
                        holes += 1;
                        if (first_hole == null) first_hole = .{ x, y };
                    }
                    continue;
                }
                required += 1;
                const p = eye + ray * @as(math.Vec3, @splat(v.lod.near / @as(f32, @bitCast(bits))));
                if (math.length(p - eye) > t.uniform.morph[0][0]) continue;
                compared += 1;
                worst = @max(worst, @abs(p[1] - g.height(p[0], p[2])) - twist(g, p[0], p[2]) / 4);
            }
        }
        const i = self.index;
        self.report(holes == 0 and required > 0, "terrain camera {d}: {d} of {d} checked pixels whose ray dips clearly below the ground are left at the clear depth (first at {any})", .{ i, holes, required, first_hole });
        const bound = @as(f32, max_triangles) * std.math.pow(f32, v.lod.proj_px / terrain.reference_proj_px, 2);
        self.report(@as(f32, @floatFromInt(t.triangles())) <= bound and t.dropped == 0, "terrain camera {d}: {d} patches, {d} triangles (at most {d:.0} allowed at this size), {d} dropped", .{ i, t.patches.items.len, t.triangles(), bound, t.dropped });
        if (i < 2) self.report(compared > 0 and worst <= depth_tolerance, "terrain camera {d}: height from depth at {d} pixels within {d:.0} m: at most {d:.4} m from Ground.height beyond the bilinear quad's twist / 4 (at most {d} m allowed)", .{ i, compared, t.uniform.morph[0][0], worst, depth_tolerance });
    }

    fn dipsBelowGround(self: *const WorldTest, eye: math.Vec3, dir: math.Vec3) bool {
        const g = self.world.ground;
        const end = g.origin + self.world.index.size;
        var t: f32 = 1;
        while (t < 30_000) : (t += @max(1, t * 0.01)) {
            const p = eye + dir * @as(math.Vec3, @splat(t));
            if (p[0] < g.origin or p[2] < g.origin or p[0] > end or p[2] > end) return false;
            if (p[1] > self.world.index.high and dir[1] >= 0) return false;
            if (p[1] < g.height(p[0], p[2]) - 1 - 0.01 * t) return true;
        }
        return false;
    }

    fn checkPops(self: *WorldTest) void {
        const g = self.world.ground;
        const t = &self.renderer.steps.terrain.?.selection;
        const size = self.device.size();
        const proj_px = @as(f32, @floatFromInt(size[1])) / (2 * @tan(std.math.pi / 6.0));
        const everything: [6]math.Vec4 = @splat(.{ 0, 0, 0, 1 });
        const start: math.Vec3 = .{ 0, 0, 0 };
        var points: [40 * 25][2]f32 = undefined;
        for (0..40) |di| for (0..25) |ai| {
            const dist = 50 * std.math.pow(f32, 80, @as(f32, @floatFromInt(di)) / 39);
            const a = -0.6 + 1.2 * @as(f32, @floatFromInt(ai)) / 24 - std.math.pi / 2.0;
            points[di * 25 + ai] = .{ start[0] + @cos(a) * dist, start[2] + @sin(a) * dist };
        };
        var last: [points.len]?f32 = @splat(null);
        var worst: f32 = 0;
        var worst_at: [2]f32 = .{ 0, 0 };
        for (0..walk_steps) |s| {
            const z = start[2] - @as(f32, @floatFromInt(s)) * walk_step;
            const eye: math.Vec3 = .{ start[0], g.height(start[0], z) + 2, z };
            t.select(.{ .planes = everything, .eye = eye, .proj_px = proj_px, .threshold_px = 1, .near = 0.1 });
            for (points, &last) |p, *l| {
                const h = t.drawnHeight(eye, p[0], p[1]) orelse continue;
                if (l.*) |before| {
                    const px = @abs(h - before) * proj_px / math.length(math.Vec3{ p[0], h, p[1] } - eye);
                    if (px > worst) {
                        worst = px;
                        worst_at = p;
                    }
                }
                l.* = h;
            }
        }
        self.report(worst <= max_pop_px, "no pops: walking {d} m in {d} m steps, the drawn terrain at {d} fixed points moves at most {d:.3} pixels in one step (at ({d:.0}, {d:.0}); at most {d} allowed)", .{ walk_steps * walk_step, walk_step, points.len, worst, worst_at[0], worst_at[1], max_pop_px });
    }

    fn report(self: *WorldTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

fn hitsBox(eye: math.Vec3, dir: math.Vec3, lo: math.Vec3, hi: math.Vec3) bool {
    var near: f32 = 0;
    var far: f32 = std.math.inf(f32);
    inline for (0..3) |a| {
        const t0 = (lo[a] - eye[a]) / dir[a];
        const t1 = (hi[a] - eye[a]) / dir[a];
        near = @max(near, @min(t0, t1));
        far = @min(far, @max(t0, t1));
    }
    return near <= far;
}

fn twist(g: anytype, x: f32, z: f32) f32 {
    const last: f32 = @floatFromInt(g.n - 1);
    const fx = std.math.clamp((x - g.origin) / g.spacing, 0, last);
    const fz = std.math.clamp((z - g.origin) / g.spacing, 0, last);
    const i = @min(@as(usize, @intFromFloat(fz)), g.n - 2) * g.n + @min(@as(usize, @intFromFloat(fx)), g.n - 2);
    return @abs(g.h[i] - g.h[i + 1] - g.h[i + g.n] + g.h[i + g.n + 1]);
}
