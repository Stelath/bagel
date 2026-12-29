//! The self-test's checks of the water (src/render/water.zig), after the indirect light's, on a world of its own: flat
//! dark ground with a ridge across it at x -10 to 10 m, a straight stream along x from -240 to 240 m at z 0, its
//! level 0.3 m over the bed, 20 m to each side, and a grey card tilted to the sun over it at x 90 m, with nothing but
//! the sky behind it: what a screen-space march cannot see, hidden behind the card, would be the sky either way.
//!
//! (w1) Bindings: the water's pipeline samples 10 textures and reads 1 storage buffer, within core WebGPU's 16 and 8.
//! (w2) Transmittance: shaders/watermedium.slang's through 0.1, 0.3 and 1 m of water within `transmittance_tolerance`
//! of exp(-(absorption + scattering) d). (w3) Chunks: looking away from the stream, none is kept and the pass is not
//! drawn; looking down it from its upstream end, the ridge hides `hidden_chunks` of its 8 and none without the height
//! field. (w4) Mirror: with the ripples off, the centroid of what the card adds to the water within `mirror_px` of
//! its mirror image's, projected, at 1080 rows and as many more or fewer as the frame has, and its area within
//! `mirror_area` of that image's. The march's steps pass over the top few centimetres of the card's reflection,
//! which pulls the centroid up by about 2 px at 1080 rows. (w5) Still camera: with the anti-aliasing on and the camera still over `still_frames` frames,
//! the share of pixels changing by more than `change_levels` of 255 from frame to frame at most `max_frozen` with the
//! water's clock stopped and `max_running` with it running. The plan's bound against the same view without water (2.5
//! times) is not held here: nothing in this scene but the water moves, so the share without it is near none. The
//! line gives it, and the bound is measured on the game's stream instead. (w6) Live water (src/render/live.zig): over a
//! bed with bumps and between banks it raises no waves of its own, at most `at_rest` metres off its level after the
//! seconds it starts with; then water falls in, and `ring_seconds` later the first ring has run as far as sqrt(g depth) takes it, within
//! `ring_tolerance` of that way, and it is white where it lands; all this once its cells have been changed and changed back. (w7) The sea, turned on over this world that was drawn
//! without: it floods the banks to its level, and there, where short waves are slower than long ones, what falls in
//! leaves its highest ring at most `short_share` of sqrt(g depth)'s way out. Turned off, the window holds none of it.
//! (w8) Spray: where a swell breaks on the ridge, clumps of it fly, none further than `spray_highest` over the sea, and are drawn.
//! (w9) A waterfall (src/render/cascade.zig): after one flight from its lip to the pool its liquid is still in the air,
//! none of it astray, and falls as fast as gravity has made it by then, within `fall_tolerance`; and it is drawn. (w10) With its
//! spray left to the air (`heads`), `heads_seconds` later that hides the foot from above, not the ground behind the lip, and is a
//! number everywhere.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const render = @import("renderer.zig");
const mesh = @import("mesh.zig");
const sky = @import("sky.zig");
const water = @import("water.zig");
const live = @import("live.zig");
const cascade = @import("cascade.zig");
const liquid = @import("liquid.zig");
const ground_test = @import("groundtest.zig");
const Environment = @import("environment.zig").Environment;

const side = 512;
const spacing = 2;
const samples = side / spacing + 1;
const height_scale = 1.0 / 512.0;
const height_offset = -16;
const ridge = .{ -10, 10 };
const ridge_height = 6;
const level = 0.3;
const reach = 20;
const stream_end = 240;
/// Each side of the stream, and bumps in its bed, out of the card's way.
const bank_height = 1;
const bumps = .{ .from = 96, .to = 112, .height = 0.15 };
const medium: water.Medium = .{ .absorption = .{ 0.9, 0.35, 0.25 }, .scattering = .{ 0.04, 0.05, 0.05 } };
const paths = [_]f32{ 0.1, 0.3, 1 };
const transmittance_tolerance = 0.001;
/// Chunks 4 to 7 lie wholly behind the ridge from the upstream end.
const hidden_chunks = 4;
const card: math.Vec3 = .{ 90, 1.9, 0 };
/// Facing the camera and up towards the noon sun.
const card_normal: math.Vec3 = .{ -0.866, 0.5, 0 };
const mirror_eye: math.Vec3 = .{ 60, 1, 0 };
const mirror_target: math.Vec3 = .{ 90, 0.6, 0 };
const mirror_px = 2;
const mirror_area = .{ 0.75, 1.25 };
/// Where the card stands while the frame without it is drawn: under the ground.
const card_away: math.Vec3 = .{ 90, -20, 0 };
/// Frames drawn before a frame is read, for the shadows and the indirect light to settle, or the history.
const settle = 24;
const still_frames = 6;
const change_levels = 8;
const max_frozen = 0.01;
const max_running = 0.015;
/// Low over the stream, which fills the frame's lower half.
const still_eye: math.Vec3 = .{ 60, 1.2, 0 };
const still_target: math.Vec3 = .{ 90, 0.3, 0 };

/// The slowest stream runs at 0.2 m/s, and twice that over the bumps, where it so dips by u^2 / 2g: 6 mm.
const at_rest = 0.01;
const pour: math.Vec3 = .{ 78, level, 0 };
const pour_radius = 0.4;
const ring_seconds = 2.5;
const ring_tolerance = 0.1;
/// The least a ring moves the surface, metres.
const ring_seen = 0.002;

/// Over the banks, away from the stream.
const sea_level = 1.9;
const sea_eye: math.Vec3 = .{ 60, 3.5, 40 };
const sea_target: math.Vec3 = .{ 90, sea_level, 40 };
const sea_pour: math.Vec3 = .{ 78, sea_level, 40 };
const short_share = 0.6;
/// Towards the ridge, where a swell stands up in what is left of the water's depth and breaks.
const spray_eye: math.Vec3 = .{ -34, 4, 40 };
const spray_target: math.Vec3 = .{ -10, sea_level, 40 };
const spray_swell = 0.45;
/// Seconds it runs, and the most a clump may rise over the sea: what threw it fell less than a metre.
const spray_seconds = 4;
const spray_highest = 3;
/// Over the plain, its opening to the camera; a drop of 12 m takes 1.56 s.
const fall: cascade.Settings = .{ .centre = .{ -60, 60 }, .radius = 30, .crest = 14, .speed = 4 };
const fall_level = 2;
const fall_eye: math.Vec3 = .{ -62, 8, 60 };
const fall_target: math.Vec3 = .{ -40, 8, 62 };
const fall_seconds = 1.6;
const fall_tolerance = 0.12;
const heads_seconds = 4;
/// Down on the foot from over the pool, with the ground behind the lip across the frame's top.
const heads_eye: math.Vec3 = .{ -60, 40, 60 };
const heads_target: math.Vec3 = .{ -32, fall_level, 60 };
/// What the spray hides where it stands thickest, of a twentieth of the frame's rows, and of that ground.
const heads_foot = 0.25;
const heads_behind = 0.1;

const Step = enum { probe, away, chunks, bare, mirror, frozen, running, dry, still, ring, sea_still, sea_ring, sea_spray, sea_off, falling, heads, fallen, done };

pub const WaterTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    ground: format.Ground,
    points: []format.StreamPoint,
    line: []format.StreamLine,
    probe: struct { pipeline: gpu.ComputePipeline, group: gpu.BindGroup, results: gpu.Buffer },
    step: Step = .probe,
    index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    /// (w4): the water's light without the card, per pixel; (w6): the live water at rest.
    bare: []f32 = &.{},
    /// (w5): the frame before, and the pixels changed over the frames so far, and the share with the clock stopped.
    last: []u8 = &.{},
    changed: u64 = 0,
    frozen: f64 = 0,
    running: f64 = 0,
    /// (w8): the clumps in the air, those of them where none should be, and whether they were drawn.
    flown: u32 = 0,
    landed: u32 = 0,
    astray: u32 = 0,
    sprayed: bool = false,

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !WaterTest {
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.taa.on = false;
        // The card moves between frames compared.
        r.shadows.cache = false;
        const words = try allocator.alloc(u16, samples * samples);
        defer allocator.free(words);
        for (words, 0..) |*w, i| {
            const x: f32 = @as(f32, @floatFromInt(i % samples)) * spacing - side / 2;
            const z: f32 = @as(f32, @floatFromInt(i / samples)) * spacing - side / 2;
            const bump: f32 = if (x > bumps.from and x < bumps.to and @abs(z) < 12 and @mod(x + z, 4 * spacing) < 2 * spacing) bumps.height else 0;
            const h: f32 = if (x >= ridge[0] and x <= ridge[1]) ridge_height else if (@abs(z) > reach) bank_height else bump;
            w.* = @intFromFloat((h - height_offset) / height_scale);
        }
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
            .high = ridge_height,
            .texels = side / 4,
            .map_spacing = 4,
            .maps = .of(&.{}),
            .region_side = 1,
            .region_size = side,
            .densest = 0,
            .kinds = .of(&.{}),
            .kind_totals = &.{},
        };
        // Dark, so the card's reflection stands out against the ridge's.
        const set = try ground_test.Set.init(allocator, .{ .colour = .{ 0.02, 0.02, 0.02 }, .pattern = 0 });
        defer set.deinit(allocator);
        const weights = try allocator.alloc(u8, @as(usize, index.texels) * index.texels);
        defer allocator.free(weights);
        @memset(weights, 255);
        r.terrain = try .init(device, allocator, index, ground, &.{.{ .set = set.mesh(), .weights = weights }}, 64, sky.bindings, r.sky.resources());
        const id = try r.addMesh(allocator, cardMesh());
        try r.addInstances(allocator, id, &.{.{ .position = card, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }});

        const points = try allocator.alloc(format.StreamPoint, 4 * stream_end + 1);
        errdefer allocator.free(points);
        for (points, 0..) |*p, i| p.* = .{ .x = @as(f32, @floatFromInt(i)) / 2 - stream_end, .z = 0, .bed = 0, .half_width = reach, .level = level, .left = reach, .right = reach };
        var self: WaterTest = .{
            .allocator = allocator,
            .device = device,
            .renderer = r,
            .ground = ground,
            .points = points,
            .line = try allocator.dupe(format.StreamLine, &.{.{ .source_reach = 0, .points = points }}),
            .probe = undefined,
        };
        try self.renderer.drawWater(allocator, self.line, ground, medium, null);

        const pipeline = try device.createComputePipeline(.{
            .module = try device.createShaderModule(@embedFile("shaders/waterprobe")),
            .entry = "cs_main",
            .workgroup_size = 64,
            .bindings = &.{ .uniform, .storage, .storage },
        });
        const uniform = try device.createBuffer(.{ .size = @sizeOf(water.Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        device.writeBuffer(uniform, 0, std.mem.asBytes(&water.Uniform{
            .absorption = medium.absorption ++ .{0},
            .scattering = medium.scattering ++ .{0},
            .time = 0,
            .ripples = 1,
            .responsive = 0,
        }));
        var lengths: [64]f32 = @splat(0);
        @memcpy(lengths[0..paths.len], &paths);
        const lengths_buffer = try device.createBuffer(.{ .size = @sizeOf(@TypeOf(lengths)), .usage = .{ .storage = true, .copy_dst = true } });
        device.writeBuffer(lengths_buffer, 0, std.mem.asBytes(&lengths));
        const results = try device.createBuffer(.{ .size = 64 * 16, .usage = .{ .storage = true, .copy_src = true } });
        self.probe = .{
            .pipeline = pipeline,
            .group = try device.createBindGroup(pipeline, &.{ .{ .buffer = uniform }, .{ .buffer = lengths_buffer }, .{ .buffer = results } }),
            .results = results,
        };
        self.checkBindings();
        return self;
    }

    pub fn deinit(self: *WaterTest) void {
        self.allocator.free(self.last);
        self.allocator.free(self.bare);
        self.renderer.deinit(self.allocator);
        self.ground.deinit(self.allocator);
        self.allocator.free(self.line);
        self.allocator.free(self.points);
    }

    /// One frame. Null while checks remain, then whether all passed.
    pub fn frame(self: *WaterTest) !?bool {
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
        const w = &r.water.?;
        if (self.index == 0) switch (self.step) {
            .bare, .mirror => {
                w.ripples = false;
                const at = if (self.step == .bare) card_away else card;
                d.writeBuffer(r.sets.items[0].instances, 0, std.mem.asBytes(&render.Instance{ .position = at, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }));
            },
            .frozen => {
                w.ripples = true;
                r.taa.on = true;
                r.taa.cut();
            },
            .running => r.taa.cut(),
            // Built anew in other cells and back, freeing what was there: the checks from here on are of the second.
            .dry => {
                r.taa.cut();
                r.live_detail = .{ .side = 256, .foam_side = 1024 };
            },
            .still => {
                r.live_detail = .{};
                w.live.restart();
            },
            .ring => w.live.setPours(&.{.{ .at = .{ pour[0], pour[2] }, .radius = pour_radius, .weight = 0.1 }}),
            .sea_still => try r.setSea(self.allocator, self.ground, .{ .level = sea_level, .swell = 0 }),
            .sea_ring => w.live.setPours(&.{.{ .at = .{ sea_pour[0], sea_pour[2] }, .radius = pour_radius, .weight = 0.1 }}),
            .sea_spray => {
                w.live.setPours(&.{});
                try r.setSea(self.allocator, self.ground, .{ .level = sea_level, .swell = spray_swell });
            },
            .sea_off, .fallen => try r.setSea(self.allocator, self.ground, null),
            .falling => try r.setSea(self.allocator, self.ground, .{ .level = fall_level, .swell = 0, .cascade = fall }),
            .heads => {
                var c = fall;
                c.heads = true;
                try r.setSea(self.allocator, self.ground, .{ .level = fall_level, .swell = 0, .cascade = c });
            },
            else => {},
        };
        // Stopped, the clock is set back by the step `prepare` takes.
        if (self.step == .frozen or self.step == .dry) w.time = 0;
        w.on = self.step != .dry;
        const v = self.view();
        try r.render(self.allocator, &f, v, .{ .seconds = if (self.step == .ring or self.step == .sea_ring or self.step == .sea_spray or self.step == .falling or self.step == .heads) @as(f64, @floatFromInt(self.index)) / 60 else 0 });
        self.index += 1;
        switch (self.step) {
            .probe => {
                var pass = f.beginComputePass();
                pass.setPipeline(self.probe.pipeline);
                pass.setBindGroup(self.probe.group);
                pass.dispatch(1);
                pass.end();
                f.readBuffer(self.probe.results, 0, 64 * 16);
                self.pending = true;
            },
            .away => {
                const drawn = passed(r, "water");
                self.report(w.visible_count == 0 and !drawn, "water (w3): looking away from the stream, {d} chunks kept (none allowed), the pass {s}", .{ w.visible_count, if (drawn) "drawn" else "not drawn" });
                self.next();
            },
            .chunks => {
                var all: [16]u32 = undefined;
                const without = water.visibleChunks(w.chunks, null, v.lod, &all);
                const hidden = w.chunks.len - w.visible_count;
                self.report(w.chunks.len == 8 and hidden == hidden_chunks and without == w.chunks.len, "water (w3): looking down the stream past a ridge, {d} of {d} chunks hidden by the height field ({d} wanted), {d} kept without it ({d} wanted)", .{ hidden, w.chunks.len, hidden_chunks, without, w.chunks.len });
                self.next();
            },
            .bare, .mirror => if (self.index == settle) {
                f.readTexture(r.targets.?.water.?.texture);
                self.pending = true;
            },
            .frozen, .running, .dry => if (self.index >= settle) {
                f.readPixels();
                self.pending = true;
            },
            .still, .ring, .sea_still, .sea_ring => if (self.index == if (self.step == .still or self.step == .sea_still) 2 else @as(usize, ring_seconds * 60)) {
                f.readTexture(w.live.shape);
                self.pending = true;
            },
            .sea_spray => {
                self.sprayed = self.sprayed or passed(r, "spray");
                if (self.index >= spray_seconds * 60) {
                    // Between two throws there may be none in the air: every frame read back for a second.
                    f.readBuffer(w.live.spray, 0, w.live.detail.clumps * @sizeOf(live.Clump));
                    self.pending = true;
                }
            },
            .sea_off => {
                self.report(!w.sea.?.visible and !w.live.salt and w.chunks.len == 8, "water (w7): with the sea turned off, it is {s}, the live water {s} it, and {d} chunks of the stream are left (8 wanted)", .{ if (w.sea.?.visible) "drawn" else "not drawn", if (w.live.salt) "holds" else "is free of", w.chunks.len });
                self.next();
            },
            .falling => if (self.index >= fall_seconds * 60) {
                f.readBuffer(r.cascade.?.liquid.?.particles, 0, liquid.parcels * @sizeOf(liquid.Parcel));
                self.pending = true;
            },
            .heads => if (self.index >= heads_seconds * 60) {
                f.readTexture(r.cascade.?.fog.?[0]);
                self.pending = true;
            },
            .fallen => {
                self.report(!passed(r, "falls optics"), "water (w9): with the sea turned off, the waterfall is {s}", .{if (passed(r, "falls optics")) "drawn" else "not drawn"});
                self.next();
            },
            .done => unreachable,
        }
        return null;
    }

    fn next(self: *WaterTest) void {
        self.step = @fromBackingInt(@intCast(@backingInt(self.step) + 1));
        self.index = 0;
    }

    fn view(self: *const WaterTest) render.View {
        const size = self.device.size();
        return switch (self.step) {
            .probe, .away => .init(size, .{ -245, 1.7, 0 }, .{ -260, 1.7, 0 }, std.math.pi / 3.0, 0.1),
            .chunks => .init(size, .{ -245, 1.7, 0 }, .{ 0, 1.7, 0 }, std.math.pi / 3.0, 0.1),
            .bare, .mirror => .init(size, mirror_eye, mirror_target, std.math.pi / 3.0, 0.1),
            .sea_spray => .init(size, spray_eye, spray_target, std.math.pi / 3.0, 0.1),
            .sea_still, .sea_ring => .init(size, sea_eye, sea_target, std.math.pi / 3.0, 0.1),
            .falling, .fallen => .init(size, fall_eye, fall_target, std.math.pi / 3.0, 0.1),
            .heads => .init(size, heads_eye, heads_target, std.math.pi / 3.0, 0.1),
            .frozen, .running, .dry, .still, .ring, .sea_off, .done => .init(size, still_eye, still_target, std.math.pi / 3.0, 0.1),
        };
    }

    /// (w1): the water's bindings as core WebGPU counts them per stage.
    fn checkBindings(self: *WaterTest) void {
        var textures: u32 = 0;
        var storage: u32 = 0;
        for (water.own_bindings ++ sky.bindings) |b| switch (b) {
            .texture => textures += 1,
            .storage => storage += 1,
            else => {},
        };
        self.report(textures == 10 and storage == 1, "water (w1): the water's pipeline binds {d} sampled textures (10 planned, 16 allowed) and {d} storage buffers (1 planned, 8 allowed)", .{ textures, storage });
    }

    fn check(self: *WaterTest, bytes: []const u8) !void {
        switch (self.step) {
            .probe => {
                const got = std.mem.bytesAsSlice([4]f32, bytes);
                var off: f32 = 0;
                for (paths, got[0..paths.len]) |path, g| for (0..3) |c| {
                    off = @max(off, @abs(g[c] - @exp(-(medium.absorption[c] + medium.scattering[c]) * path)));
                };
                self.report(off <= transmittance_tolerance, "water (w2): transmittance through 0.1, 0.3 and 1 m of water at most {d:.6} from exp(-(absorption + scattering) d) ({d} allowed)", .{ off, transmittance_tolerance });
                var contact = got[6][0] < -0.05 and got[0][3] < 0 and got[0][3] > -0.02 and got[32][3] == 0 and got[40][3] == 1;
                for (got[0..32], got[32..64]) |surface, wet| {
                    if (wet[3] > 0 and surface[3] <= 0) contact = false;
                }
                self.report(contact, "water (w2): wetting starts under visible water and is complete at 8 mm, and dry ground away from it hides the water's sheet 5 cm down", .{});
                const x = got[3];
                const z = got[4];
                const lean = std.math.hypot(got[5][0], got[5][1]);
                self.report(@abs(x[0] - 0.0316) < 1e-5 and @abs(x[1] - 0.0222) < 1e-5 and x[0] == z[1] and x[1] == z[0] and x[2] == 0 and z[2] == 0, "water (w2): slope variance rotates with a 10 m/s wind", .{});
                self.report(lean > 0 and lean < 0.125 / @sqrt(8.0), "water (w2): fast current leans {d:.4} m without folding a 0.125 m cell", .{lean});
                var rises = got[7][0] == 1 and got[8][1] == 0 and got[23][0] == 0 and got[23][1] > 4 and got[63][1] < got[23][1];
                for (got[7..23], got[8..24]) |a, b| {
                    rises = rises and b[0] <= a[0] and a[0] - b[0] < 0.11 and @abs(b[1] - a[1]) < 0.5;
                }
                self.report(rises, "water (w2): bubbles surface by less than half a foam layer per frame at 60 Hz, then drain", .{});
                self.report(got[7][2] < 1e-5, "water (w2): a wet sample offset from the front preserves both linear foam patterns", .{});
                const turn: f32 = @sqrt(9.81 * @as(f32, 0.25));
                const rolls = @abs(got[8][2] + turn) < 1e-5 and @abs(got[9][2] - turn) < 1e-5 and
                    @abs(got[10][2] + 0.75 * turn) < 1e-5 and got[11][2] == 0;
                self.report(rolls, "water (w2): the top moves ahead and down, the base returns, and an empty roll adds no speed", .{});
                self.next();
            },
            .bare => {
                const texels = std.mem.bytesAsSlice([4]f16, bytes);
                self.bare = try self.allocator.alloc(f32, texels.len);
                for (self.bare, texels) |*b, t| b.* = luminance(t);
                self.next();
            },
            .mirror => {
                self.checkMirror(std.mem.bytesAsSlice([4]f16, bytes));
                self.next();
            },
            .frozen, .running, .dry => {
                if (self.last.len == 0) {
                    self.last = try self.allocator.dupe(u8, bytes);
                    return;
                }
                for (0..bytes.len / 4) |p| {
                    for (0..3) |c| if (@abs(@as(i32, self.last[p * 4 + c]) - bytes[p * 4 + c]) > change_levels) {
                        self.changed += 1;
                        break;
                    };
                }
                @memcpy(self.last, bytes);
                if (self.index < settle + still_frames) return;
                const share = @as(f64, @floatFromInt(self.changed)) / @as(f64, @floatFromInt(bytes.len / 4 * still_frames));
                self.changed = 0;
                self.allocator.free(self.last);
                self.last = &.{};
                switch (self.step) {
                    .frozen => self.frozen = share,
                    .running => self.running = share,
                    else => self.report(self.frozen <= max_frozen and self.running <= max_running, "water (w5): with the camera still over {d} frames, {d:.3}% of pixels change by more than {d} of 255 a frame with the water's clock stopped ({d}% allowed), {d:.3}% with it running ({d}% allowed), {d:.3}% without water", .{ still_frames, self.frozen * 100, change_levels, max_frozen * 100, self.running * 100, max_running * 100, share * 100 }),
                }
                self.next();
            },
            .still, .ring => {
                try self.checkLive(std.mem.bytesAsSlice([4]f16, bytes));
                self.next();
            },
            .sea_still, .sea_ring => {
                try self.checkSea(std.mem.bytesAsSlice([4]f16, bytes));
                self.next();
            },
            .sea_spray => self.checkSpray(std.mem.bytesAsSlice(live.Clump, bytes)),
            .falling => {
                self.checkFall(std.mem.bytesAsSlice(liquid.Parcel, bytes));
                self.next();
            },
            .heads => {
                self.checkHeads(std.mem.bytesAsSlice([4]f16, bytes));
                self.next();
            },
            .away, .chunks, .sea_off, .fallen, .done => unreachable,
        }
    }

    /// (w7): `texels` are shaders/liveshape.slang's.
    fn checkSea(self: *WaterTest, texels: []align(1) const [4]f16) !void {
        const l = &self.renderer.water.?.live;
        var most: f32 = 0;
        var ring: f32 = 0;
        for (texels, 0..) |t, i| {
            const x = l.detail.cell() * (@as(f32, @floatFromInt(l.corner[0] + @as(i32, @intCast(i % l.detail.side)))) + 0.5);
            const z = l.detail.cell() * (@as(f32, @floatFromInt(l.corner[1] + @as(i32, @intCast(i / l.detail.side)))) + 0.5);
            const away = std.math.hypot(x - sea_pour[0], z - sea_pour[2]);
            // Past the water that still falls in.
            if (away > 10 or away < 2 * pour_radius) continue;
            const rise = @abs(t[0] - if (self.step == .sea_ring) self.bare[i] else 0);
            if (rise > most) {
                most = rise;
                ring = away;
            }
        }
        if (self.step == .sea_still) {
            self.allocator.free(self.bare);
            self.bare = try self.allocator.alloc(f32, texels.len);
            for (self.bare, texels) |*b, t| b.* = t[0];
            return self.report(l.salt and most <= at_rest, "water (w7): turned on over a world without, the sea stands over its banks within {d:.4} m of its level ({d} allowed)", .{ most, at_rest });
        }
        const way = @sqrt(9.81 * (sea_level - bank_height)) * ring_seconds;
        self.report(most > ring_seen and ring <= short_share * way, "water (w7): {d} s after water falls into the sea, its highest ring, {d:.3} m, is {d:.2} m out, {d:.2} of sqrt(g depth)'s way (at most {d}: short waves are slower)", .{ ring_seconds, most, ring, ring / way, short_share });
    }

    /// (w8), added up over a second.
    fn checkSpray(self: *WaterTest, clumps: []align(1) const live.Clump) void {
        const l = &self.renderer.water.?.live;
        for (clumps) |c| {
            if (c.age == 0) continue;
            if (c.age < 0) self.landed += 1 else self.flown += 1;
            const x = c.at[0] / l.detail.cell() - @as(f32, @floatFromInt(l.corner[0]));
            const z = c.at[2] / l.detail.cell() - @as(f32, @floatFromInt(l.corner[1]));
            // Not a number is astray too.
            if (!(@min(x, z) >= 0 and @max(x, z) <= @as(f32, @floatFromInt(l.detail.side)) and c.at[1] > sea_level - 2 and c.at[1] < sea_level + spray_highest)) self.astray += 1;
        }
        if (self.index < (spray_seconds + 1) * 60) return;
        self.report(self.landed > 0, "water (w8): {d} spray clumps landed in water to feed bubbles", .{self.landed});
        self.report(self.sprayed and self.flown > 0 and self.astray == 0, "water (w8): where a swell breaks, {d} clumps of spray were seen in the air (some wanted), {d} of them astray (none allowed), and they were {s}", .{ self.flown, self.astray, if (self.sprayed) "drawn" else "not drawn" });
        self.next();
    }

    /// (w9): the middle speed downwards of what is within half a metre of 8 m under the lip, and what is nowhere it can be.
    fn checkFall(self: *WaterTest, parcels: []align(1) const liquid.Parcel) void {
        const height = fall.crest - fall_level;
        const depth = 8;
        var at_depth: u32 = 0;
        var sum: f64 = 0;
        var flying: u32 = 0;
        var astray: u32 = 0;
        for (parcels) |p| {
            // Not a number is astray too.
            if (!(p.at[1] > -3 and p.at[1] < height + 2 and p.at[2] > -4 and p.at[2] < fall.radius)) {
                astray += 1;
                continue;
            }
            if (p.at[1] > 1 and p.at[1] < height) flying += 1;
            // What bounced off the pool flies up.
            if (@abs(p.at[1] - depth) > 0.5 or p.velocity[1] < 0) continue;
            at_depth += 1;
            sum += p.velocity[1];
        }
        const speed = sum / @as(f64, @floatFromInt(@max(at_depth, 1)));
        const free = @sqrt(2 * 9.81 * @as(f64, depth));
        self.report(passed(&self.renderer, "falls optics") and flying > parcels.len / 3 and astray <= parcels.len / 1000 and @abs(speed / free - 1) <= fall_tolerance, "water (w9): after {d} s of a waterfall {d} of its {d} parcels are in the air (a third wanted), {d} astray (a thousandth allowed), and {d} m down it falls at {d:.1} m/s, {d:.2} of free fall's (within {d})", .{ fall_seconds, flying, parcels.len, astray, depth, speed, speed / free, fall_tolerance });
    }

    /// (w10): `texels` are shaders/cascademist.slang's, the light of the spray and how much comes through it.
    fn checkHeads(self: *WaterTest, texels: []align(1) const [4]f16) void {
        const wide = (self.device.size()[0] + 1) / 2;
        const rows = texels.len / wide;
        var bad: usize = 0;
        for (texels) |t| for (t) |x| if (!std.math.isFinite(x)) {
            bad += 1;
        };
        var foot: f64 = 0;
        for (0..20) |i| foot = @max(foot, thrownBack(texels[rows * i / 20 * wide .. rows * (i + 1) / 20 * wide]));
        const behind = thrownBack(texels[0 .. rows / 5 * wide]);
        self.report(foot >= heads_foot and behind <= heads_behind and bad == 0, "water (w10): {d} s after a waterfall's spray is left to the air it hides {d:.3} of where it stands thickest (at least {d}) and {d:.3} of the ground behind the lip (at most {d}), and {d} values are no number (none allowed)", .{ heads_seconds, foot, heads_foot, behind, heads_behind, bad });
    }

    fn thrownBack(texels: []align(1) const [4]f16) f64 {
        var sum: f64 = 0;
        for (texels) |t| sum += 1 - t[3];
        return sum / @as(f64, @floatFromInt(texels.len));
    }

    fn passed(r: *const render.Renderer, name: []const u8) bool {
        for (r.passLabels()) |l| if (std.mem.eql(u8, l, name)) return true;
        return false;
    }

    /// (w6): `texels` are shaders/liveshape.slang's.
    fn checkLive(self: *WaterTest, texels: []align(1) const [4]f16) !void {
        const l = &self.renderer.water.?.live;
        var most: f32 = 0;
        var white: f32 = 0;
        var reached: f32 = 0;
        for (texels, 0..) |t, i| {
            const x = l.detail.cell() * (@as(f32, @floatFromInt(l.corner[0] + @as(i32, @intCast(i % l.detail.side)))) + 0.5);
            const z = l.detail.cell() * (@as(f32, @floatFromInt(l.corner[1] + @as(i32, @intCast(i / l.detail.side)))) + 0.5);
            // Where the banks do not yet rise from the bed, and clear of the window's sides.
            const from_side = @min(i % l.detail.side, l.detail.side - 1 - i % l.detail.side);
            if (@abs(z) > reach - 1 or from_side < 24) continue;
            const rise = t[0] - if (self.step == .ring) self.bare[i] else 0;
            const away = std.math.hypot(x - pour[0], z - pour[2]);
            most = @max(most, @abs(rise));
            if (away < 0.3) white = @max(white, t[3]);
            // Across the stream, which carries the rings along.
            if (@abs(x - pour[0]) < 0.5 and @abs(rise) > ring_seen) reached = @max(reached, away);
        }
        if (self.step == .still) {
            self.allocator.free(self.bare);
            self.bare = try self.allocator.alloc(f32, texels.len);
            for (self.bare, texels) |*b, t| b.* = t[0];
            return self.report(most <= at_rest, "water (w6): live water over a bumpy bed lies within {d:.4} m of its level ({d} allowed)", .{ most, at_rest });
        }
        const way = pour_radius + @sqrt(9.81 * level) * ring_seconds;
        self.report(@abs(reached - way) <= ring_tolerance * way and white > 0.5, "water (w6): {d} s after water falls in, the first ring is {d:.2} m out ({d:.2} by sqrt(g depth), {d}% allowed), and foam covers {d:.2} where it lands (0.5 wanted)", .{ ring_seconds, reached, way, ring_tolerance * 100, white });
    }

    /// (w4): in a window around where the card's mirror image projects, the centroid of the pixels the card brightens
    /// by more than half the most it brightens one, against the area centroid of the mirror image's projected corners.
    fn checkMirror(self: *WaterTest, texels: []align(1) const [4]f16) void {
        const size = self.device.size();
        const v = self.view();
        var corners: [4]@Vector(2, f32) = undefined;
        var lo: @Vector(2, f32) = @splat(std.math.inf(f32));
        var hi: @Vector(2, f32) = @splat(-std.math.inf(f32));
        for (&corners, card_corners) |*c, k| {
            const p = card + k;
            const clip = math.mulVec(v.view_proj, .{ p[0], 2 * level - p[1], p[2], 1 });
            c.* = .{ (clip[0] / clip[3] * 0.5 + 0.5) * @as(f32, @floatFromInt(size[0])), (0.5 - clip[1] / clip[3] * 0.5) * @as(f32, @floatFromInt(size[1])) };
            lo = @min(lo, c.*);
            hi = @max(hi, c.*);
        }
        const want, const area = centroid(corners);
        // The window reaches half the image's size past it on each side: short of the card itself above.
        const margin = (hi - lo) * @as(@Vector(2, f32), @splat(0.5));
        const x0: usize = @intFromFloat(@max(0, lo[0] - margin[0]));
        const y0: usize = @intFromFloat(@max(0, lo[1] - margin[1]));
        const x1: usize = @intFromFloat(@min(@as(f32, @floatFromInt(size[0])), hi[0] + margin[0]));
        const y1: usize = @intFromFloat(@min(@as(f32, @floatFromInt(size[1])), hi[1] + margin[1]));
        var most: f32 = 0;
        for (y0..y1) |y| for (x0..x1) |x| {
            most = @max(most, self.added(texels, y * size[0] + x));
        };
        var sum: [2]f64 = @splat(0);
        var count: f64 = 0;
        for (y0..y1) |y| for (x0..x1) |x| if (self.added(texels, y * size[0] + x) > most / 2) {
            sum[0] += @as(f64, @floatFromInt(x)) + 0.5;
            sum[1] += @as(f64, @floatFromInt(y)) + 0.5;
            count += 1;
        };
        const got: [2]f32 = .{ @floatCast(sum[0] / @max(count, 1)), @floatCast(sum[1] / @max(count, 1)) };
        const off = @sqrt((got[0] - want[0]) * (got[0] - want[0]) + (got[1] - want[1]) * (got[1] - want[1]));
        const allowed = mirror_px * @as(f32, @floatFromInt(size[1])) / 1080;
        const share = count / area;
        self.report(off <= allowed and share >= mirror_area[0] and share <= mirror_area[1], "water (w4): with the ripples off, the card's reflection's centroid at ({d:.1}, {d:.1}), {d:.2} px from its mirror image's ({d:.1}, {d:.1}) ({d:.2} px allowed: {d} at 1080 rows), over {d} pixels, {d:.2} times the image's area ({d} to {d} allowed)", .{ got[0], got[1], off, want[0], want[1], allowed, mirror_px, count, share, mirror_area[0], mirror_area[1] });
    }

    fn added(self: *const WaterTest, texels: []align(1) const [4]f16, i: usize) f32 {
        return luminance(texels[i]) - self.bare[i];
    }

    fn report(self: *WaterTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

/// The card's corners from its centre: 1 m square, across the stream and up its tilted face, counter-clockwise seen
/// from in front.
const card_corners = blk: {
    const across: math.Vec3 = .{ 0, 0, 0.5 };
    const up: math.Vec3 = .{ 0.5 * 0.5, 0.5 * 0.866, 0 };
    break :blk [4]math.Vec3{ -across - up, -across + up, across + up, across - up };
};

fn cardMesh() render.Mesh {
    const S = struct {
        const vertices = blk: {
            var v: [4]mesh.Vertex = undefined;
            for (&v, card_corners) |*x, c| x.* = .{ .position = c, .normal = card_normal };
            break :blk v;
        };
        const indices = [_]u32{ 0, 2, 1, 0, 3, 2 };
    };
    return .{ .vertices = &S.vertices, .indices = &S.indices, .bounds = mesh.boundingSphere(&S.vertices) };
}

/// The area centroid of a simple polygon, and its area.
fn centroid(p: [4]@Vector(2, f32)) struct { [2]f32, f32 } {
    var a: f32 = 0;
    var c: [2]f32 = .{ 0, 0 };
    for (0..4) |i| {
        const q = p[i];
        const r = p[(i + 1) % 4];
        const cross = q[0] * r[1] - r[0] * q[1];
        a += cross;
        c[0] += (q[0] + r[0]) * cross;
        c[1] += (q[1] + r[1]) * cross;
    }
    return .{ .{ c[0] / (3 * a), c[1] / (3 * a) }, @abs(a) / 2 };
}

fn luminance(t: [4]f16) f32 {
    return 0.2126 * @as(f32, t[0]) + 0.7152 * @as(f32, t[1]) + 0.0722 * @as(f32, t[2]);
}
