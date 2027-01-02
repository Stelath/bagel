const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("math");
const lod = @import("lod.zig");
const shared = @import("shared.zig");
const render = @import("realistic.zig");
const shadowmaps = @import("shadowmaps.zig");
const Environment = @import("environment.zig").Environment;
const shadow = @import("shadow.zig");
const occlusion_test = @import("occlusiontest.zig");
const selftest = @import("selftest.zig");
const testing = @import("testing.zig");
const View = @import("view.zig").View;
const World = @import("../world/world.zig").World;

const environment: Environment = .{};
const radius = 512;
const flight_steps = 30;
const pair_tolerance = 1e-4;

const Step = enum { shadows, flight, flight_pairs, flight_far, occlusion, done };
const shadow_suns = [_]f32{ 12, 7 };
const occlusion_flight_steps = 8;

pub const WorldTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    world: *World,
    renderer: render.Renderer,
    cameras: [3]testing.Camera,
    step: Step = .shadows,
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

    pub fn init(allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device, mesh: baked.Mesh) !?WorldTest {
        const w = try testing.openWorld(allocator, io, radius) orelse return null;
        errdefer testing.closeWorld(allocator, w);
        var r = try testing.planted(allocator, device, w, mesh);
        errdefer r.deinit(allocator);
        var self: WorldTest = .{ .allocator = allocator, .device = device, .world = w, .renderer = r, .cameras = testing.lookouts(w) };
        try testing.load(w, &self.renderer, .{ 0, 0, 0 });
        self.checkStanding();
        return self;
    }

    pub fn deinit(self: *WorldTest) void {
        if (self.occlusion) |*o| o.deinit();
        self.occlusion_shots.deinit(self.allocator);
        self.with_pairs.deinit(self.allocator);
        self.renderer.deinit(self.allocator);
        testing.closeWorld(self.allocator, self.world);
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
            self.step = .done;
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
            .occlusion, .done => unreachable,
        }
        return null;
    }

    fn view(self: *const WorldTest) View {
        const c: testing.Camera = switch (self.step) {
            .flight, .flight_pairs, .flight_far => flight: {
                const half = self.world.index.size / 2 * 0.8;
                const t = @as(f32, @floatFromInt(self.index)) / (flight_steps - 1);
                const x = -half + 2 * half * t;
                const z = -half + 2 * half * t * 0.7;
                const eye: math.Vec3 = .{ x, self.world.ground.height(x, z) + 60, z };
                break :flight .{ .eye = eye, .target = eye + math.Vec3{ 1, -0.4, 0.7 } };
            },
            else => self.cameras[0],
        };
        var v: View = .init(self.device.size(), c.eye, c.target, std.math.pi / 3.0, 0.1);
        if (self.step == .flight or self.step == .flight_pairs or self.step == .flight_far) {
            v.lod.planes = @splat(.{ 0, 0, 0, 1 });
            v.lod.threshold_px = v.lod.proj_px / (720.0 / (2.0 * @tan(std.math.pi / 6.0)));
        }
        return v;
    }

    fn checkStanding(self: *WorldTest) void {
        const g = self.world.ground;
        const s = &self.renderer.steps.solids.streamed.?;
        var loaded: usize = 0;
        var exact: usize = 0;
        var first_wrong: ?shared.Instance = null;
        for (0..self.world.slot_count) |slot| {
            const st = s.slotStarts(slot);
            for (self.world.instances[st[0]..st[st.len - 1]]) |inst| {
                loaded += 1;
                if (g.height(inst.position[0], inst.position[2]) == inst.position[1]) exact += 1 else if (first_wrong == null) first_wrong = inst;
            }
        }
        self.report(loaded > 0 and exact == loaded, "instances stand on the ground: {d} of {d} loaded instances' stored heights equal Ground.height to the bit (first other {any})", .{ exact, loaded, first_wrong });
    }

    fn check(self: *WorldTest, bytes: []const u8) !void {
        switch (self.step) {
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
        try testing.load(w, r, centre);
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

    fn report(self: *WorldTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};
