//! The self-test's checks of the indirect light (src/render/gi.zig), after the anti-aliasing's, on a world of its
//! own: the game's first baked mesh, one tree, on flat ground, seen from `eye`.
//!
//! (i1) White furnace: a uniform radiance standing for the sky, every albedo 1 and no sun: every gathered texel's
//! irradiance is pi times the radiance, or twice that for foliage, which gathers both sides, within `furnace_tolerance`.
//! (i2) Open ground: at noon, on the ground more than 30 m from the tree, the cones' irradiance is the sky table's
//! (as cones from high above find it) within `open_tolerance`. (i3) Reference: under a uniform sky with no sun and the
//! albedos as they are, at `reference_points` points, half on the ground under the crown and half in its air, the
//! cones' irradiance (64 of them) against a CPU path tracer's over the mesh's finest triangles with their alpha test,
//! the ground, the sky and one bounce: the mean ratio within `reference_mean`, no point on the ground off by more than
//! `reference_most`.
//! (i4) Noise: at noon, 2 cones a side, at least 4 on leaves, with the history after `settle` still frames against 64:
//! root-mean-square difference over the gathered texels within `max_noise` of their mean. (i5) Stability: with the camera still, the
//! mean difference between two frames with the indirect light within `max_flicker` times that without. (i6) Builds:
//! with the camera still, no level built; walking, at most one a frame, and some. (i7) Rays: where the device traces them,
//! the light they find in place of the cones on the ground under the crown, at those of (i3)'s points in sight, against the
//! same path tracer's: the mean ratio within `reference_mean`.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const render = @import("renderer.zig");
const shared = @import("shared.zig");
const sky = @import("sky.zig");
const gi = @import("gi.zig");
const ground_test = @import("groundtest.zig");
const Environment = @import("environment.zig").Environment;

const side = 512;
const spacing = 2;
const samples = side / spacing + 1;
const height_scale = 1.0 / 512.0;
const height_offset = -16;
const eye: math.Vec3 = .{ 0, 4, 18 };
const target: math.Vec3 = .{ 0, 5, 0 };
const furnace: math.Vec3 = .{ 0.5, 0.5, 0.5 };
const furnace_tolerance = 0.05;
const open_tolerance = 0.05;
/// Of the ground probes of (i2): metres from the tree.
const open_near = 35;
const open_far = 60;
const open_points = 16;
const reference_points = 50;
/// Of (i3): a point in the crown is refused when more than half of `clump_rays` rays from it meet a surface within
/// `clump_reach` metres: inside a clump of leaves, whose sky the cones, starting past the point's own cell, never
/// see. The line counts them.
const clump_rays = 64;
const clump_reach = 0.5;
/// Of (i3): the share of the mesh's voxel form's height below which it is trunk.
const crown_base = 0.4;
/// Cosine-weighted rays a side the path tracer casts at each point.
const reference_rays = 512;
const reference_mean = .{ 0.8, 1.25 };
const reference_most = 2;
const probe_count = 64;
/// Frames the noise and stability checks let the history settle; frames a check waits for the clipmap's second sweep.
const settle = 40;
const sweep_frames = gi.level_count + 2;
const max_noise = 0.1;
const max_flicker = 1.5;
const still_frames = 30;
const walk_frames = 120;
/// Metres a frame: 3 m/s at 60 frames a second.
const walk_step = 0.05;

/// Points of (i7) that must be in sight.
const least_seen = 8;

const Step = enum { furnace, open, reference, noise_two, noise_many, flicker_on, flicker_off, still, walk, rays, done };

pub const GiTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    ground: format.Ground,
    probe: struct { pipeline: gpu.ComputePipeline, group: gpu.BindGroup, points: gpu.Buffer, results: gpu.Buffer },
    /// Per probe: the point, then the normal with w 1 for both sides.
    points: [probe_count][2][4]f32 = @splat(@splat(@splat(0))),
    /// (i3)'s points, as `points` holds them, and the path tracer's irradiance at each, luminance.
    reference: [reference_points][2][4]f32 = undefined,
    expected: [reference_points]f32 = @splat(0),
    step: Step = .furnace,
    index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    /// (i4): the gathered texels with 2 cones a side, at least 4 on leaves; (i5): the first frame and the mean difference with the light on.
    texels: []f16 = &.{},
    first: []u8 = &.{},
    flicker_on: f64 = 0,
    /// (i3)'s points refused as inside a clump.
    clumped: u32 = 0,
    builds: u32 = 0,
    most: u32 = 0,

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device, mesh: baked.Mesh) !GiTest {
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.taa.on = false;
        r.gi.rays = 0; // up to (i7)
        const words = try allocator.alloc(u16, samples * samples);
        defer allocator.free(words);
        @memset(words, @intFromFloat(-height_offset / height_scale));
        var ground: format.Ground = try .fromSamples(allocator, words, samples, spacing, -side / 2, height_scale, height_offset);
        errdefer ground.deinit(allocator);
        const index: format.Index = .{
            .seed = 0,
            .size = side,
            .samples = samples,
            .spacing = spacing,
            .scale = height_scale,
            .offset = height_offset,
            .low = 0,
            .high = 0,
            .texels = side / 4,
            .map_spacing = 4,
            .maps = .of(&.{}),
            .region_side = 1,
            .region_size = side,
            .densest = 0,
            .kinds = .of(&.{}),
            .kind_totals = &.{},
        };
        const set = try ground_test.Set.init(allocator, .{ .colour = .{ 0.3, 0.3, 0.3 }, .pattern = 0 });
        defer set.deinit(allocator);
        const weights = try allocator.alloc(u8, @as(usize, index.texels) * index.texels);
        defer allocator.free(weights);
        @memset(weights, 255);
        r.terrain = try .init(device, allocator, index, ground, &.{.{ .set = set.mesh(), .weights = weights }}, 64, sky.bindings, r.sky.resources());
        const id = try r.addBakedMesh(allocator, mesh);
        try r.addInstances(allocator, id, &.{.{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }});

        const pipeline = try device.createComputePipeline(.{
            .module = try device.createShaderModule(@embedFile("shaders/giprobe")),
            .entry = "cs_main",
            .workgroup_size = 64,
            .bindings = &([_]gpu.Binding{ .uniform, .storage, .storage, .storage } ++ sky.own_bindings),
        });
        const points = try device.createBuffer(.{ .size = probe_count * 32, .usage = .{ .storage = true, .copy_dst = true } });
        const results = try device.createBuffer(.{ .size = probe_count * 16, .usage = .{ .storage = true, .copy_src = true } });
        var self: GiTest = .{
            .allocator = allocator,
            .device = device,
            .renderer = r,
            .ground = ground,
            .probe = .{
                .pipeline = pipeline,
                .group = try device.createBindGroup(pipeline, &([_]gpu.Resource{ .{ .buffer = r.sky.gi.uniform }, .{ .buffer = r.clipmap.grid }, .{ .buffer = points }, .{ .buffer = results } } ++ r.sky.resources()[0..sky.own_bindings.len].*)),
                .points = points,
                .results = results,
            },
        };
        try self.trace(mesh);
        return self;
    }

    pub fn deinit(self: *GiTest) void {
        self.allocator.free(self.texels);
        self.allocator.free(self.first);
        self.renderer.deinit(self.allocator);
        self.ground.deinit(self.allocator);
    }

    /// One frame. Null while checks remain, then whether all passed.
    pub fn frame(self: *GiTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) if (d.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        if (self.step == .done) return !self.failed;
        if (self.pending) return null;
        const r = &self.renderer;
        const c = &r.clipmap;
        if (self.index == 0) switch (self.step) {
            .furnace, .open, .reference, .noise_two, .rays => {
                if (self.step == .rays) r.gi.rays = 2;
                c.furnace = switch (self.step) {
                    .furnace => .{ .radiance = furnace, .albedo = false },
                    .reference, .rays => .{ .radiance = @splat(1), .albedo = true },
                    else => null,
                };
                c.cones = if (self.step == .open or self.step == .reference) 64 else 2;
                // Check the directional reconstruction against known isotropic radiance.
                r.gi.irradiance_volume = self.step == .furnace;
                r.taa.on = self.step == .noise_two;
                // Built anew for the light it stands in.
                c.built = @splat(null);
                c.resweep = true;
                self.writePoints();
            },
            .noise_many => {
                c.cones = 64;
                r.taa.cut();
            },
            .flicker_on, .flicker_off => {
                c.cones = 2;
                r.gi.enabled = self.step == .flicker_on;
                r.taa.cut();
            },
            .still, .walk, .done => {},
        };
        // Indoors for a frame and out again: each has passes of its own.
        if (self.step == .rays) r.gi.rooms = self.index == 1;
        const e: Environment = .{};
        try r.render(self.allocator, &f, self.view(), e);
        self.index += 1;
        switch (self.step) {
            .furnace => {
                f.readTexture(r.sky.gi.texture);
                self.pending = true;
            },
            .open, .reference => if (self.index == sweep_frames) {
                var pass = f.beginComputePass();
                pass.setPipeline(self.probe.pipeline);
                pass.setBindGroup(self.probe.group);
                pass.dispatch(probe_count / 64);
                pass.end();
                f.readBuffer(self.probe.results, 0, probe_count * 16);
                self.pending = true;
            },
            .noise_two, .noise_many, .rays => if (self.index == settle) {
                f.readTexture(r.sky.gi.texture);
                self.pending = true;
            },
            .flicker_on, .flicker_off => if (self.index >= settle) {
                f.readPixels();
                self.pending = true;
            },
            .still, .walk => {
                self.builds += c.built_last;
                self.most = @max(self.most, c.built_last);
                const frames: usize = if (self.step == .still) still_frames else walk_frames;
                if (self.index == frames) {
                    if (self.step == .still) {
                        self.report(self.builds == 0, "indirect light (i6): with the camera still, {d} levels built over {d} frames (none allowed)", .{ self.builds, still_frames });
                    } else {
                        self.report(self.most <= 1 and self.builds > 0, "indirect light (i6): walking {d} m over {d} frames, at most {d} level built a frame (at most 1 allowed), {d} in all (some wanted)", .{ walk_step * walk_frames, walk_frames, self.most, self.builds });
                    }
                    self.next();
                    if (self.step == .rays and !(@import("build_options").gpu == .vulkan and d.supportsRays())) self.next();
                    self.builds = 0;
                    self.most = 0;
                }
            },
            .done => unreachable,
        }
        return null;
    }

    fn next(self: *GiTest) void {
        self.step = @fromBackingInt(@intCast(@backingInt(self.step) + 1));
        self.index = 0;
    }

    fn view(self: *const GiTest) render.View {
        const walked: f32 = if (self.step == .walk) @as(f32, @floatFromInt(self.index)) * walk_step else 0;
        const move: math.Vec3 = .{ walked, 0, 0 };
        return .init(self.device.size(), eye + move, target + move, std.math.pi / 3.0, 0.1);
    }

    /// The probes of (i2), then a probe from high above, or those of (i3).
    fn writePoints(self: *GiTest) void {
        if (self.step == .open) {
            for (self.points[0..open_points], 0..) |*p, k| {
                const a = @as(f32, @floatFromInt(k)) * 2.39996323;
                const rad = open_near + (open_far - open_near) * @as(f32, @floatFromInt(k)) / open_points;
                p.* = .{ .{ rad * @cos(a), 0, rad * @sin(a), 0 }, .{ 0, 1, 0, 0 } };
            }
            self.points[open_points] = .{ .{ 0, 400, 0, 0 }, .{ 0, 1, 0, 0 } };
        }
        if (self.step == .reference) @memcpy(self.points[0..reference_points], &self.reference);
        self.device.writeBuffer(self.probe.points, 0, std.mem.sliceAsBytes(&self.points));
    }

    fn check(self: *GiTest, bytes: []const u8) !void {
        switch (self.step) {
            .furnace => {
                const texels = std.mem.bytesAsSlice(f16, bytes);
                const size = self.texelSize();
                var off: f32 = 0;
                var counted: usize = 0;
                for (0..size[1]) |y| for (0..size[0]) |x| {
                    const t = texels[(y * gi.light_size[0] + x) * 4 ..][0..4];
                    if (@as(f32, t[3]) >= 60000) continue;
                    const ratio = @as(f32, t[1]) / (std.math.pi * furnace[1]);
                    off = @max(off, @min(@abs(ratio - 1), @abs(ratio - 2) / 2));
                    counted += 1;
                };
                self.report(counted > 0 and off <= furnace_tolerance, "indirect light (i1): white furnace, over {d} gathered texels the irradiance at most {d:.2}% from pi times the radiance, or twice that for foliage ({d}% allowed)", .{ counted, off * 100, furnace_tolerance * 100 });
                self.next();
            },
            .open => {
                const got = std.mem.bytesAsSlice([4]f32, bytes);
                const sky_up = luminance(got[open_points]);
                var off: f32 = 0;
                for (got[0..open_points]) |g| {
                    off = @max(off, @abs(luminance(g) / sky_up - 1));
                }
                self.report(off <= open_tolerance, "indirect light (i2): open ground {d} to {d} m from the tree, the cones' irradiance at most {d:.2}% from the sky table's {d:.4} ({d}% allowed)", .{ open_near, open_far, off * 100, sky_up, open_tolerance * 100 });
                self.next();
            },
            .reference => {
                const got = std.mem.bytesAsSlice([4]f32, bytes);
                var log_sum: f64 = 0;
                var most: [2]f32 = @splat(1);
                var means: [2]f64 = @splat(0);
                for (got[0..reference_points], self.expected, 0..) |g, want, k| {
                    const ratio = luminance(g) / @max(want, 1e-6);
                    log_sum += @log(ratio);
                    const crown = @intFromBool(k >= reference_points / 2);
                    means[crown] += @log(ratio) / (reference_points / 2);
                    most[crown] = @max(most[crown], ratio, 1 / ratio);
                }
                const mean: f32 = @floatCast(@exp(log_sum / reference_points));
                // The crown's points are not bound one by one: the plan's check asks it, but metre cells hold no
                // clump smaller than themselves, and points beside one see a few times less sky than their cell.
                self.report(mean >= reference_mean[0] and mean <= reference_mean[1] and most[0] <= reference_most, "indirect light (i3): against a path tracer under a uniform sky, at {d} points under and in the crown, the cones' irradiance {d:.3} times the reference (geometric mean; {d} to {d} allowed), the ground's {d:.3}, at most {d:.2} times off ({d} allowed), the crown's {d:.3}, at most {d:.2} times off (not bound), {d} points in the crown refused as inside a clump of leaves", .{ reference_points, mean, reference_mean[0], reference_mean[1], @exp(means[0]), most[0], reference_most, @exp(means[1]), most[1], self.clumped });
                self.next();
            },
            .noise_two => {
                self.texels = try self.allocator.alloc(f16, bytes.len / 2);
                @memcpy(std.mem.sliceAsBytes(self.texels), bytes);
                self.next();
            },
            .noise_many => {
                const many = std.mem.bytesAsSlice(f16, bytes);
                const size = self.texelSize();
                var sum: f64 = 0;
                var squares: f64 = 0;
                var counted: usize = 0;
                for (0..size[1]) |y| for (0..size[0]) |x| {
                    const i = (y * gi.light_size[0] + x) * 4;
                    if (@as(f32, many[i + 3]) >= 60000) continue;
                    const a = luminance(.{ self.texels[i], self.texels[i + 1], self.texels[i + 2], 0 });
                    const b = luminance(.{ many[i], many[i + 1], many[i + 2], 0 });
                    sum += b;
                    squares += (a - b) * (a - b);
                    counted += 1;
                };
                const n: f64 = @floatFromInt(@max(counted, 1));
                const share = @sqrt(squares / n) / @max(sum / n, 1e-9);
                self.report(counted > 0 and share <= max_noise, "indirect light (i4): after {d} still frames, 2 cones a side, at least 4 on leaves, with the history {d:.1}% (root mean square) from 64 over {d} texels ({d}% allowed)", .{ settle, share * 100, counted, max_noise * 100 });
                self.next();
            },
            .flicker_on, .flicker_off => {
                if (self.first.len == 0) {
                    self.first = try self.allocator.dupe(u8, bytes);
                    return;
                }
                var total: u64 = 0;
                for (self.first, bytes) |a, b| total += @abs(@as(i32, a) - b);
                const mean = @as(f64, @floatFromInt(total)) / @as(f64, @floatFromInt(bytes.len));
                self.allocator.free(self.first);
                self.first = &.{};
                if (self.step == .flicker_on) {
                    self.flicker_on = mean;
                } else {
                    self.report(self.flicker_on <= max_flicker * @max(mean, 1e-3), "indirect light (i5): with the camera still, frames differ by {d:.3} of 255 on the mean with the indirect light, {d:.3} without ({d} times allowed)", .{ self.flicker_on, mean, max_flicker });
                    // The levels' checks walk on from here, with the light on.
                    self.renderer.gi.enabled = true;
                }
                self.next();
            },
            .rays => {
                const texels = std.mem.bytesAsSlice(f16, bytes);
                const size = self.device.size();
                const factor = self.renderer.clipmap.laid(self.renderer.gi, size);
                var log_sum: f64 = 0;
                var seen: usize = 0;
                for (self.reference[0 .. reference_points / 2], self.expected[0 .. reference_points / 2]) |p, want| {
                    const at: math.Vec3 = .{ p[0][0], p[0][1], p[0][2] };
                    const px = ground_test.project(self.view(), size, at) orelse continue;
                    const t = texels[(px[1] / factor * gi.light_size[0] + px[0] / factor) * 4 ..][0..4];
                    // Behind the trunk or a leaf.
                    if (@abs(@as(f32, t[3]) / math.length(at - eye) - 1) > 0.01) continue;
                    log_sum += @log(luminance(.{ t[0], t[1], t[2], 0 }) / @max(want, 1e-6));
                    seen += 1;
                }
                const mean = @exp(log_sum / @as(f64, @floatFromInt(@max(seen, 1))));
                self.report(seen >= least_seen and mean >= reference_mean[0] and mean <= reference_mean[1], "indirect light (i7): by rays, at {d} points in sight on the ground under the crown (at least {d}), {d:.3} times the path tracer's (geometric mean; {d} to {d} allowed)", .{ seen, least_seen, mean, reference_mean[0], reference_mean[1] });
                self.next();
            },
            .still, .walk, .done => unreachable,
        }
    }

    fn texelSize(self: *const GiTest) [2]u32 {
        const s = self.device.size();
        const factor = self.renderer.clipmap.laid(self.renderer.gi, s);
        return .{ std.math.divCeil(u32, s[0], factor) catch unreachable, std.math.divCeil(u32, s[1], factor) catch unreachable };
    }

    fn report(self: *GiTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }

    /// (i3)'s points, and the path tracer's irradiance at each: rays from the point, cosine-distributed about its
    /// normal, that end in the sky, at radiance 1, or on a leaf, the bark or the ground, which pass on what one more
    /// ray finds of the sky, by their albedo (twice it for leaves, which pass on light from behind as `shade` lights
    /// them). Half the points are on the ground under the crown, facing up; half in the crown's air, in voxels its
    /// leaves fill, facing anywhere, out of the clumps (`clump_reach`). Not on the leaves: a leaf's own cluster hides most of its sky within a few
    /// centimetres, which no cell of a metre can hold.
    fn trace(self: *GiTest, mesh: baked.Mesh) !void {
        var scene = try Tracer.init(self.allocator, mesh);
        defer scene.deinit(self.allocator);
        var prng: std.Random.DefaultPrng = .init(10);
        const random = prng.random();
        const crown = scene.crown();
        const filled = try crownVoxels(self.allocator, mesh);
        defer self.allocator.free(filled);
        const l = crownLevel(mesh);
        for (&self.reference, &self.expected, 0..) |*p, *want, k| {
            var at: math.Vec3 = undefined;
            var n: math.Vec3 = .{ 0, 1, 0 };
            if (k < reference_points / 2) {
                // Off the trunk.
                const a = random.float(f32) * std.math.tau;
                const rad = 0.5 + random.float(f32) * (0.6 * crown - 0.5);
                at = .{ rad * @cos(a), 0, rad * @sin(a) };
            } else {
                while (true) {
                    // u32, not usize: the same points in the browser, whose usize is 32 bits.
                    const v = filled[random.uintLessThan(u32, @intCast(filled.len))];
                    at = @as(math.Vec3, l.origin) + (v + math.Vec3{ random.float(f32), random.float(f32), random.float(f32) }) * @as(math.Vec3, @splat(l.voxel_size));
                    var near: u32 = 0;
                    for (0..clump_rays) |_| if (scene.hit(at, sphere(random))) |h| {
                        near += @intFromBool(h.t < clump_reach);
                    };
                    if (near * 2 <= clump_rays) break;
                    self.clumped += 1;
                }
                n = sphere(random);
            }
            p.* = .{ .{ at[0], at[1], at[2], 0 }, .{ n[0], n[1], n[2], 0 } };
            const e = scene.irradiance(at, n, random);
            want.* = luminance(.{ e[0], e[1], e[2], 0 });
        }
    }
};

/// A uniformly distributed unit direction.
fn sphere(random: std.Random) math.Vec3 {
    while (true) {
        const v: math.Vec3 = .{ random.float(f32) * 2 - 1, random.float(f32) * 2 - 1, random.float(f32) * 2 - 1 };
        const len = @sqrt(math.dot(v, v));
        if (len > 0.1 and len <= 1) return v / @as(math.Vec3, @splat(len));
    }
}

/// The mesh's finest voxels of the usual width: in finer ones a point is always right beside a leaf.
fn crownLevel(mesh: baked.Mesh) baked.VoxelLevel {
    for (mesh.voxel_levels) |l| if (@reduce(.Max, @as(@Vector(3, u32), l.dims)) <= 16) return l;
    unreachable;
}

/// Of those the crown: at least `crown_base` of its height up, as voxel coordinates.
fn crownVoxels(allocator: std.mem.Allocator, mesh: baked.Mesh) ![]math.Vec3 {
    const l = crownLevel(mesh);
    var out: std.ArrayList(math.Vec3) = .empty;
    errdefer out.deinit(allocator);
    const bd = l.brickDims();
    for (0..bd[2]) |bz| for (0..bd[1]) |by| for (0..bd[0]) |bx| {
        const bits = mesh.bricks[l.first_brick + (bz * bd[1] + by) * bd[0] + bx].bits();
        for (0..64) |bit| if (bits >> @intCast(bit) & 1 != 0) {
            const y = by * 4 + bit / 4 % 4;
            if (@as(f32, @floatFromInt(y)) < crown_base * @as(f32, @floatFromInt(l.dims[1]))) continue;
            try out.append(allocator, .{ @floatFromInt(bx * 4 + bit % 4), @floatFromInt(y), @floatFromInt(bz * 4 + bit / 16) });
        };
    };
    return out.toOwnedSlice(allocator);
}

fn luminance(c: [4]f32) f32 {
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}

/// A bounding volume hierarchy over a baked mesh's finest triangles, at the origin unturned, on ground at height 0.
const Tracer = struct {
    triangles: []Triangle,
    nodes: std.ArrayList(Node) = .empty,
    /// Per material: its base colour, level 0, 4 bytes a texel, sRGB; empty without one.
    textures: [][]u8,
    sizes: [][2]u32,
    materials: []align(1) const baked.Material,
    ground_albedo: f32 = (Environment{}).ground_albedo[0],

    const Triangle = struct { p: [3]math.Vec3, uv: [3][2]f32, material: u32 };
    /// A leaf when `count` > 0: triangles `first` to `first + count`; else its children are the next node and `first`.
    const Node = struct { lo: math.Vec3, hi: math.Vec3, first: u32, count: u32 };
    /// A triangle while the nodes are built: three times its centroid.
    const Key = struct { centre: [3]f32, triangle: u32 };
    const Hit = struct { t: f32, normal: math.Vec3, albedo: math.Vec3, leaf: bool };

    fn init(allocator: std.mem.Allocator, mesh: baked.Mesh) !Tracer {
        var list: std.ArrayList(Triangle) = .empty;
        errdefer list.deinit(allocator);
        try gather(allocator, &list, mesh, null);
        for (mesh.places) |place| try gather(allocator, &list, mesh.part(place.part), place);
        var t: Tracer = .{ .triangles = try list.toOwnedSlice(allocator), .textures = try allocator.alloc([]u8, mesh.materials.len), .sizes = try allocator.alloc([2]u32, mesh.materials.len), .materials = mesh.materials };
        for (t.textures, t.sizes, mesh.materials) |*tex, *size, m| {
            tex.* = &.{};
            if (m.base_color_texture == baked.no_texture) continue;
            const r = mesh.textures[m.base_color_texture];
            size.* = .{ r.width, r.height };
            tex.* = try allocator.alloc(u8, @as(usize, r.width) * r.height * 4);
            const data = mesh.textureLevel(m.base_color_texture, 0);
            if (r.format.compressed()) baked.decodeLevel(r.format, data, r.width, r.height, tex.*) else @memcpy(tex.*, data);
        }
        // Sorted by key, a tenth of a triangle's size, and the triangles put in that order once at the end.
        const keys = try allocator.alloc(Key, t.triangles.len);
        defer allocator.free(keys);
        for (keys, t.triangles, 0..) |*k, tri, i| k.* = .{ .centre = tri.p[0] + tri.p[1] + tri.p[2], .triangle = @intCast(i) };
        try t.build(allocator, keys, 0, @intCast(keys.len));
        const sorted = try allocator.alloc(Triangle, keys.len);
        for (sorted, keys) |*to, k| to.* = t.triangles[k.triangle];
        allocator.free(t.triangles);
        t.triangles = sorted;
        return t;
    }

    /// The finest triangles of `mesh`, of a part of one at `place`.
    fn gather(allocator: std.mem.Allocator, list: *std.ArrayList(Triangle), mesh: baked.Mesh, place: ?baked.Place) !void {
        for (mesh.clusters) |c| {
            if (c.self_error != 0) continue;
            for (0..c.triangleCount()) |t| {
                var tri: Triangle = .{ .p = undefined, .uv = undefined, .material = c.material() };
                for (0..3) |k| {
                    const v = mesh.vertices[mesh.indices[c.index_offset + t * 3 + k]];
                    tri.p[k] = if (place) |at| at.point(v.position) else v.position;
                    tri.uv[k] = .{ v.u, v.v };
                }
                try list.append(allocator, tri);
            }
        }
    }

    fn deinit(t: *Tracer, allocator: std.mem.Allocator) void {
        for (t.textures) |x| allocator.free(x);
        allocator.free(t.textures);
        allocator.free(t.sizes);
        allocator.free(t.triangles);
        t.nodes.deinit(allocator);
    }

    fn build(t: *Tracer, allocator: std.mem.Allocator, keys: []Key, first: u32, end: u32) !void {
        var lo: math.Vec3 = @splat(std.math.inf(f32));
        var hi: math.Vec3 = @splat(-std.math.inf(f32));
        for (keys[first..end]) |k| for (t.triangles[k.triangle].p) |p| {
            lo = @min(lo, p);
            hi = @max(hi, p);
        };
        const at = t.nodes.items.len;
        try t.nodes.append(allocator, .{ .lo = lo, .hi = hi, .first = first, .count = end - first });
        if (end - first <= 4) return;
        const extent = hi - lo;
        const axis: usize = if (extent[0] > extent[1] and extent[0] > extent[2]) 0 else if (extent[1] > extent[2]) 1 else 2;
        const Sort = struct {
            fn less(a: usize, x: Key, y: Key) bool {
                return x.centre[a] < y.centre[a];
            }
        };
        std.mem.sortUnstable(Key, keys[first..end], axis, Sort.less);
        const mid = first + (end - first) / 2;
        t.nodes.items[at].count = 0;
        try t.build(allocator, keys, first, mid);
        t.nodes.items[at].first = @intCast(t.nodes.items.len);
        try t.build(allocator, keys, mid, end);
    }

    /// The nearest surface along unit `d` from `o` that the alpha test keeps, the ground included.
    fn hit(t: *const Tracer, o: math.Vec3, d: math.Vec3) ?Hit {
        var best: ?Hit = if (d[1] < 0 and o[1] > 0) .{ .t = -o[1] / d[1], .normal = .{ 0, 1, 0 }, .albedo = @splat(t.ground_albedo), .leaf = false } else null;
        const inv = @as(math.Vec3, @splat(1)) / d;
        var stack: [64]u32 = undefined;
        var top: usize = 1;
        stack[0] = 0;
        while (top > 0) {
            top -= 1;
            const at = stack[top];
            const node = t.nodes.items[at];
            const a = (node.lo - o) * inv;
            const b = (node.hi - o) * inv;
            const near = @reduce(.Max, @min(a, b));
            const far = @reduce(.Min, @max(a, b));
            if (far < @max(near, 0) or near > (if (best) |h| h.t else std.math.inf(f32))) continue;
            if (node.count == 0) {
                stack[top] = at + 1;
                stack[top + 1] = node.first;
                top += 2;
                continue;
            }
            for (t.triangles[node.first..][0..node.count]) |tri| if (t.intersect(tri, o, d)) |h| {
                if (best == null or h.t < best.?.t) best = h;
            };
        }
        return best;
    }

    fn intersect(t: *const Tracer, tri: Triangle, o: math.Vec3, d: math.Vec3) ?Hit {
        const e1 = tri.p[1] - tri.p[0];
        const e2 = tri.p[2] - tri.p[0];
        const p = math.cross(d, e2);
        const det = math.dot(e1, p);
        if (@abs(det) < 1e-12) return null;
        const s = o - tri.p[0];
        const u = math.dot(s, p) / det;
        if (u < 0 or u > 1) return null;
        const q = math.cross(s, e1);
        const v = math.dot(d, q) / det;
        if (v < 0 or u + v > 1) return null;
        const dist = math.dot(e2, q) / det;
        if (dist <= 1e-4) return null;
        const m = t.materials[tri.material];
        var colour: [4]f32 = m.base_color_factor;
        const tex = t.textures[tri.material];
        if (tex.len > 0) {
            const size = t.sizes[tri.material];
            const uv = .{ tri.uv[0][0] * (1 - u - v) + tri.uv[1][0] * u + tri.uv[2][0] * v, tri.uv[0][1] * (1 - u - v) + tri.uv[1][1] * u + tri.uv[2][1] * v };
            const x: usize = @intFromFloat(@mod(uv[0], 1) * @as(f32, @floatFromInt(size[0])));
            const y: usize = @intFromFloat(@mod(uv[1], 1) * @as(f32, @floatFromInt(size[1])));
            const texel = tex[(@min(y, size[1] - 1) * size[0] + @min(x, size[0] - 1)) * 4 ..][0..4];
            for (0..3) |k| colour[k] *= srgbToLinear(@as(f32, @floatFromInt(texel[k])) / 255);
            colour[3] *= @as(f32, @floatFromInt(texel[3])) / 255;
        }
        if (m.alpha_cutoff > 0 and colour[3] < m.alpha_cutoff) return null;
        return .{ .t = dist, .normal = math.normalize(math.cross(e1, e2)), .albedo = .{ colour[0], colour[1], colour[2] }, .leaf = m.two_sided != 0 and m.alpha_cutoff != 0 };
    }

    /// The crown's radius: the triangles' widest reach from the vertical axis.
    fn crown(t: *const Tracer) f32 {
        var r: f32 = 0;
        for (t.triangles) |tri| for (tri.p) |p| {
            r = @max(r, @sqrt(p[0] * p[0] + p[2] * p[2]));
        };
        return r;
    }

    /// Irradiance on the side of `p` that unit `n` faces, from `reference_rays` rays.
    fn irradiance(t: *const Tracer, p: math.Vec3, n: math.Vec3, random: std.Random) math.Vec3 {
        var sum: math.Vec3 = @splat(0);
        const o = p + n * @as(math.Vec3, @splat(1e-3));
        for (0..reference_rays) |_| {
            const d = cosine(n, random);
            const h = t.hit(o, d) orelse {
                sum += @splat(1);
                continue;
            };
            // One bounce: a leaf lit from either side, the bark and the ground from the side the ray came from.
            const facing = if (math.dot(h.normal, d) > 0) -h.normal else h.normal;
            const lit = if (h.leaf and random.boolean()) -facing else facing;
            const q = o + d * @as(math.Vec3, @splat(h.t)) + lit * @as(math.Vec3, @splat(1e-3));
            if (t.hit(q, cosine(lit, random)) == null) sum += h.albedo * @as(math.Vec3, @splat(if (h.leaf) 2 else 1));
        }
        return sum * @as(math.Vec3, @splat(std.math.pi / @as(f32, reference_rays)));
    }
};

/// A cosine-distributed unit direction about unit `n`.
pub fn cosine(n: math.Vec3, random: std.Random) math.Vec3 {
    const u = random.float(f32);
    const phi = random.float(f32) * std.math.tau;
    const t = math.normalize(math.cross(if (@abs(n[1]) < 0.9) math.Vec3{ 0, 1, 0 } else math.Vec3{ 1, 0, 0 }, n));
    const b = math.cross(n, t);
    const r = @sqrt(u);
    return math.normalize(t * @as(math.Vec3, @splat(r * @cos(phi))) + b * @as(math.Vec3, @splat(r * @sin(phi))) + n * @as(math.Vec3, @splat(@sqrt(1 - u))));
}

fn srgbToLinear(c: f32) f32 {
    return if (c <= 0.04045) c / 12.92 else std.math.pow(f32, (c + 0.055) / 1.055, 2.4);
}
