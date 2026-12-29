//! The self-test's checks of occlusion culling (src/render/renderer.zig), on a renderer and a run of shots its
//! owner gives: the self-test's forest, then the game's world. Each shot is one camera, after the shot before:
//! a cut from far away, a quarter turn, a step through a trunk, or a step of a flight that streams regions in
//! and out of reused slots. Nothing carries over from frame to frame but the last frame's pyramid, which is
//! only ever a reason to test again, so a wrong one costs time but cannot hide anything; these check that.
//!
//! (o1) The first frame of each shot with all culling on equals, to within `max_differing_per_million` pixels,
//! the same frame with all of it off; for shots marked `again`, the next frame as well, once the pyramid is the
//! shot's own. (o2) For shots marked `reference`, every pair the CPU reference selects whose instance sphere
//! and cluster sphere are not wholly behind the frame's own depth, read back at full resolution, was drawn:
//! the GPU's pyramid only ever holds depth from farther away and over more pixels, so it hides less. The same for
//! instances drawn as voxels, by the boxes up their height, which are in the depth as occluders themselves; and over
//! all the shots, culling drops at least half as many far instances as the CPU reference finds wholly behind the
//! depth, and some of the pairs it finds there: without any behind it, nothing hid and the checks above say nothing.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const lod = @import("lod.zig");
const cull = @import("cull.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const Environment = @import("environment.zig").Environment;

/// Of a frame's pixels, at most this many per million may differ, and at least `min_differing`: none should, but
/// two pairs drawn at the same depth may draw in either order. Measured: 1 or 2 pixels of 921,600 at one flight
/// step from run to run, where the CPU reference finds every visible pair drawn.
const max_differing_per_million = 1;
const min_differing = 2;
/// Of the visible pairs, at most this share may be missing: GPU and CPU round the distance and error of a
/// cluster at a threshold differently now and then, so their selections differ by a few pairs.
const pair_tolerance = 1e-4;
const all_off: shared.Culling = .{ .instances = false, .clusters = false, .frustum = false, .cones = false };

pub const Shot = struct {
    eye: math.Vec3,
    target: math.Vec3,
    /// What the check lines call it.
    name: []const u8,
    /// Also compare the next frame, once the pyramid is this camera's own.
    again: bool = false,
    /// Also check against the CPU reference.
    reference: bool = false,
    /// From here on instances are voxels where the cube of their voxel form is seen under this, its side over its
    /// distance: for a small scene, whose trees are else clusters to its far side.
    voxels_under: ?f32 = null,
};

pub const OcclusionTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: *render.Renderer,
    shots: []const Shot,
    /// What the scene is, for the check lines.
    scene: []const u8,
    environment: Environment = .{},
    index: usize = 0,
    phase: Phase = .off,
    pending: bool = false,
    failed: bool = false,
    /// Set by the owner before a shot's first frame: what changed since the shot before, for the check lines.
    note: []const u8 = "",
    off_pixels: []u8 = &.{},
    off_args: [2 * render.list_count]shared.ClusterArgs = undefined,
    /// Far instances drawn with all culling off and with it on, summed over the shots so far.
    far_off: u64 = 0,
    far_on: u64 = 0,
    /// Far instances the CPU reference finds wholly behind the depth, over the shots so far.
    far_hidden: u64 = 0,
    /// Pairs the CPU reference finds wholly behind the depth, by their own sphere or their instance's, and those of them not drawn.
    pairs_hidden: u64 = 0,
    pairs_dropped: u64 = 0,
    /// The far list read back for (o2).
    far_list: []u32 = &.{},
    on_args: [2 * render.list_count]shared.ClusterArgs = undefined,
    on_counts: shared.Counts = undefined,
    pairs: []shared.Pair = &.{},
    /// Copies the depth into `buffer` for (o2).
    copy: struct { pipeline: gpu.ComputePipeline, level: gpu.Buffer, buffer: ?gpu.Buffer = null, group: ?gpu.BindGroup = null, depth: ?gpu.Texture = null },

    const Phase = enum { off, off_args, on, on_args, draws, far, depth, again };

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device, renderer: *render.Renderer, scene: []const u8, shots: []const Shot) !OcclusionTest {
        return .{
            .allocator = allocator,
            .device = device,
            .renderer = renderer,
            .shots = shots,
            .scene = scene,
            .copy = .{
                .pipeline = try device.createComputePipeline(.{
                    .module = try device.createShaderModule(@embedFile("shaders/pyramid")),
                    .entry = "cs_copy",
                    .workgroup_size = 64,
                    .bindings = &.{ .uniform, .storage, .texture },
                }),
                .level = try device.createBuffer(.{ .size = @sizeOf(shared.PyramidLevel), .usage = .{ .uniform = true, .copy_dst = true } }),
            },
        };
    }

    pub fn deinit(self: *OcclusionTest) void {
        self.allocator.free(self.off_pixels);
        self.allocator.free(self.pairs);
        self.allocator.free(self.far_list);
    }

    /// Whether the next frame starts a shot, so that its owner may move the world first.
    pub fn starting(self: *const OcclusionTest) bool {
        return self.phase == .off and !self.pending and self.index < self.shots.len;
    }

    /// One frame. Null while checks remain, then whether all passed.
    pub fn frame(self: *OcclusionTest) !?bool {
        const d = self.device;
        const r = self.renderer;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) if (d.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
            // A frame between shots, so that the owner may move the world before the next.
            if (self.starting()) return null;
        };
        if (self.index == self.shots.len) {
            self.report(self.far_on <= self.far_off and 2 * (self.far_off - self.far_on) >= self.far_hidden and (self.far_hidden > 0 or self.far_off == 0), "occlusion, {s}: far instances drawn over every shot: {d} with all culling off, {d} with it on, where the CPU reference finds {d} wholly behind the depth (some wanted, and at least half of them culled)", .{ self.scene, self.far_off, self.far_on, self.far_hidden });
            // With an empty pyramid every check of a shot passes, having checked nothing.
            const rounding = pair_tolerance * @as(f32, @floatFromInt(self.pairs_hidden));
            self.report(@as(f32, @floatFromInt(self.pairs_dropped)) > rounding, "occlusion, {s}: of {d} pairs the CPU reference finds wholly behind the depth, culling dropped {d} (more than {d:.1} needed)", .{ self.scene, self.pairs_hidden, self.pairs_dropped, rounding });
            r.freeze = false;
            r.culling = .{};
            return !self.failed;
        }
        if (self.pending) return null;
        self.pending = true;
        const shot = self.shots[self.index];
        const size = d.size();
        const v = view(shot, size);
        // Without frustum culling the pair lists keep the ones the frustum would drop; the instances' own test
        // in selection always runs, so that is everything the view can show.
        r.culling = if (self.phase == .off or self.phase == .off_args) all_off else .{};
        if (shot.voxels_under) |seen| r.far.switch_px = seen * v.lod.proj_px;
        r.freeze = switch (self.phase) {
            .off_args, .on_args, .draws, .far, .depth => true,
            .off, .on, .again => false,
        };
        // Under jitter, each frame drawn alone so frames compare: one offset for a shot's frames and the next for the
        // next shot's, so each shot's first frame tests against a pyramid of another jitter.
        r.taa.on = true;
        r.taa.scale = 1;
        r.taa.cut();
        r.taa.index = @intCast(self.index);
        try r.render(self.allocator, &f, v, self.environment);
        switch (self.phase) {
            .off, .on, .again => f.readPixels(),
            .off_args, .on_args => f.readBuffer(r.stream.?.args, 0, @sizeOf(shared.Counts)),
            .draws => f.readBuffer(r.stream.?.draws, 0, render.list_count * render.pair_capacity * @sizeOf(shared.Pair)),
            .far => f.readBuffer(r.stream.?.far_list, 0, (shared.far_header + @as(u64, r.stream.?.instance_count)) * 4),
            .depth => {
                const t = r.targets.?;
                if (self.copy.depth == null or !std.meta.eql(self.copy.depth.?, t.depth)) try self.copyGroup(t.depth, size);
                var pass = f.beginComputePass();
                pass.setPipeline(self.copy.pipeline);
                pass.setBindGroup(self.copy.group.?);
                pass.dispatch(std.math.divCeil(u32, size[0] * size[1], 64) catch unreachable);
                pass.end();
                f.readBuffer(self.copy.buffer.?, 0, @as(u64, size[0]) * size[1] * 4);
            },
        }
        return null;
    }

    fn copyGroup(self: *OcclusionTest, depth: gpu.Texture, size: [2]u32) !void {
        const d = self.device;
        // shortcut: the old buffer is left to the device, as the renderer's are; the test's size never changes.
        self.copy.buffer = try d.createBuffer(.{ .size = @as(u64, size[0]) * size[1] * 4, .usage = .{ .storage = true, .copy_src = true } });
        const level: shared.PyramidLevel = .{ .src_size = size, .dst_size = size, .src_offset = 0, .dst_offset = 0 };
        d.writeBuffer(self.copy.level, 0, std.mem.asBytes(&level));
        self.copy.group = try d.createBindGroup(self.copy.pipeline, &.{ .{ .buffer = self.copy.level }, .{ .buffer = self.copy.buffer.? }, .{ .texture = depth } });
        self.copy.depth = depth;
    }

    fn check(self: *OcclusionTest, bytes: []const u8) !void {
        const shot = self.shots[self.index];
        switch (self.phase) {
            .off => {
                self.allocator.free(self.off_pixels);
                self.off_pixels = try self.allocator.dupe(u8, bytes);
                self.phase = .off_args;
            },
            .off_args => {
                const counts = std.mem.bytesToValue(shared.Counts, bytes);
                self.off_args = counts.lists;
                self.far_off += farTotal(counts);
                self.phase = .on;
            },
            .on => {
                self.comparePixels(bytes, "first frame");
                self.phase = .on_args;
            },
            .on_args => {
                self.on_counts = std.mem.bytesToValue(shared.Counts, bytes);
                self.on_args = self.on_counts.lists;
                self.far_on += farTotal(self.on_counts);
                const off = totals(self.off_args, self.renderer.capacity);
                const on = totals(self.on_args, self.renderer.capacity);
                self.report(!off.overflow and !on.overflow, "occlusion, {s}, {s}{s}: pairs with all culling off {d}, on {d} ({d} by pass two, which tested {d} instances and {d} pairs); triangles {d} and {d}; {s}", .{ self.scene, shot.name, self.note, off.pairs, on.pairs, on.second, self.on_counts.retest_instances, self.on_counts.retest_pairs, off.triangles, on.triangles, if (off.overflow or on.overflow) "a list OVERFLOWED" else "no list overflowed" });
                self.phase = if (shot.reference) .draws else if (shot.again) .again else .off;
                if (self.phase == .off) self.next();
            },
            .draws => {
                self.allocator.free(self.pairs);
                self.pairs = try self.allocator.dupe(shared.Pair, @alignCast(std.mem.bytesAsSlice(shared.Pair, bytes)));
                self.phase = .far;
            },
            .far => {
                self.allocator.free(self.far_list);
                self.far_list = try self.allocator.dupe(u32, @alignCast(std.mem.bytesAsSlice(u32, bytes)));
                // The resolve finds a voxel's draw by searching all of these, in use or not.
                var splats: u32 = 0;
                const wrong = for (self.on_counts.far, self.far_list[2 * shared.far_slots ..][0 .. 2 * shared.far_slots], 0..) |a, start, slot| {
                    if (start != splats) break slot;
                    splats += a.draw.instance_count * (a.draw.index_count / 3);
                } else null;
                self.report(wrong == null, "occlusion, {s}, {s}: of {d} voxels drawn, the first draw whose start is not where the last one's end {?d}", .{ self.scene, shot.name, splats, wrong });
                self.phase = .depth;
            },
            .depth => {
                try self.checkReference(@alignCast(std.mem.bytesAsSlice(f32, bytes)));
                self.phase = if (shot.again) .again else .off;
                if (self.phase == .off) self.next();
            },
            .again => {
                self.comparePixels(bytes, "next frame");
                self.phase = .off;
                self.next();
            },
        }
    }

    fn next(self: *OcclusionTest) void {
        self.index += 1;
        self.note = "";
    }

    /// Check (o1).
    fn comparePixels(self: *OcclusionTest, bytes: []const u8, which: []const u8) void {
        const shot = self.shots[self.index];
        const count = bytes.len / 4;
        var differing: usize = 0;
        var first: ?[2]usize = null;
        const width = self.device.size()[0];
        for (0..count) |p| if (!std.mem.eql(u8, bytes[p * 4 ..][0..4], self.off_pixels[p * 4 ..][0..4])) {
            differing += 1;
            if (first == null) first = .{ p % width, p / width };
        };
        const allowed = @max(min_differing, std.math.divCeil(usize, count * max_differing_per_million, 1_000_000) catch unreachable);
        self.report(differing <= allowed, "occlusion, {s}, {s}{s}, {s}: with all culling on, {d} of {d} pixels differ from all culling off (at most {d} allowed; first at {any})", .{ self.scene, shot.name, self.note, which, differing, count, allowed, first });
    }

    /// Check (o2), on the depth of the frame drawn from the lists in `on_args` and `pairs`.
    fn checkReference(self: *OcclusionTest, depth: []const f32) !void {
        const shot = self.shots[self.index];
        const r = self.renderer;
        const size = self.device.size();
        r.taa.index = @intCast(self.index);
        const v = r.taa.frameView(view(shot, size), size);
        var drawn: std.AutoHashMapUnmanaged(u64, void) = .empty;
        defer drawn.deinit(self.allocator);
        const cap = render.pair_capacity;
        for (0..render.list_count) |l| {
            const list = self.pairs[l * cap ..][0..cap];
            const first = list[0..self.on_args[l].draw.instance_count];
            const second = list[cap - self.on_args[render.list_count + l].draw.instance_count ..];
            for ([_][]const shared.Pair{ first, second }) |part| for (part) |p| try drawn.put(self.allocator, @as(u64, p.instance) << 32 | (p.cluster & shared.cluster_mask), {});
        }
        // The far instances drawn, each voxel draw's from where the far list's header says it starts.
        var far_drawn: std.AutoHashMapUnmanaged(u32, void) = .empty;
        defer far_drawn.deinit(self.allocator);
        for (self.on_counts.far, 0..) |a, slot| if (a.draw.instance_count > 0) for (self.far_list[shared.far_header + self.far_list[slot] ..][0..a.draw.instance_count]) |i| try far_drawn.put(self.allocator, i, {});
        var far_visible: usize = 0;
        var far_missing: usize = 0;
        // Each mesh's first cluster in the stream, as `buildStream` lays them out.
        var bases: std.ArrayList(u32) = .empty;
        defer bases.deinit(self.allocator);
        var base: u32 = 0;
        for (r.baked.items) |m| {
            try bases.append(self.allocator, base);
            base += @intCast(m.clusters.len);
        }
        var visible: usize = 0;
        var missing: usize = 0;
        var behind: usize = 0;
        var dropped: usize = 0;
        var first_missing: ?shared.Pair = null;
        const own = r.baked_instances.items.len;
        for (0..r.stream.?.instance_count) |i| {
            const inst: shared.Instance, const m: u32 = if (i < own) .{ r.baked_instances.items[i], r.instance_meshes.items[i] & ~shared.moves } else r.streamed.?.drawn(i - own) orelse continue;
            const mesh = r.baked.items[m];
            if (!cull.visible(v.lod.planes, mesh.bounds, inst)) continue;
            const s = @as(math.Vec3, @splat(inst.scale));
            const centre = @as(math.Vec3, inst.position) + math.rotate(inst.rotation, mesh.bounds[0..3].*) * s;
            const f = lod.farClass(v.lod, mesh, r.farOf(m), inst);
            const whole = hidden(v, size, depth, centre, mesh.bounds[3] * inst.scale);
            if (whole or f.voxels and !f.clusters and hiddenFar(v, size, depth, inst, r.detail.items[m].slices, mesh.voxel_levels[f.level].voxel_size)) {
                self.far_hidden += @intFromBool(f.voxels);
            } else if (f.voxels) {
                far_visible += 1;
                far_missing += @intFromBool(!far_drawn.contains(@intCast(i)));
            }
            if (!f.clusters) continue;
            // As `lod.countPairs` walks them.
            const nearest = @max(math.length(centre - v.lod.eye) - mesh.bounds[3] * inst.scale, v.lod.near);
            for (mesh.clusters, r.bounds.items[m], 0..) |c, b, k| {
                if (!lod.terminal(c) and c.parent_error * inst.scale * v.lod.proj_px / (nearest * lod.relaxed(v.lod, nearest)) <= v.lod.threshold_px) break;
                if (!lod.drawn(v.lod, inst, c) or !lod.kept(v.lod, inst, b)) continue;
                const sc = @as(math.Vec3, inst.position) + math.rotate(inst.rotation, b.sphere[0..3].*) * s;
                const pair: shared.Pair = .{ .instance = @intCast(i), .cluster = bases.items[m] + @as(u32, @intCast(k)) };
                const left_out = !drawn.contains(@as(u64, pair.instance) << 32 | pair.cluster);
                if (whole or hidden(v, size, depth, sc, b.sphere[3] * inst.scale)) {
                    behind += 1;
                    dropped += @intFromBool(left_out);
                    continue;
                }
                visible += 1;
                if (left_out) {
                    missing += 1;
                    if (first_missing == null) first_missing = pair;
                }
            }
        }
        self.pairs_hidden += behind;
        self.pairs_dropped += dropped;
        const allowed = pair_tolerance * @as(f32, @floatFromInt(visible));
        self.report(visible + far_visible > 0 and @as(f32, @floatFromInt(missing)) <= allowed, "occlusion, {s}, {s}{s}: of {d} pairs the CPU reference finds not wholly behind the frame's depth, {d} were not drawn (at most {d:.0} allowed; first {any}), of {d} drawn; of {d} behind it culling dropped {d}", .{ self.scene, shot.name, self.note, visible, missing, allowed, first_missing, drawn.count(), behind, dropped });
        if (far_visible > 0 or far_drawn.count() > 0) {
            const far_allowed = pair_tolerance * @as(f32, @floatFromInt(far_visible));
            self.report(@as(f32, @floatFromInt(far_missing)) <= far_allowed, "occlusion, {s}, {s}{s}: of {d} far instances the CPU reference finds not wholly behind the frame's depth, {d} were not drawn as voxels (at most {d:.0} allowed), of {d} drawn", .{ self.scene, shot.name, self.note, far_visible, far_missing, far_allowed, far_drawn.count() });
        }
    }

    fn farTotal(counts: shared.Counts) u64 {
        var n: u64 = 0;
        for (counts.far) |a| n += a.draw.instance_count;
        return n;
    }

    fn report(self: *OcclusionTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

/// The shot's view, at the detail a 720-pixel-tall frame would draw at any size, so the pair lists of a frame
/// with all culling off do not overflow at large sizes.
fn view(shot: Shot, size: [2]u32) render.View {
    var v: render.View = .init(size, shot.eye, shot.target, std.math.pi / 3.0, 0.1);
    v.lod.threshold_px = @max(1, v.lod.proj_px / (720.0 / (2.0 * @tan(std.math.pi / 6.0))));
    return v;
}

/// Whether the sphere lies wholly behind every pixel of `depth` its screen rectangle covers, the rectangle as
/// shaders/select.slang's `hidden` bounds it.
fn hidden(v: render.View, size: [2]u32, depth: []const f32, centre: math.Vec3, radius: f32) bool {
    const m = v.view_proj;
    const clip = math.mulVec(m, .{ centre[0], centre[1], centre[2], 1 });
    const near_w = clip[3] - radius;
    if (near_w <= v.lod.near) return false;
    const far_w = clip[3] + radius;
    const r: [2]f32 = .{ radius * math.length(.{ m[0][0], m[1][0], m[2][0] }), radius * math.length(.{ m[0][1], m[1][1], m[2][1] }) };
    var lo: [2]f32 = undefined;
    var hi: [2]f32 = undefined;
    inline for (0..2) |k| {
        lo[k] = @min((clip[k] - r[k]) / near_w, (clip[k] - r[k]) / far_w);
        hi[k] = @max((clip[k] + r[k]) / near_w, (clip[k] + r[k]) / far_w);
    }
    return rectBehind(v, size, depth, lo, hi, near_w);
}

/// As shaders/select.slang's: whether each of the mesh's `slices` lies behind, grown by two of its voxels, `voxel` mesh units wide.
fn hiddenFar(v: render.View, size: [2]u32, depth: []const f32, inst: shared.Instance, slices: [2 * shared.mesh_slices][4]f32, voxel: f32) bool {
    for (0..shared.mesh_slices) |s| {
        if (slices[2 * s][0] > slices[2 * s + 1][0]) continue;
        var lo: [2]f32 = @splat(std.math.floatMax(f32));
        var hi: [2]f32 = @splat(-std.math.floatMax(f32));
        var near_w = std.math.floatMax(f32);
        for (0..8) |c| {
            var p: math.Vec3 = undefined;
            inline for (0..3) |k| p[k] = (if (c >> k & 1 != 0) slices[2 * s + 1][k] + 2 * voxel else slices[2 * s][k] - 2 * voxel) * inst.scale;
            const world = @as(math.Vec3, inst.position) + math.rotate(inst.rotation, p);
            const clip = math.mulVec(v.view_proj, .{ world[0], world[1], world[2], 1 });
            if (clip[3] <= v.lod.near) return false;
            inline for (&lo, &hi, 0..) |*l, *h, k| {
                l.* = @min(l.*, clip[k] / clip[3]);
                h.* = @max(h.*, clip[k] / clip[3]);
            }
            near_w = @min(near_w, clip[3]);
        }
        if (!rectBehind(v, size, depth, lo, hi, near_w)) return false;
    }
    return true;
}

fn rectBehind(v: render.View, size: [2]u32, depth: []const f32, lo: [2]f32, hi: [2]f32, near_w: f32) bool {
    const w: f32 = @floatFromInt(size[0]);
    const h: f32 = @floatFromInt(size[1]);
    const a: [2]f32 = .{ @max((lo[0] * 0.5 + 0.5) * w, 0), @max((0.5 - hi[1] * 0.5) * h, 0) };
    const b: [2]f32 = .{ @min((hi[0] * 0.5 + 0.5) * w, w - 1), @min((0.5 - lo[1] * 0.5) * h, h - 1) };
    if (a[0] > b[0] or a[1] > b[1]) return true;
    const nearest = v.lod.near / near_w;
    for (@as(usize, @intFromFloat(a[1]))..@as(usize, @intFromFloat(b[1])) + 1) |y| {
        for (depth[y * size[0] ..][@as(usize, @intFromFloat(a[0])) .. @as(usize, @intFromFloat(b[0])) + 1]) |d| if (nearest >= d) return false;
    }
    return true;
}

fn totals(args: [2 * render.list_count]shared.ClusterArgs, capacity: u32) struct { pairs: u32, second: u32, triangles: u32, overflow: bool } {
    var pairs: u32 = 0;
    var second: u32 = 0;
    var triangles: u32 = 0;
    var overflow = false;
    for (args, 0..) |a, l| {
        pairs += a.draw.instance_count;
        triangles += a.triangles;
        if (l >= render.list_count) second += a.draw.instance_count;
    }
    for (args[0..render.list_count], args[render.list_count..]) |a, b| overflow = overflow or a.pairs + b.pairs > capacity;
    return .{ .pairs = pairs, .second = second, .triangles = triangles, .overflow = overflow };
}
