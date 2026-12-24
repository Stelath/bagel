//! The self-test's checks of the sun's shadows (src/render/shadow.zig), after the ground's, on a world of its own
//! so they hold for any game: flat ground with one hill, and one-sided 2 m square walls standing on it, each
//! facing the noon sun, from eye height looking away from it.
//!
//! (s1) Counts: walls in each cascade's band, clear of its edges, and walls behind the camera whose shadows
//! cannot reach its view: each cascade keeps exactly its own band's walls, as the finer bands' lie inside the
//! finer cascade and those behind are culled. (s2) Cache: with the camera still, no cascade is redrawn after the
//! first frame; walking sideways and turning, at most one a frame, and some. (s3) Acne and peter-panning, each
//! pixel window's light with shadows against without: the lit face of the nearest wall and the ground before it
//! keep at least `min_lit` of their light; the ground behind it, from 0.1 m off its foot, keeps at most
//! `max_shadowed`, and past its shadow at least `min_lit` again. (s4) At 07:00 the hill shadows the ground behind
//! it from the sun, and its lit slope and the ground before it keep their light, by the same bounds. (s5) The
//! resolve and the forward reference keep to WebGPU's 16 sampled textures and 8 storage buffers a stage. (s6) With soft
//! and near shadows on (`Settings.soft`, `Settings.contact`), the probes of (s3) keep to its bounds. (s7) The nearest wall
//! moved a step a frame: once it has been left out of what is kept, nothing that stands still is drawn again, and the
//! picture is to the bit the one with every cascade drawn afresh. (s8) On cards that trace rays, with the light found by them
//! and the sun's shadows near the eye with it, the probes of (s3) keep to its bounds.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const render = @import("renderer.zig");
const shadow = @import("shadow.zig");
const shared = @import("shared.zig");
const terrain = @import("terrain.zig");
const sky = @import("sky.zig");
const selftest = @import("selftest.zig");
const ground_test = @import("groundtest.zig");
const Environment = @import("environment.zig").Environment;

const side = 512;
const spacing = 2;
const samples = side / spacing + 1;
const height_scale = 1.0 / 512.0;
const height_offset = -16;
/// The hill: its height and spread, metres, `hill_away` from the origin across the noon sun.
const hill_height = 40;
const hill_spread = 20;
const hill_away = 150;
/// Ground probes this far from the hill's top along the 07:00 sun, and one on its lit slope.
const hill_probe = 45;
const slope_probe = 20;
/// Walls in each cascade's band, metres ahead of the camera, and how many, `band_spread` apart across the view;
/// the nearest is the one the light is probed on.
const bands = [_]struct { ahead: f32, walls: u32, spread: f32 }{
    .{ .ahead = 6, .walls = 1, .spread = 0 },
    .{ .ahead = 25, .walls = 3, .spread = 4 },
    .{ .ahead = 120, .walls = 5, .spread = 10 },
    .{ .ahead = 500, .walls = 7, .spread = 30 },
};
const behind = 150;
const behind_walls = 4;
const wall_side = 2;
const eye_height = 1.7;
/// Of the light without shadows.
const min_lit = 0.98;
const max_shadowed = 0.5;
/// The walk of (s2): metres sideways and degrees of turn a frame.
const walk_frames = 30;
const walk_step = 0.5;
const turn_step = 1.5;
/// The nearest wall's way in (s7): metres sideways a frame. The first `move_settles` frames may redraw what stands still.
const move_frames = 16;
const move_step = 0.05;
const move_settles = 8;
/// Frames the light rays find is left to settle for (s8).
const rays_settle = 24;
/// Pixels a side of each probe's window.
const window = 5;

const Step = enum { counts, acne, acne_off, walk, contact, contact_off, hill, hill_off, fine_lit, fine_dark, moved, moved_afresh, rays_lit, rays_lit_off, rays_dark, rays_dark_off, done };

pub const ShadowTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    ground: format.Ground,
    step: Step = .counts,
    index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    stats: [shadow.cascade_count]shadow.Stats = undefined,
    /// Cascades redrawn after the first frame with the camera still; the most a walking frame redrew, and in all.
    still_redraws: u32 = 0,
    walk_most: u32 = 0,
    walk_redraws: u32 = 0,
    /// Cascades redrawn while the wall of (s7) moved, after its first frames, and the picture it left.
    move_redraws: u32 = 0,
    moved: []u8 = &.{},
    /// The probes' light with shadows, of the step before the one without.
    lit: [3]f32 = undefined,
    /// Without, of (s3)'s two views.
    open: [2][3]f32 = undefined,
    /// (s8)'s shares of the light: of what the sun reaches, and of the ground behind the wall.
    by_rays: [2][3]f32 = undefined,

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !ShadowTest {
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.taa.on = false; // the probes read pixels drawn at their centres
        r.gi.enabled = false;
        const words = try allocator.alloc(u16, samples * samples);
        defer allocator.free(words);
        for (0..samples) |k| for (0..samples) |i| {
            const x = -side / 2 + @as(f32, @floatFromInt(i * spacing));
            const z = -side / 2 + @as(f32, @floatFromInt(k * spacing));
            words[k * samples + i] = @intFromFloat(@round((hill(x, z) - height_offset) / height_scale));
        };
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
            .high = hill_height,
            .texels = side / 4,
            .map_spacing = 4,
            .maps = .of(&.{}),
            .region_side = 1,
            .region_size = side,
            .densest = 0,
            .kinds = .of(&.{}),
            .kind_totals = &.{},
        };
        const set = try ground_test.Set.init(allocator, .{ .colour = .{ 0.2, 0.2, 0.2 }, .pattern = 0 });
        defer set.deinit(allocator);
        const weights = try allocator.alloc(u8, @as(usize, index.texels) * index.texels);
        defer allocator.free(weights);
        @memset(weights, 255);
        r.terrain = try .init(device, allocator, index, ground, &.{.{ .set = set.mesh(), .weights = weights }}, 64, sky.bindings, r.sky.resources());

        const wall: selftest.GridMesh(1) = .init(wall_side, .{ .metallic_factor = 0, .roughness_factor = 1 });
        const id = try r.addBakedMesh(allocator, wall.mesh());
        const s = horizontal(noon);
        const across = math.cross(.{ 0, 1, 0 }, s);
        const facing_sun = math.axisAngle(.{ 0, 1, 0 }, std.math.atan2(s[0], s[2]));
        var walls: std.ArrayList(render.Instance) = .empty;
        defer walls.deinit(allocator);
        for (bands) |b| for (0..b.walls) |j| {
            const off = (@as(f32, @floatFromInt(j)) - @as(f32, @floatFromInt(b.walls - 1)) / 2) * b.spread;
            try walls.append(allocator, .{ .position = at(s, -b.ahead, across, off, wall_side / 2), .scale = 1, .rotation = facing_sun });
        };
        for (0..behind_walls) |j| try walls.append(allocator, .{ .position = at(s, behind, across, (@as(f32, @floatFromInt(j)) - 1.5) * 20, wall_side / 2), .scale = 1, .rotation = facing_sun });
        try r.addInstances(allocator, id, walls.items);
        var self: ShadowTest = .{ .allocator = allocator, .device = device, .renderer = r, .ground = ground };
        self.checkBindings();
        return self;
    }

    pub fn deinit(self: *ShadowTest) void {
        self.allocator.free(self.moved);
        self.renderer.deinit(self.allocator);
        self.ground.deinit(self.allocator);
    }

    const noon: Environment = .{};
    const morning: Environment = .{ .time_of_day = 7 };

    /// One frame. Null while checks remain, then whether all passed.
    pub fn frame(self: *ShadowTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) if (d.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        if (self.step == .done) return !self.failed;
        const r = &self.renderer;
        // The counts' frames, and the first of the light's, keep the camera still.
        const still = self.step == .counts or self.step == .acne or self.step == .acne_off;
        if (self.pending and still) {
            try r.render(self.allocator, &f, self.view(), noon);
            self.still_redraws += r.cascades.redrawn;
            return null;
        }
        if (self.pending) return null;
        r.shadows.enabled = !(self.step == .acne_off or self.step == .contact_off or self.step == .hill_off or self.step == .rays_lit_off or self.step == .rays_dark_off);
        // Each frame of the light draws every cascade for its own camera.
        r.shadows.cache = @backingInt(self.step) < @backingInt(Step.contact) or self.step == .moved;
        r.shadows.soft = self.step == .fine_lit or self.step == .fine_dark;
        r.gi.enabled = @backingInt(self.step) >= @backingInt(Step.rays_lit);
        r.shadows.contact = r.shadows.soft or r.gi.enabled;
        if (self.step == .moved) {
            var wall = r.baked_instances.items[0];
            wall.position = @as(math.Vec3, wall.position) + math.cross(.{ 0, 1, 0 }, horizontal(noon)) * splat(move_step);
            r.moveInstance(0, wall);
        }
        try r.render(self.allocator, &f, self.view(), if (self.step == .hill or self.step == .hill_off) morning else noon);
        switch (self.step) {
            .counts => {
                if (self.index > 0) self.still_redraws += r.cascades.redrawn;
                f.readBuffer(r.cascades.counts[self.index], 0, @sizeOf(shared.Counts));
                self.pending = true;
            },
            .walk => {
                self.walk_most = @max(self.walk_most, r.cascades.redrawn);
                self.walk_redraws += r.cascades.redrawn;
                self.index += 1;
                if (self.index == walk_frames) {
                    self.report(self.walk_most <= 1 and self.walk_redraws > 0, "shadows (s2): walking {d} m sideways and turning {d} degrees over {d} frames, at most {d} cascade redrawn a frame (at most 1 allowed), {d} in all (some wanted)", .{ walk_step * walk_frames, turn_step * walk_frames, walk_frames, self.walk_most, self.walk_redraws });
                    self.step = .contact;
                }
            },
            .moved => {
                self.index += 1;
                if (self.index > move_settles) self.move_redraws += r.cascades.redrawn;
                if (self.index < move_frames) return null;
                f.readTexture(r.targets.?.scene);
                self.pending = true;
            },
            .rays_lit, .rays_lit_off, .rays_dark, .rays_dark_off => {
                self.index += 1;
                if (self.index < rays_settle) return null;
                f.readTexture(r.targets.?.scene);
                self.pending = true;
            },
            else => {
                if (self.step == .acne_off) self.still_redraws += r.cascades.redrawn;
                f.readTexture(r.targets.?.scene);
                self.pending = true;
            },
        }
        return null;
    }

    fn view(self: *const ShadowTest) render.View {
        const size = self.device.size();
        const s = horizontal(noon);
        const across = math.cross(.{ 0, 1, 0 }, s);
        switch (self.step) {
            .walk => {
                const i: f32 = @floatFromInt(self.index + 1);
                const turn = math.axisAngle(.{ 0, 1, 0 }, i * turn_step * std.math.rad_per_deg);
                const eye = at(s, 0, across, -i * walk_step, eye_height);
                return .init(size, eye, eye + math.rotate(turn, -s), std.math.pi / 3.0, 0.1);
            },
            // From past the nearest wall's shadow, looking back at its foot: its face is culled from behind.
            .contact, .contact_off, .fine_dark, .moved, .moved_afresh, .rays_dark, .rays_dark_off => return .init(size, at(s, -bands[0].ahead - 6, across, 0.3, eye_height), at(s, -bands[0].ahead - 0.5, across, 0, 0), std.math.pi / 3.0, 0.1),
            .hill, .hill_off => {
                const m = horizontal(morning);
                const top = hillTop();
                return .init(size, top + math.cross(.{ 0, 1, 0 }, m) * splat(170) + math.Vec3{ 0, 80, 0 }, top, std.math.pi / 3.0, 0.1);
            },
            else => {
                const eye = at(s, 0, across, 0, eye_height);
                return .init(size, eye, eye - s, std.math.pi / 3.0, 0.1);
            },
        }
    }

    /// The points each light step probes, on screen in `view`.
    fn probes(self: *const ShadowTest) [3]math.Vec3 {
        const s = horizontal(noon);
        const across = math.cross(.{ 0, 1, 0 }, s);
        const wall = -bands[0].ahead;
        return switch (self.step) {
            // The wall's lit face, a hand off its middle, and the ground before it.
            .acne, .acne_off, .fine_lit, .rays_lit, .rays_lit_off => .{ at(s, wall + 0.01, across, 0, wall_side / 2), at(s, wall + 2, across, 0, 0), at(s, wall + 1, across, 0.5, 0) },
            // Off its foot, mid-shadow, and past it.
            .contact, .contact_off, .fine_dark, .rays_dark, .rays_dark_off => .{ at(s, wall - 0.1, across, 0, 0), at(s, wall - 0.4, across, 0, 0), at(s, wall - 2, across, 0, 0) },
            else => {
                const m = horizontal(morning);
                const top = hillTop();
                const p = [3]math.Vec3{ top - m * splat(hill_probe), top + m * splat(slope_probe), top + m * splat(hill_probe) };
                var out: [3]math.Vec3 = undefined;
                for (&out, p) |*o, q| o.* = .{ q[0], hill(q[0], q[2]), q[2] };
                return out;
            },
        };
    }

    fn check(self: *ShadowTest, bytes: []const u8) !void {
        switch (self.step) {
            .counts => {
                self.stats[self.index] = .of(std.mem.bytesToValue(shared.Counts, bytes));
                self.index += 1;
                if (self.index < shadow.cascade_count) return;
                var right = true;
                var overflow = false;
                for (self.stats, bands) |st, b| {
                    right = right and st.instances == b.walls;
                    overflow = overflow or st.overflow;
                }
                self.report(right and !overflow, "shadows (s1): from eye height away from the noon sun, walls kept by the cascades {d} / {d} / {d} / {d}, of {d} / {d} / {d} / {d} in their bands, none of the {d} behind wanted; a list overflowed: {}", .{
                    self.stats[0].instances, self.stats[1].instances, self.stats[2].instances, self.stats[3].instances,
                    bands[0].walls,          bands[1].walls,          bands[2].walls,          bands[3].walls,
                    behind_walls,            overflow,
                });
                self.index = 0;
                self.step = .acne;
            },
            .acne, .contact, .hill => {
                self.lit = self.light(bytes);
                self.step = @fromBackingInt(@intCast(@backingInt(self.step) + 1));
            },
            .acne_off, .contact_off, .hill_off => {
                const off = self.light(bytes);
                var share: [3]f32 = undefined;
                for (&share, self.lit, off) |*x, on, o| x.* = on / @max(o, 1e-6);
                switch (self.step) {
                    .acne_off => {
                        self.open[0] = off;
                        self.report(share[0] >= min_lit and share[1] >= min_lit and share[2] >= min_lit, "shadows (s3): acne: the nearest wall's lit face keeps {d:.3} of its light, the ground before it {d:.3} and {d:.3} (at least {d} allowed)", .{ share[0], share[1], share[2], min_lit });
                        self.report(self.still_redraws == 0, "shadows (s2): with the camera still, {d} cascades redrawn after the first frame (none allowed)", .{self.still_redraws});
                        self.step = .walk;
                    },
                    .contact_off => {
                        self.open[1] = off;
                        self.report(share[0] <= max_shadowed and share[1] <= max_shadowed and share[2] >= min_lit, "shadows (s3): peter-panning: the ground 0.1 m and 0.4 m behind the nearest wall's foot keeps {d:.3} and {d:.3} of its light (at most {d} allowed), 2 m behind, past its shadow, {d:.3} (at least {d})", .{ share[0], share[1], max_shadowed, share[2], min_lit });
                        self.step = .hill;
                    },
                    else => {
                        self.report(share[0] <= max_shadowed and share[1] >= min_lit and share[2] >= min_lit, "shadows (s4): at 07:00, the ground {d} m behind a {d} m hill from the sun keeps {d:.3} of its light (at most {d} allowed); its lit slope {d:.3} and the ground before it {d:.3} (at least {d})", .{ hill_probe, hill_height, share[0], max_shadowed, share[1], share[2], min_lit });
                        self.step = .fine_lit;
                    },
                }
            },
            .fine_lit => {
                self.lit = self.light(bytes);
                self.step = .fine_dark;
            },
            .fine_dark => {
                var share: [2][3]f32 = undefined;
                for (&share, [_][3]f32{ self.lit, self.light(bytes) }, self.open) |*to, on, open| for (to, on, open) |*x, a, b| {
                    x.* = a / @max(b, 1e-6);
                };
                const lit = @min(@min(share[0][0], share[0][1]), @min(share[0][2], share[1][2]));
                const dark = @max(share[1][0], share[1][1]);
                self.report(lit >= min_lit and dark <= max_shadowed, "shadows (s6): soft and near shadows: what the sun reaches of the nearest wall and the ground about it keeps {d:.3} of its light or more (at least {d} allowed), the ground in its shadow {d:.3} or less (at most {d})", .{ lit, min_lit, dark, max_shadowed });
                self.index = 0;
                self.step = .moved;
            },
            .moved => {
                self.moved = try self.allocator.dupe(u8, bytes);
                self.step = .moved_afresh;
            },
            .moved_afresh => {
                var differ: usize = 0;
                for (std.mem.bytesAsSlice(u64, self.moved), std.mem.bytesAsSlice(u64, bytes)) |a, b| differ += @intFromBool(a != b);
                self.report(differ == 0 and self.move_redraws == 0, "shadows (s7): the nearest wall moved {d:.2} m over {d} frames: {d} pixels differ from all cascades drawn afresh, {d} cascades of what stands still redrawn after the first {d} frames (none of either allowed)", .{ move_step * move_frames, move_frames, differ, self.move_redraws, move_settles });
                self.index = 0;
                self.step = if (@import("build_options").gpu == .vulkan and self.device.supportsRays()) .rays_lit else .done;
            },
            .rays_lit, .rays_dark => {
                self.lit = self.light(bytes);
                self.index = 0;
                self.step = @fromBackingInt(@intCast(@backingInt(self.step) + 1));
            },
            .rays_lit_off, .rays_dark_off => {
                const dark = self.step == .rays_dark_off;
                for (&self.by_rays[@intFromBool(dark)], self.lit, self.light(bytes)) |*x, on, off| x.* = on / @max(off, 1e-6);
                self.index = 0;
                self.step = if (dark) .done else .rays_dark;
                if (!dark) return;
                const lit, const behind_wall = self.by_rays;
                self.report(@min(@min(lit[0], lit[1]), @min(lit[2], behind_wall[2])) >= min_lit and @max(behind_wall[0], behind_wall[1]) <= max_shadowed, "shadows (s8): by rays: the nearest wall's lit face keeps {d:.3} of its light, the ground before it {d:.3} and {d:.3}, past its shadow {d:.3} (at least {d} allowed); 0.1 m and 0.4 m behind its foot {d:.3} and {d:.3} (at most {d})", .{ lit[0], lit[1], lit[2], behind_wall[2], min_lit, behind_wall[0], behind_wall[1], max_shadowed });
            },
            .walk, .done => unreachable,
        }
    }

    /// Each probe's mean luminance over its window, in the scene's light before exposure.
    fn light(self: *const ShadowTest, bytes: []const u8) [3]f32 {
        const size = self.device.size();
        var out: [3]f32 = @splat(0);
        for (&out, self.probes()) |*o, p| {
            const c = ground_test.project(self.view(), size, p) orelse continue;
            for (0..window) |dy| for (0..window) |dx| {
                const i = (c[1] + dy - window / 2) * size[0] + c[0] + dx - window / 2;
                const h = std.mem.bytesAsSlice(f16, bytes[i * 8 ..][0..8]);
                o.* += (0.2126 * @as(f32, h[0]) + 0.7152 * @as(f32, h[1]) + 0.0722 * @as(f32, h[2])) / (window * window);
            };
        }
        return out;
    }

    fn checkBindings(self: *ShadowTest) void {
        for ([_][]const gpu.Binding{ &(render.Renderer.resolve_bindings ++ sky.bindings), &(render.Renderer.reference_bindings ++ sky.bindings) }, [_][]const u8{ "resolve", "forward reference" }) |list, name| {
            var textures: usize = 0;
            var storage: usize = 0;
            for (list) |b| switch (b) {
                .texture => textures += 1,
                .storage => storage += 1,
                else => {},
            };
            self.report(textures <= 16 and storage <= 8, "shadows (s5): the {s} binds {d} sampled textures and {d} storage buffers (at most 16 and 8 allowed)", .{ name, textures, storage });
        }
    }

    fn report(self: *ShadowTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

fn hill(x: f32, z: f32) f32 {
    const t = hillTop();
    const dx = x - t[0];
    const dz = z - t[2];
    return hill_height * @exp(-(dx * dx + dz * dz) / (2 * hill_spread * hill_spread));
}

fn hillTop() math.Vec3 {
    const s = horizontal(ShadowTest.noon);
    return math.cross(.{ 0, 1, 0 }, s) * splat(hill_away) + math.Vec3{ 0, hill_height, 0 };
}

/// The sun's direction across the ground, unit.
fn horizontal(e: Environment) math.Vec3 {
    const l = e.sunDirection();
    return math.normalize(.{ l[0], 0, l[2] });
}

/// `toward` metres along `s`, `off` along `across`, `up` high.
fn at(s: math.Vec3, toward: f32, across: math.Vec3, off: f32, up: f32) math.Vec3 {
    return s * splat(toward) + across * splat(off) + math.Vec3{ 0, up, 0 };
}

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}
