const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("math");
const lod = @import("lod.zig");
const shared = @import("shared.zig");
const render = @import("realistic.zig");
const View = @import("view.zig").View;
const files = @import("files.zig");
const Environment = @import("environment.zig").Environment;

const distance_steps = 10;
const first_distance = 12;
const sizes = [_]f32{ 16, 32, 48, 64 };
const max_cover = 0.5;
const few = 64;
const throws = 8;
const spacing = 1000;
const band_dither = 8;

const suns = [_]struct { name: []const u8, hours: f32, turn: f32 }{
    .{ .name = "noon, side light", .hours = 12, .turn = std.math.pi / 2.0 },
    .{ .name = "low sun 30 degrees off ahead", .hours = 6.6, .turn = 150 * std.math.rad_per_deg },
    .{ .name = "low sun behind the camera", .hours = 6.6, .turn = 0 },
};

pub const FarTest = struct {
    pub const frame_allowance = files.names.len * suns.len * (sizes.len * 8 + throws - 1) * 3;

    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    meshes: []baked.Mesh,
    blobs: [][]const u8,
    instances: []shared.Instance,
    step: Step = .data,
    index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    images: [4][]u8 = .{ &.{}, &.{}, &.{}, &.{} },
    light: [2][]f32 = .{ &.{}, &.{} },
    reference: []u8 = &.{},
    covered: []bool = &.{},
    covered_light: f64 = 0,
    window: usize = 0,
    thrown: u32 = 0,
    thrown_covered: f64 = 0,
    linear: [256]f32,

    const Step = enum { data, distance, band, background, mesh, mesh_light, voxels, voxels_light, zoomed_background, reference, throws, reference_light, done };

    pub fn init(allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device) !?FarTest {
        if (files.names.len == 0) return null;
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.steps.smoothing.on = false;
        r.steps.bounce.settings.enabled = false;
        const blobs = try allocator.alloc([]const u8, files.names.len);
        errdefer allocator.free(blobs);
        const meshes = try allocator.alloc(baked.Mesh, files.names.len);
        errdefer allocator.free(meshes);
        const instances = try allocator.alloc(shared.Instance, files.names.len);
        errdefer allocator.free(instances);
        const order = try allocator.alloc(usize, files.names.len);
        defer allocator.free(order);
        for (files.names, blobs, meshes, order, 0..) |name, *blob, *m, *o, k| {
            blob.* = try files.load(io, allocator, name);
            m.* = baked.read(blob.*) catch unreachable;
            o.* = k;
        }
        std.mem.sortUnstable(usize, order, @as([]const baked.Mesh, meshes), struct {
            fn less(all: []const baked.Mesh, a: usize, b: usize) bool {
                return all[a].bounds[3] < all[b].bounds[3];
            }
        }.less);
        for (order, 0..) |k, n| instances[k] = .{ .position = .{ 0, @floatFromInt(n * spacing), 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } };
        for (meshes, instances) |m, *inst| {
            const id = try r.steps.solids.addBakedMesh(allocator, m);
            try r.addInstances(allocator, id, inst[0..1]);
        }
        r.steps.solids.culling = .{ .instances = false, .clusters = false };
        var linear: [256]f32 = undefined;
        for (&linear, 0..) |*l, c| l.* = srgbToLinear(@intCast(c));
        return .{ .linear = linear, .allocator = allocator, .device = device, .renderer = r, .meshes = meshes, .blobs = blobs, .instances = instances };
    }

    pub fn deinit(self: *FarTest) void {
        for (self.images) |i| self.allocator.free(i);
        for (self.light) |l| self.allocator.free(l);
        self.allocator.free(self.reference);
        self.allocator.free(self.covered);
        for (self.blobs) |b| files.free(self.allocator, b);
        self.allocator.free(self.blobs);
        self.allocator.free(self.meshes);
        self.allocator.free(self.instances);
        self.renderer.deinit(self.allocator);
    }

    pub fn frame(self: *FarTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) if (d.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        if (self.step == .done) return !self.failed;
        if (self.pending) return null;
        self.pending = true;
        const r = &self.renderer;
        r.steps.solids.far = switch (self.step) {
            .data, .distance, .band => .{},
            .voxels, .voxels_light => .{ .switch_px = 2 * self.pixels(), .band = 0 },
            .throws => .{ .switch_px = 2 * self.pixels(), .band = 0, .throw = self.thrown + 1 },
            else => .{ .switch_px = 0 },
        };
        r.steps.solids.capacity = if (self.step == .background or self.step == .zoomed_background) 0 else shared.pair_capacity;
        try r.render(self.allocator, &f, self.view(), self.environment());
        switch (self.step) {
            .data => {
                const positions: u64 = r.steps.solids.stream.?.far_positions;
                f.readBuffer(r.steps.solids.stream.?.voxels, 0, positions * 16 + (positions - shared.far_records) * 4);
            },
            .distance => f.readBuffer(r.steps.solids.stream.?.args, 0, @sizeOf(shared.Counts)),
            .band => f.readTexture(r.steps.solids.targets.?.ids),
            .mesh_light, .voxels_light, .reference_light => f.readTexture(r.steps.solids.targets.?.scene),
            else => f.readPixels(),
        }
        return null;
    }

    fn environment(self: *const FarTest) Environment {
        if (self.step == .data or self.step == .distance or self.step == .band) return .{};
        var e: Environment = .{ .time_of_day = suns[self.index % suns.len].hours };
        e.exposure = e.meteredExposure();
        return e;
    }

    fn kind(self: *const FarTest) usize {
        return if (self.step == .data or self.step == .distance or self.step == .band) 0 else self.index / suns.len / sizes.len;
    }

    fn pixels(self: *const FarTest) f32 {
        return sizes[self.index / suns.len % sizes.len];
    }

    fn supersample(self: *const FarTest) usize {
        const s = self.device.size();
        return std.math.clamp(@min(s[0], s[1]) / self.window, 1, 8);
    }

    fn centreOf(self: *const FarTest, k: usize) math.Vec3 {
        return @as(math.Vec3, self.instances[k].position) + @as(math.Vec3, self.meshes[k].bounds[0..3].*);
    }

    fn sizeOf(self: *const FarTest, k: usize) f32 {
        const l = self.meshes[k].voxel_levels[0];
        return l.voxel_size * @as(f32, @floatFromInt(@max(l.dims[0], l.dims[1], l.dims[2])));
    }

    fn view(self: *const FarTest) View {
        const size = self.device.size();
        const k = self.kind();
        const c = self.centreOf(k);
        const native: View = .init(size, c + math.Vec3{ 0, 0, 1 }, c, std.math.pi / 3.0, 0.1);
        const proj = native.lod.proj_px;
        const dist: f32 = switch (self.step) {
            .data, .distance => first_distance * std.math.pow(f32, 2, @floatFromInt(self.index)),
            .band => band: {
                const far = self.renderer.steps.solids.farOf(0);
                const switch_d = self.sizeOf(0) * proj / far.switch_px;
                break :band switch_d + far.band * (band_dither - 1 + 0.5) / 15;
            },
            else => self.sizeOf(k) * proj / self.pixels(),
        };
        const sun = self.environment().sunDirection();
        const turn = if (self.step == .data or self.step == .distance or self.step == .band) 0 else suns[self.index % suns.len].turn;
        const azimuth = std.math.atan2(sun[2], sun[0]) + turn;
        const dir: math.Vec3 = .{ @cos(azimuth), 0, @sin(azimuth) };
        const zoomed = self.step == .zoomed_background or self.step == .reference or self.step == .reference_light;
        const fov: f32 = if (zoomed) 2 * std.math.atan(@tan(std.math.pi / 6.0) / @as(f32, @floatFromInt(self.supersample()))) else std.math.pi / 3.0;
        var v: View = .init(size, c + dir * @as(math.Vec3, @splat(dist)), c, fov, 0.1);
        if (self.step == .reference or self.step == .reference_light) v.lod.threshold_px = 0.02;
        return v;
    }

    fn check(self: *FarTest, bytes: []const u8) !void {
        switch (self.step) {
            .data => {
                self.checkData(bytes);
                self.step = .distance;
            },
            .distance => {
                self.checkDistance(std.mem.bytesToValue(shared.Counts, bytes));
                self.index += 1;
                if (self.index == distance_steps) self.step = .band;
            },
            .band => {
                self.checkBand(std.mem.bytesAsSlice(u32, bytes));
                self.step = .background;
                self.index = 0;
            },
            .background, .mesh, .voxels => {
                const at: usize = switch (self.step) {
                    .background => 0,
                    .mesh => 1,
                    else => 2,
                };
                const k = self.kind();
                const r_px = self.meshes[k].bounds[3] * self.pixels() / self.sizeOf(k);
                self.window = 2 * (@as(usize, @intFromFloat(@ceil(r_px))) + 4);
                self.allocator.free(self.images[at]);
                self.images[at] = try self.crop(bytes, 1, self.window);
                self.step = @fromBackingInt(@intCast(@backingInt(self.step) + 1));
            },
            .mesh_light, .voxels_light => {
                const at = @intFromBool(self.step == .voxels_light);
                self.allocator.free(self.light[at]);
                self.light[at] = try self.sceneLight(bytes, self.window);
                self.step = @fromBackingInt(@intCast(@backingInt(self.step) + 1));
            },
            .zoomed_background => {
                self.allocator.free(self.images[3]);
                self.images[3] = try self.crop(bytes, 1, self.window * self.supersample());
                self.step = .reference;
            },
            .reference => {
                self.allocator.free(self.reference);
                self.reference = try self.crop(bytes, self.supersample(), self.window);
                self.allocator.free(self.covered);
                self.covered = &.{};
                self.covered, self.covered_light = try self.coveredSamples(bytes);
                const samples = self.supersample() * self.supersample();
                self.step = if (self.pixels() == 32 and std.mem.countScalar(bool, self.covered, true) < few * samples) .throws else .reference_light;
            },
            .throws => {
                const image = try self.crop(bytes, 1, self.window);
                defer self.allocator.free(image);
                for (0..self.window * self.window) |p| self.thrown_covered += @floatFromInt(@intFromBool(self.covers(image, p)));
                self.thrown += 1;
                if (self.thrown == throws - 1) self.step = .reference_light;
            },
            .reference_light => {
                const light = try self.sceneLight(bytes, self.window * self.supersample());
                defer self.allocator.free(light);
                self.measure(light);
                self.thrown = 0;
                self.thrown_covered = 0;
                self.index += 1;
                self.step = if (self.index == self.meshes.len * sizes.len * suns.len) .done else .background;
            },
            .done => unreachable,
        }
    }

    fn checkData(self: *FarTest, bytes: []const u8) void {
        const positions = self.renderer.steps.solids.stream.?.far_positions * 16;
        var level: usize = 0;
        var checked: usize = 0;
        var wrong: usize = 0;
        const count = self.renderer.steps.solids.stream.?.far_positions - shared.far_records;
        if (bytes.len != @as(usize, positions) + @as(usize, count) * 4) return self.report(false, "far field: wrong readback size {d}", .{bytes.len});
        for (self.meshes, 0..) |m, i| {
            if (!self.renderer.steps.solids.hasFarLevels(i)) continue;
            for (m.voxel_levels) |l| {
                if (level >= self.renderer.steps.solids.stream.?.far_level_count) return self.report(false, "far field: missing level {d}", .{level});
                const far = std.mem.bytesToValue(shared.FarLevel, bytes[level * @sizeOf(shared.FarLevel) ..][0..@sizeOf(shared.FarLevel)]);
                level += 1;
                const b = l.brickDims();
                for (0..l.dims[2]) |z| for (0..l.dims[1]) |y| for (0..l.dims[0]) |x| {
                    const brick = m.bricks[l.first_brick + (z / 4 * b[1] + y / 4) * b[0] + x / 4];
                    const bit: u6 = @intCast(x % 4 + y % 4 * 4 + z % 4 * 16);
                    const mask = brick.bits();
                    if (mask >> bit & 1 == 0) continue;
                    const record = brick.base + @popCount(mask & ((@as(u64, 1) << bit) - 1));
                    const at = @as(usize, far.first) + (record - l.first_voxel);
                    if (at >= count) return self.report(false, "far field: record {d} outside the {d} packed records", .{ at, count });
                    checked += 1;
                    const position = std.mem.readInt(u32, bytes[positions + at * 4 ..][0..4], .little);
                    const same = std.mem.eql(u8, bytes[(shared.far_records + at) * 16 ..][0..16], std.mem.asBytes(&m.voxels[record]));
                    wrong += @intFromBool(!same or position != x | y << 10 | z << 20);
                };
            }
        }
        self.report(checked == count and level == self.renderer.steps.solids.stream.?.far_level_count and checked > 0 and wrong == 0, "far field: voxel records and positions on the GPU against a walk of every level's bricks: {d} voxels, {d} wrong", .{ checked, wrong });
    }

    fn checkDistance(self: *FarTest, counts: shared.Counts) void {
        const r = &self.renderer;
        const v = self.view();
        var want: [shared.far_slots]u32 = @splat(0);
        var want_pairs: u32 = 0;
        var base: u32 = 0;
        for (r.steps.solids.baked.items[0..self.meshes.len], self.instances, 0..) |m, inst, k| {
            const far = r.steps.solids.farOf(k);
            want_pairs += lod.countPairs(v.lod, m, far, r.steps.solids.bounds.items[k], &.{inst});
            const f = lod.farClass(v.lod, m, far, inst);
            if (f.voxels and @import("cull.zig").visible(v.lod.planes, m.bounds, inst)) want[2 * (base + f.level) + @intFromBool(f.dither != 0)] += 1;
            if (far.switch_px > 0) base += @intCast(m.voxel_levels.len);
        }
        var got: [shared.far_slots]u32 = undefined;
        for (&got, counts.far[0..shared.far_slots], counts.far[shared.far_slots..]) |*g, a, b| g.* = a.draw.instance_count + b.draw.instance_count;
        var pairs: u32 = 0;
        for (counts.lists) |a| pairs += a.pairs;
        const level = for (got, 0..) |g, s| {
            if (g > 0) break @as(?usize, s);
        } else null;
        self.report(std.mem.eql(u32, &got, &want) and pairs == want_pairs, "far field, lone instance at {d} m: voxel draw {?d} (level {?d}, {s}), {d} pairs; CPU the same draws: {}, {d} pairs", .{
            first_distance * std.math.pow(f32, 2, @floatFromInt(self.index)), level, if (level) |s| s / 2 else null, if (level) |s| if (s % 2 == 1) "in the band" else "past it" else "none", pairs, std.mem.eql(u32, &got, &want), want_pairs,
        });
    }

    fn checkBand(self: *FarTest, ids: []align(1) const u32) void {
        const width = self.device.size()[0];
        const bayer = [16]u32{ 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
        var clusters: usize = 0;
        var voxels: usize = 0;
        var wrong: usize = 0;
        for (ids, 0..) |id, p| {
            if (id == shared.no_id or id == shared.terrain_id) continue;
            const b = bayer[(p / width % 4) * 4 + p % width % 4];
            if (id >= shared.voxel_base) {
                voxels += 1;
                wrong += @intFromBool(b >= band_dither);
            } else {
                clusters += 1;
                wrong += @intFromBool(b < band_dither);
            }
        }
        self.report(clusters > 0 and voxels > 0 and wrong == 0, "far field, band at dither {d} of 16: {d} pixels from clusters, {d} from voxels, {d} on the other's side of the dither", .{ band_dither, clusters, voxels, wrong });
    }

    fn crop(self: *FarTest, bytes: []const u8, scale: usize, n: usize) ![]u8 {
        const size = self.device.size();
        const out = try self.allocator.alloc(u8, n * n * 3);
        const bgra = self.device.colorFormat() == .bgra8_unorm;
        for (0..n) |y| for (0..n) |x| {
            var sum: [3]f32 = @splat(0);
            for (0..scale) |j| for (0..scale) |i| {
                const px = size[0] / 2 - n / 2 * scale + x * scale + i;
                const py = size[1] / 2 - n / 2 * scale + y * scale + j;
                const p = bytes[(py * size[0] + px) * 4 ..][0..4];
                const rgb: [3]u8 = if (bgra) .{ p[2], p[1], p[0] } else p[0..3].*;
                if (scale == 1) out[(y * n + x) * 3 ..][0..3].* = rgb else for (0..3) |c| sum[c] += self.linear[rgb[c]];
            };
            if (scale == 1) continue;
            for (0..3) |c| out[(y * n + x) * 3 + c] = linearToSrgb(sum[c] / @as(f32, @floatFromInt(scale * scale)));
        };
        return out;
    }

    fn coveredSamples(self: *FarTest, bytes: []const u8) !struct { []bool, f64 } {
        const n = self.window * self.supersample();
        const rgb = try self.crop(bytes, 1, n);
        defer self.allocator.free(rgb);
        const out = try self.allocator.alloc(bool, n * n);
        var light: f64 = 0;
        var count: usize = 0;
        for (out, 0..) |*c, p| {
            var most: u8 = 0;
            for (rgb[p * 3 ..][0..3], self.images[3][p * 3 ..][0..3]) |a, b| most = @max(most, @max(a, b) - @min(a, b));
            c.* = most >= 2;
            if (c.*) light += luminance(&self.linear, rgb[p * 3 ..][0..3].*);
            count += @intFromBool(c.*);
        }
        return .{ out, light / @as(f64, @floatFromInt(@max(count, 1))) };
    }

    fn covers(self: *const FarTest, image: []const u8, p: usize) bool {
        var most: u8 = 0;
        for (image[p * 3 ..][0..3], self.images[0][p * 3 ..][0..3]) |x, y| most = @max(most, @max(x, y) - @min(x, y));
        return most >= 2;
    }

    fn sceneLight(self: *FarTest, bytes: []const u8, n: usize) ![]f32 {
        const size = self.device.size();
        const out = try self.allocator.alloc(f32, n * n);
        for (0..n) |y| for (0..n) |x| {
            const at = ((size[1] / 2 - n / 2 + y) * size[0] + size[0] / 2 - n / 2 + x) * 8;
            var c: [3]f32 = undefined;
            for (&c, 0..) |*v, i| v.* = @floatCast(std.mem.bytesToValue(f16, bytes[at + i * 2 ..][0..2]));
            out[y * n + x] = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
        };
        return out;
    }

    fn measure(self: *FarTest, reference_light: []const f32) void {
        if (!self.renderer.steps.solids.hasFarLevels(self.kind())) {
            self.report(std.mem.eql(u8, self.images[1], self.images[2]), "far field: {s} stays on clusters when the level table is full at {d} pixels", .{ files.names[self.kind()], self.pixels() });
            return;
        }
        const n = self.window;
        const a = self.allocator;
        const blurred = [_]?[]f32{ blur(a, self.images[1], n), blur(a, self.images[2], n), blur(a, self.reference, n) };
        defer for (blurred) |b| if (b) |x| a.free(x);
        if (blurred[0] == null or blurred[1] == null or blurred[2] == null) return self.report(false, "far field measurement: out of memory", .{});
        var errors: [2]f32 = undefined;
        for (&errors, blurred[0..2]) |*e, b| {
            var sum: f64 = 0;
            for (b.?, blurred[2].?) |x, y| sum += (x - y) * (x - y);
            e.* = @floatCast(@sqrt(sum / @as(f64, @floatFromInt(b.?.len))));
        }
        var display: [3]f64 = .{ 0, 0, self.covered_light };
        var light: [3]f64 = @splat(0);
        var covered: [3]f64 = @splat(0);
        for (display[0..2], light[0..2], covered[0..2], self.images[1..3], self.light) |*d, *l, *c, img, scene| for (0..n * n) |p| {
            if (!self.covers(img, p)) continue;
            c.* += 1;
            d.* += luminance(&self.linear, img[p * 3 ..][0..3].*);
            l.* += scene[p];
        };
        for (display[0..2], light[0..2], covered[0..2]) |*d, *l, c| {
            d.* /= @max(c, 1);
            l.* /= @max(c, 1);
        }
        for (self.covered, reference_light) |c, l| if (c) {
            covered[2] += 1;
            light[2] += l;
        };
        light[2] /= @max(covered[2], 1);
        const ss = self.supersample();
        covered[2] /= @floatFromInt(ss * ss);
        const fmt = "far field, {s} at {d} pixels, {s}: blurred difference from {d}x{d} samples a pixel: mesh {d:.2}, voxels {d:.2} of 255; brightness of the voxels' {d} pixels against the mesh's {d}: {d:.1}%, against the samples': {d:.1}%; in the scene's light {d:.1}% and {d:.1}%; the samples cover {d:.0} pixels";
        const args = .{ files.names[self.kind()], self.pixels(), suns[self.index % suns.len].name, ss, ss, errors[0], errors[1], covered[1], covered[0], (display[1] / display[0] - 1) * 100, (display[1] / display[2] - 1) * 100, (light[1] / light[0] - 1) * 100, (light[1] / light[2] - 1) * 100, covered[2] };
        const drawn = (covered[1] + self.thrown_covered) / @as(f64, @floatFromInt(self.thrown + 1));
        const cover = drawn / @max(covered[2], 1) - 1;
        if (self.pixels() == 32) {
            self.report(covered[2] > 0 and @abs(cover) <= max_cover, fmt ++ "; cover {d:.1} over {d} throws, within {d:.0}%", args ++ .{ drawn, self.thrown + 1, max_cover * 100 });
        } else std.log.info(fmt, args);
    }

    fn report(self: *FarTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

fn blur(allocator: std.mem.Allocator, image: []const u8, n: usize) ?[]f32 {
    var weights: [9]f32 = undefined;
    var total: f32 = 0;
    for (&weights, 0..) |*w, i| {
        const x = @as(f32, @floatFromInt(i)) - 4;
        w.* = @exp(-x * x / (2 * 1.5 * 1.5));
        total += w.*;
    }
    const across = allocator.alloc(f32, n * n * 3) catch return null;
    defer allocator.free(across);
    const out = allocator.alloc(f32, n * n * 3) catch return null;
    for (0..n) |y| for (0..n) |x| for (0..3) |c| {
        var sum: f32 = 0;
        for (weights, 0..) |w, i| sum += w * @as(f32, @floatFromInt(image[(y * n + std.math.clamp(x + i, 4, n + 3) - 4) * 3 + c]));
        across[(y * n + x) * 3 + c] = sum / total;
    };
    for (0..n) |y| for (0..n) |x| for (0..3) |c| {
        var sum: f32 = 0;
        for (weights, 0..) |w, i| sum += w * across[((std.math.clamp(y + i, 4, n + 3) - 4) * n + x) * 3 + c];
        out[(y * n + x) * 3 + c] = sum / total;
    };
    return out;
}

fn srgbToLinear(c: u8) f32 {
    const x = @as(f32, @floatFromInt(c)) / 255;
    return if (x <= 0.04045) x / 12.92 else std.math.pow(f32, (x + 0.055) / 1.055, 2.4);
}

fn linearToSrgb(x: f32) u8 {
    const s = if (x <= 0.0031308) x * 12.92 else 1.055 * std.math.pow(f32, x, 1.0 / 2.4) - 0.055;
    return @intFromFloat(@round(std.math.clamp(s, 0, 1) * 255));
}

fn luminance(linear: *const [256]f32, rgb: [3]u8) f64 {
    return 0.2126 * linear[rgb[0]] + 0.7152 * linear[rgb[1]] + 0.0722 * linear[rgb[2]];
}
