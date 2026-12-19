//! The self-test's checks of temporal anti-aliasing (src/render/taa.zig), on a scene of high contrast made here: 48
//! white bars, 0.2 to 3 pixels wide and tilted a few degrees, against the sky. Differences are means over the bars'
//! edge pixels, where the 4x4 supersampled reference and the frame drawn at pixel centres differ, of 255 per channel.
//!
//! (t1) The jitter is Halton (2, 3) samples 1 to 8 less their mean: within the pixel, of zero mean. (t2) A still
//! camera after 16 frames is at most half as far from a 4x4 supersampled reference (16 frames without anti-aliasing,
//! each moved to one point of a 4x4 grid in the pixel, averaged) as the frame drawn at pixel centres is; (t3) and
//! its 17th frame moves by at most `max_still_change` of the centre-sampled frame's error. (t4) After 16 frames of another view and a camera cut,
//! the first frame equals that frame drawn after a cut from itself: nothing of the old view remains. (t5) At render
//! scale 2/3 the scene is drawn at two thirds of the surface, the history and the output stay at its size, and 16
//! frames come within `max_scale_difference` of that error from scale 1's. (t6) After 16 frames of a camera moving
//! sideways `motion_px` a frame, ending where the still camera stood, the frame is within `max_motion_difference` of
//! that error from the reference: the history followed the bars and was clipped, with no trails. (Moving, the history
//! is resampled every frame and clipped tighter, so it is softer than the still camera's.)

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const render = @import("renderer.zig");
const taa = @import("taa.zig");
const Environment = @import("environment.zig").Environment;

const bars = 48;
const distance: f32 = 10;
const eye_height = 1.7;
const fov_y: f32 = std.math.pi / 3.0;
/// Frames each accumulating step draws.
const frames = 16;
/// Pixels whose reference and centre-sampled frames differ by more than this in a channel, of 255, are the edges measured.
const edge = 2;
/// Bounds as shares of the centre-sampled frame's difference from the reference. The 17th frame still moves by about
/// the blend weight (0.1) times a single sample's error.
const max_still_change = 0.2;
const max_scale_difference = 0.5;
const max_motion_difference = 0.6;
/// Pixels a frame the moving camera goes sideways, at the bars: not whole, so the history is resampled between texels.
const motion_px = 1.37;

const Step = enum { reference, single, still, next, away, cut, again, scale, motion, done };

pub const TaaTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    step: Step = .reference,
    /// Frames drawn in this step.
    index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    /// The reference's channel sums, then the frames compared, display-encoded as read back.
    sums: []u32 = &.{},
    reference: []u8 = &.{},
    still: []u8 = &.{},
    cut_frame: []u8 = &.{},
    /// The edge pixels, and the centre-sampled frame's difference from the reference over them.
    edges: []bool = &.{},
    single: f64 = 0,

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !TaaTest {
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.shadows.enabled = false; // a cascade redrawn mid-sequence would count as a change between frames
        r.gi.enabled = false;
        const m = barMesh(device.size());
        const id = try r.addBakedMesh(allocator, m.mesh());
        try r.addInstances(allocator, id, &.{.{ .position = .{ 0, eye_height, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }});
        var self: TaaTest = .{ .allocator = allocator, .device = device, .renderer = r };
        self.checkJitter();
        return self;
    }

    pub fn deinit(self: *TaaTest) void {
        for ([_][]u8{ self.reference, self.still, self.cut_frame }) |b| self.allocator.free(b);
        self.allocator.free(self.sums);
        self.allocator.free(self.edges);
        self.renderer.deinit(self.allocator);
    }

    /// One frame. Null while checks remain, then whether all passed.
    pub fn frame(self: *TaaTest) !?bool {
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
        if (self.index == 0) switch (self.step) {
            .reference, .single => r.taa.on = false,
            .still, .away, .scale, .motion => {
                r.taa.on = true;
                r.taa.scale = if (self.step == .scale) 2.0 / 3.0 else 1;
                r.taa.cut();
            },
            .cut, .again => r.taa.cut(),
            .next, .done => {},
        };
        try r.render(self.allocator, &f, self.view(), .{});
        self.index += 1;
        const count: usize = switch (self.step) {
            .reference => 1,
            .still, .away, .scale, .motion => frames,
            else => 1,
        };
        if (self.index < count) return null;
        if (self.step == .away) {
            self.step = .cut;
            self.index = 0;
            return null;
        }
        f.readPixels();
        self.pending = true;
        return null;
    }

    fn view(self: *const TaaTest) render.View {
        const size = self.device.size();
        const px = pixelMetres(size);
        var eye: math.Vec3 = .{ 0, eye_height, distance };
        var target: math.Vec3 = .{ 0, eye_height, 0 };
        switch (self.step) {
            .away => {
                eye = .{ 3, eye_height + 1, distance - 2 };
                target = .{ 1, eye_height, 0 };
            },
            .motion => {
                eye[0] -= @as(f32, @floatFromInt(frames - 1 - self.index)) * motion_px * px;
                target[0] = eye[0];
            },
            else => {},
        }
        const v: render.View = .init(size, eye, target, fov_y, 0.1);
        if (self.step != .reference) return v;
        // Sample `sums` counts of the 4x4 grid in the pixel.
        const k: f32 = @floatFromInt(self.sampleIndex());
        return taa.jittered(v, size, .{ (@mod(k, 4) + 0.5) / 4 - 0.5, (@floor(k / 4) + 0.5) / 4 - 0.5 });
    }

    /// The reference's samples summed so far.
    fn sampleIndex(self: *const TaaTest) usize {
        return if (self.sums.len == 0) 0 else self.sums[self.sums.len - 1];
    }

    fn check(self: *TaaTest, bytes: []const u8) !void {
        const a = self.allocator;
        self.index = 0;
        switch (self.step) {
            .reference => {
                // The sums, then the samples counted in the last word.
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
                self.step = .still;
            },
            .still => {
                self.still = try a.dupe(u8, bytes);
                const got = self.difference(bytes, self.reference);
                self.report(self.edgeCount() > 0 and got <= 0.5 * self.single, "anti-aliasing, still camera, {d} frames: {d:.2} of 255 from the 4x4 supersampled reference over {d} edge pixels, against {d:.2} for the frame drawn at pixel centres (at most half allowed)", .{ frames, got, self.edgeCount(), self.single });
                self.step = .next;
            },
            .next => {
                const got = self.difference(bytes, self.still);
                self.report(got <= max_still_change * self.single, "anti-aliasing, still camera: frame {d} is {d:.2} of 255 from frame {d} over the edge pixels (at most {d:.2} allowed)", .{ frames + 1, got, frames, max_still_change * self.single });
                self.step = .away;
            },
            .cut => {
                self.cut_frame = try a.dupe(u8, bytes);
                self.step = .again;
            },
            .again => {
                var differ: usize = 0;
                for (0..bytes.len / 4) |p| differ += @intFromBool(!std.mem.eql(u8, bytes[p * 4 ..][0..3], self.cut_frame[p * 4 ..][0..3]));
                self.report(differ == 0, "anti-aliasing, camera cut after {d} frames of another view: {d} pixels of the first frame differ from it drawn after a cut from itself (none allowed)", .{ frames, differ });
                self.step = .scale;
            },
            .scale => {
                const r = &self.renderer;
                const size = self.device.size();
                const scene = r.targets.?.size;
                const want = r.taa.sceneSize(size);
                const sized = bytes.len == @as(usize, size[0]) * size[1] * 4 and std.meta.eql(r.taa.history.?.size, size) and std.meta.eql(scene, want) and scene[1] < size[1];
                const got = self.difference(bytes, self.still);
                self.report(sized and got <= max_scale_difference * self.single, "anti-aliasing at render scale 2/3: scene {d}x{d}, output and history {d}x{d}; after {d} frames {d:.2} of 255 from scale 1's over the edge pixels (at most {d:.2} allowed) and {d:.2} from the reference", .{ scene[0], scene[1], size[0], size[1], frames, got, max_scale_difference * self.single, self.difference(bytes, self.reference) });
                r.taa.scale = 1;
                self.step = .motion;
            },
            .motion => {
                const got = self.difference(bytes, self.reference);
                self.report(got <= max_motion_difference * self.single, "anti-aliasing, camera moving sideways {d} pixels a frame for {d} frames: {d:.2} of 255 from the reference over the edge pixels (at most {d:.2} allowed) and {d:.2} from the still camera's", .{ motion_px, frames, got, max_motion_difference * self.single, self.difference(bytes, self.still) });
                self.step = .done;
            },
            .away, .done => unreachable,
        }
    }

    /// (t1), on the CPU.
    fn checkJitter(self: *TaaTest) void {
        var mean: [2]f64 = .{ 0, 0 };
        var inside = true;
        // Each offset is its Halton sample less one constant per axis.
        var halton = true;
        for (taa.offsets, 1..) |o, i| {
            for (0..2) |k| {
                inside = inside and @abs(o[k]) < 0.5;
                mean[k] += o[k] / @as(f64, taa.offsets.len);
                halton = halton and @abs((taa.halton(i, k + 2) - taa.halton(1, k + 2)) - (o[k] - taa.offsets[0][k])) < 1e-6;
            }
        }
        self.report(inside and halton and @abs(mean[0]) < 1e-6 and @abs(mean[1]) < 1e-6 and taa.halton(6, 2) == 0.375 and @abs(taa.halton(5, 3) - 7.0 / 9.0) < 1e-6, "anti-aliasing jitter: {d} Halton (2, 3) samples less their mean, every one inside the pixel: {}; mean ({d:.7}, {d:.7}) pixels", .{ taa.offsets.len, inside and halton, mean[0], mean[1] });
    }

    fn edgeCount(self: *const TaaTest) usize {
        var n: usize = 0;
        for (self.edges) |e| n += @intFromBool(e);
        return n;
    }

    /// Mean absolute difference over the edge pixels, of 255 per channel.
    fn difference(self: *const TaaTest, x: []const u8, y: []const u8) f64 {
        var sum: u64 = 0;
        for (self.edges, 0..) |e, p| if (e) for (x[p * 4 ..][0..3], y[p * 4 ..][0..3]) |a, b| {
            sum += @max(a, b) - @min(a, b);
        };
        return @as(f64, @floatFromInt(sum)) / @as(f64, @floatFromInt(@max(3 * self.edgeCount(), 1)));
    }

    fn report(self: *TaaTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

/// The size of a pixel at the bars, in metres.
fn pixelMetres(size: [2]u32) f32 {
    return 2 * distance * @tan(fov_y / 2) / @as(f32, @floatFromInt(size[1]));
}

const BarMesh = struct {
    vertices: [bars * 4]baked.Vertex,
    indices: [bars * 6]u32,
    clusters: [1]baked.Cluster,
    materials: [1]baked.Material = .{.{ .metallic_factor = 0, .roughness_factor = 1 }},

    fn mesh(m: *const BarMesh) baked.Mesh {
        return .{ .bounds = m.clusters[0].self_sphere, .vertices = &m.vertices, .indices = &m.indices, .clusters = &m.clusters, .materials = &m.materials, .textures = &.{}, .texture_data = &.{} };
    }
};

/// The bars in the plane z = 0 facing +z, sized in pixels of a surface of `size` seen from `distance`, as one cluster.
fn barMesh(size: [2]u32) BarMesh {
    var m: BarMesh = .{ .vertices = undefined, .indices = undefined, .clusters = undefined };
    const px = pixelMetres(size);
    const width = px * @as(f32, @floatFromInt(size[0]));
    const half_height = 0.4 * px * @as(f32, @floatFromInt(size[1]));
    for (0..bars) |k| {
        const t: f32 = @floatFromInt(k);
        const x = (t / (bars - 1) - 0.5) * 0.9 * width;
        const half_width = (0.2 + 0.06 * t) * px / 2;
        const angle = (2 + @mod(t, 5) * 1.3) * std.math.rad_per_deg * (if (k % 2 == 0) @as(f32, 1) else -1);
        const c = @cos(angle);
        const s = @sin(angle);
        // Top left, top right, bottom left, bottom right, as selftest.zig's grids.
        const corners = [4][2]f32{ .{ -half_width, half_height }, .{ half_width, half_height }, .{ -half_width, -half_height }, .{ half_width, -half_height } };
        for (corners, 0..) |p, j| m.vertices[k * 4 + j] = .{ .position = .{ x + c * p[0] - s * p[1], s * p[0] + c * p[1], 0 }, .normal = .{ 0, 0, 1 }, .u = @floatFromInt(j % 2), .v = @floatFromInt(j / 2) };
        const v: u32 = @intCast(k * 4);
        m.indices[k * 6 ..][0..6].* = .{ v, v + 2, v + 3, v, v + 3, v + 1 };
    }
    const sphere: [4]f32 = .{ 0, 0, 0, width };
    m.clusters[0] = .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0, .parent_error = std.math.floatMax(f32), .index_offset = 0, .triangle_count_material = baked.Cluster.pack(bars * 2, 0) };
    return m;
}
