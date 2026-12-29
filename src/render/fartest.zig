//! The self-test's checks of the far field (src/render/renderer.zig), after the occlusion checks on the forest, on
//! one instance of each of the game's baked meshes, from the smallest up, each 1000 m above the one before so no camera
//! sees two.
//!
//! (v0) The voxel records and their positions on the GPU are the ones a walk of each level's bricks finds, in
//! the place its far level says. (v1) As the camera backs away from the first, doubling its distance from 12 m, every voxel draw holds the
//! instances the CPU's rule (`lod.farClass`) gives it, and the pairs are the CPU reference's. (v2) In the band,
//! every pixel the clusters keep and every pixel the voxels keep is on its own side of the ordered dither. (v3) At
//! 32 pixels the voxel form covers within `max_cover` of the pixels the mesh does at up to 8 by 8 samples a pixel. Splats under
//! a pixel are kept by chance, by where the mesh's records happen to lie among the others': of a mesh that covers fewer than
//! `few` pixels the mean of `throws` counts.
//!
//! Then it measures each mesh with its voxel cube `sizes` pixels tall under three suns:
//! blurred as an eye would (Gaussian of 1.5 pixels), how far the mesh at one sample a pixel and the voxel form are
//! from the mesh at up to 8 by 8 samples, and the voxel form's brightness against the mesh's, each over its own
//! pixels. The plan's bar, at 32 pixels: no worse than the mesh by more than 0.5 of 255, and within 10% (20% at the
//! low sun ahead).

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const lod = @import("lod.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const files = @import("files.zig");
const Environment = @import("environment.zig").Environment;

const distance_steps = 10;
const first_distance = 12;
// Sample both sides of the switch.
const sizes = [_]f32{ 16, 32, 48, 64 };
const max_cover = 0.5;
const few = 64;
const throws = 8;
const spacing = 1000;
/// The dither of the band check: the middle of its step, so the CPU and GPU agree.
const band_dither = 8;

/// The three suns, by time of day, and the camera's place turned from the sun's azimuth.
const suns = [_]struct { name: []const u8, hours: f32, turn: f32 }{
    .{ .name = "noon, side light", .hours = 12, .turn = std.math.pi / 2.0 },
    .{ .name = "low sun 30 degrees off ahead", .hours = 6.6, .turn = 150 * std.math.rad_per_deg },
    .{ .name = "low sun behind the camera", .hours = 6.6, .turn = 0 },
};

pub const FarTest = struct {
    // Eight captures per measurement, with up to two frames in flight before readback.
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
    /// Of the current measurement: the background, the mesh at one sample and the voxels, each a window around
    /// the centre of `window` pixels a side, then the background at the reference's zoom, `window` times its
    /// samples a pixel a side; display-encoded 8-bit RGB.
    images: [4][]u8 = .{ &.{}, &.{}, &.{}, &.{} },
    /// The luminance of the mesh's and the voxels' scene-referred light, before exposure and the tone curve, over
    /// the same windows.
    light: [2][]f32 = .{ &.{}, &.{} },
    /// The reference's window filtered down, and which of its samples cover the mesh.
    reference: []u8 = &.{},
    covered: []bool = &.{},
    /// The mean display luminance of the covered samples.
    covered_light: f64 = 0,
    window: usize = 0,
    /// Throws of the voxels drawn past the first, and the pixels they covered in all.
    thrown: u32 = 0,
    thrown_covered: f64 = 0,
    /// `srgbToLinear` of every byte: the checks take it of tens of millions of samples.
    linear: [256]f32,

    const Step = enum { data, distance, band, background, mesh, mesh_light, voxels, voxels_light, zoomed_background, reference, throws, reference_light, done };

    /// Null when the game has no baked mesh.
    pub fn init(allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device) !?FarTest {
        if (files.names.len == 0) return null;
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        // Its lines compare single frames drawn at pixel centres.
        r.taa.on = false;
        r.gi.enabled = false;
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
            m.* = baked.read(blob.*) catch unreachable; // checked by `load`
            o.* = k;
        }
        std.mem.sortUnstable(usize, order, @as([]const baked.Mesh, meshes), struct {
            fn less(all: []const baked.Mesh, a: usize, b: usize) bool {
                return all[a].bounds[3] < all[b].bounds[3];
            }
        }.less);
        // The smallest lowest: 45 km up a float's step is wider than the voxels of a mesh a few centimetres wide.
        for (order, 0..) |k, n| instances[k] = .{ .position = .{ 0, @floatFromInt(n * spacing), 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } };
        for (meshes, instances) |m, *inst| {
            const id = try r.addBakedMesh(allocator, m);
            try r.addInstances(allocator, id, inst[0..1]);
        }
        r.culling = .{ .instances = false, .clusters = false };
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

    /// One frame. Null while checks remain, then whether all passed.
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
        r.far = switch (self.step) {
            .data, .distance, .band => .{},
            .voxels, .voxels_light => .{ .switch_px = 2 * self.pixels(), .band = 0 },
            .throws => .{ .switch_px = 2 * self.pixels(), .band = 0, .throw = self.thrown + 1 },
            else => .{ .switch_px = 0 },
        };
        r.capacity = if (self.step == .background or self.step == .zoomed_background) 0 else render.pair_capacity;
        try r.render(self.allocator, &f, self.view(), self.environment());
        switch (self.step) {
            .data => {
                // The position array follows only the records actually packed
                // on the device. The scene may contain more levels than fit.
                const positions: u64 = r.stream.?.far_positions;
                f.readBuffer(r.stream.?.voxels, 0, positions * 16 + (positions - shared.far_records) * 4);
            },
            .distance => f.readBuffer(r.stream.?.args, 0, @sizeOf(shared.Counts)),
            .band => f.readTexture(r.targets.?.ids),
            .mesh_light, .voxels_light, .reference_light => f.readTexture(r.targets.?.scene),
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

    /// The mesh of the current measurement, and its voxel cube's size on screen.
    fn kind(self: *const FarTest) usize {
        return if (self.step == .data or self.step == .distance or self.step == .band) 0 else self.index / suns.len / sizes.len;
    }

    fn pixels(self: *const FarTest) f32 {
        return sizes[self.index / suns.len % sizes.len];
    }

    /// The reference's samples a pixel along each axis, as many as fit the frame up to 8.
    fn supersample(self: *const FarTest) usize {
        const s = self.device.size();
        return std.math.clamp(@min(s[0], s[1]) / self.window, 1, 8);
    }

    fn centreOf(self: *const FarTest, k: usize) math.Vec3 {
        return @as(math.Vec3, self.instances[k].position) + @as(math.Vec3, self.meshes[k].bounds[0..3].*);
    }

    /// Side of the voxel cube of mesh `k`, the size its switch measures.
    fn sizeOf(self: *const FarTest, k: usize) f32 {
        const l = self.meshes[k].voxel_levels[0];
        return l.voxel_size * @as(f32, @floatFromInt(@max(l.dims[0], l.dims[1], l.dims[2])));
    }

    fn view(self: *const FarTest) render.View {
        const size = self.device.size();
        const k = self.kind();
        const c = self.centreOf(k);
        const native: render.View = .init(size, c + math.Vec3{ 0, 0, 1 }, c, std.math.pi / 3.0, 0.1);
        const proj = native.lod.proj_px;
        const dist: f32 = switch (self.step) {
            .data, .distance => first_distance * std.math.pow(f32, 2, @floatFromInt(self.index)),
            .band => band: {
                const far = self.renderer.farOf(0);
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
        var v: render.View = .init(size, c + dir * @as(math.Vec3, @splat(dist)), c, fov, 0.1);
        // The reference draws the finest clusters: coarser ones thin out a sparse crown such as a scanned oak's.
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

    /// (v0) Each voxel of each level, found from its brick's mask and base, has its record and position where its
    /// far level puts it.
    fn checkData(self: *FarTest, bytes: []const u8) void {
        const positions = self.renderer.stream.?.far_positions * 16;
        var level: usize = 0;
        var checked: usize = 0;
        var wrong: usize = 0;
        const count = self.renderer.stream.?.far_positions - shared.far_records;
        if (bytes.len != @as(usize, positions) + @as(usize, count) * 4) return self.report(false, "far field: wrong readback size {d}", .{bytes.len});
        for (self.meshes, 0..) |m, i| {
            if (!self.renderer.hasFarLevels(i)) continue;
            for (m.voxel_levels) |l| {
                if (level >= self.renderer.stream.?.far_level_count) return self.report(false, "far field: missing level {d}", .{level});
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
        self.report(checked == count and level == self.renderer.stream.?.far_level_count and checked > 0 and wrong == 0, "far field: voxel records and positions on the GPU against a walk of every level's bricks: {d} voxels, {d} wrong", .{ checked, wrong });
    }

    /// (v1) Every voxel draw's instances and the pairs against the CPU's.
    fn checkDistance(self: *FarTest, counts: shared.Counts) void {
        const r = &self.renderer;
        const v = self.view();
        var want: [shared.far_slots]u32 = @splat(0);
        var want_pairs: u32 = 0;
        var base: u32 = 0;
        for (r.baked.items[0..self.meshes.len], self.instances, 0..) |m, inst, k| {
            const far = r.farOf(k);
            want_pairs += lod.countPairs(v.lod, m, far, r.bounds.items[k], &.{inst});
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

    /// (v2) Cluster pixels where the dither is at or over the band's, voxel pixels under it.
    fn checkBand(self: *FarTest, ids: []align(1) const u32) void {
        const width = self.device.size()[0];
        const bayer = [16]u32{ 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
        var clusters: usize = 0;
        var voxels: usize = 0;
        var wrong: usize = 0;
        for (ids, 0..) |id, p| {
            if (id == render.no_id or id == render.terrain_id) continue;
            const b = bayer[(p / width % 4) * 4 + p % width % 4];
            if (id >= render.voxel_base) {
                voxels += 1;
                wrong += @intFromBool(b >= band_dither);
            } else {
                clusters += 1;
                wrong += @intFromBool(b < band_dither);
            }
        }
        self.report(clusters > 0 and voxels > 0 and wrong == 0, "far field, band at dither {d} of 16: {d} pixels from clusters, {d} from voxels, {d} on the other's side of the dither", .{ band_dither, clusters, voxels, wrong });
    }

    /// The window of `n` pixels a side around the centre of `bytes`, a frame `scale` times as zoomed, box
    /// filtered down in linear light, display-encoded RGB.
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
                // One sample is its own mean, and comes back from linear light as the byte it was.
                if (scale == 1) out[(y * n + x) * 3 ..][0..3].* = rgb else for (0..3) |c| sum[c] += self.linear[rgb[c]];
            };
            if (scale == 1) continue;
            for (0..3) |c| out[(y * n + x) * 3 + c] = linearToSrgb(sum[c] / @as(f32, @floatFromInt(scale * scale)));
        };
        return out;
    }

    /// Which samples of the reference frame `bytes` cover the mesh, those 2 of 255 or more from the zoomed
    /// background's, and their mean display luminance.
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

    /// Whether pixel `p` of the window `image` is 2 of 255 or more from the background's.
    fn covers(self: *const FarTest, image: []const u8, p: usize) bool {
        var most: u8 = 0;
        for (image[p * 3 ..][0..3], self.images[0][p * 3 ..][0..3]) |x, y| most = @max(most, @max(x, y) - @min(x, y));
        return most >= 2;
    }

    /// The luminance of the window of `n` pixels a side around the centre of the scene-referred frame `bytes`.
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

    /// The blurred difference of the mesh and the voxels from the reference, the voxels' brightness against the
    /// mesh's at one sample and at the reference's, on screen and in the scene's light (`reference_light`, the
    /// reference's), and the pixels the voxels cover against the reference's. The reference averages its samples
    /// after the tone curve, which darkens a mesh whose highlights fall in a few of them; the scene's light is
    /// what one sample a pixel of the mean light would show, and what the voxels draw.
    fn measure(self: *FarTest, reference_light: []const f32) void {
        if (!self.renderer.hasFarLevels(self.kind())) {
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
        // Brightness of each form's own pixels, those 2 of 255 or more from the background, on screen and in light.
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

/// A Gaussian blur of sigma 1.5 pixels, out to 4, of an `n`-pixel-square RGB image, edges clamped; null when out of memory.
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
