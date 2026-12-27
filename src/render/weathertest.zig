//! The self-test's checks of the weather (`Environment.weather`), after the water's, on flat grey ground of its own,
//! 2 km a side, with two grey cards on it, one facing up and one standing, both lit by the noon sun.
//!
//! (x1) Bindings: the resolve, whose weather variant binds what it does (the cloud map lives in the sky texture),
//! within core WebGPU's 16 sampled textures and 8 storage buffers. (x2) Fog: shaders/air.slang's fog depth through
//! layers of the presets' and harder ones, from 4096 eyes, directions and lengths, within `fog_tolerance` of a CPU
//! integral in 64 bits wherever its exponent stays in range, and finite and not negative everywhere. (x3) Overcast:
//! the sun's mean share under the overcast preset at noon at most `max_share`, and the meter's light `overcast_ev`
//! stops under clear sky's, as an incident meter reads full sun against overcast. (x5) Cloud shadow: from 300 m up,
//! looking down away from the sun, the ground's light against the sun's share through the CPU's copy of the cloud
//! map, drifted by the wind for 10^9 s, fits a line with R^2 at least `min_fit` over a share spanning at least
//! `min_span`. (x4) Drift: `drift_seconds` later the same, its R^2 against the earlier drift's shares at least
//! `min_drop` lower, and no shadow cascade redrawn for the still camera. (x6) Wetness: wet, the ground's light at
//! `ground_wet` of dry, and the card facing up darker against dry than the standing one. (x8) Snow: grains that hide `snow`
//! of the ground from above hide what domes of that share do at the slope one sees it from, within `snow_off`, near by where
//! they are drawn one by one and further off where they are not; the standing card stays bare. (x7) Clear weather: a frame
//! back in clear weather, after cloud and wetness, is bit for bit the scene's light of the first, drawn with the
//! shaders' clear variants.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const render = @import("renderer.zig");
const sky = @import("sky.zig");
const clouds = @import("clouds.zig");
const ground_test = @import("groundtest.zig");
const selftest = @import("selftest.zig");
const environment = @import("environment.zig");
const Environment = environment.Environment;
const Weather = environment.Weather;

const side = 2048;
const spacing = 8;
const samples = side / spacing + 1;
const height_scale = 1.0 / 512.0;
const height_offset = -16;
const case_count = 4096;
const fog_tolerance = 1e-4;
const max_share = 0.01;
/// About 2 stops for overcast and 3 for heavy, by the sunny-16 rule.
const overcast_ev = .{ 1.5, 4 };
const min_fit = 0.97;
const min_span = 0.5;
const drift_seconds = 30;
const min_drop = 0.2;
/// Over the albedo's 0.45: the ground's specular, which wetting leaves, lifts it.
const ground_wet = .{ 0.44, 0.55 };
/// Wind-driven seconds the clouds' shadow is drawn at: far past what 32 bits hold to the metre.
const long_ago = 1e9;
/// Frames drawn before a frame is read, for the shadow cascades to settle.
const settle = 8;
/// The cloud shadow's camera: this high over the origin, looking down this far.
const cloud_height = 300;
const cloud_pitch = 65 * std.math.rad_per_deg;
/// The wet ground's camera: low over a corner of the ground, the cards `card_ahead` in front of it.
const wet_eye: math.Vec3 = .{ 700, 3, 700 };
const wet_pitch = 35 * std.math.rad_per_deg;
const card_ahead = 8;
const card_aside = 1.5;

/// The ground's albedo.
const grey = 0.2;
/// Hidden from above; and what is measured over what is worked out, whose patches are not all alike.
const snow = 0.07;
const snow_off = .{ 0.65, 1.5 };

const Step = enum { probe, dry, wet, snowed, shadow, drift, again, done };

const Case = extern struct { layer: [4]f32, eye: [4]f32, dir: [4]f32 };

const Point = struct { x: f32, z: f32, pixel: u32 };

pub const WeatherTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    ground: format.Ground,
    map: []f16,
    cases: []Case,
    probe: struct { pipeline: gpu.ComputePipeline, group: gpu.BindGroup, results: gpu.Buffer },
    step: Step = .probe,
    index: usize = 0,
    pending: bool = false,
    failed: bool = false,
    seconds: f64 = 0,
    /// The seconds of the frame read.
    read_seconds: f64 = 0,
    /// (x4): the cascades redrawn over the drift's frames.
    redraws: u64 = 0,
    /// (x5): when the clouds' shadow is read, chosen so it spans gaps and thick cloud.
    shadow_seconds: f64 = 0,
    /// (x5, x4): ground points seen from the cloud camera, and the pixel each falls in.
    points: []Point = &.{},
    /// (x6, x7): the dry frame's scene light, as read.
    dry: []u8 = &.{},

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !WeatherTest {
        var r = try render.Renderer.init(device);
        errdefer r.deinit(allocator);
        r.taa.on = false;
        r.gi.enabled = false;
        r.meter.on = false;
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
        const set = try ground_test.Set.init(allocator, .{ .colour = @splat(grey), .pattern = 0 });
        defer set.deinit(allocator);
        const weights = try allocator.alloc(u8, @as(usize, index.texels) * index.texels);
        defer allocator.free(weights);
        @memset(weights, 255);
        r.terrain = try .init(device, allocator, index, ground, &.{.{ .set = set.mesh(), .weights = weights }}, 64, sky.bindings, r.sky.resources());
        // Baked, so the shadow cascades have casters to draw.
        const card: selftest.GridMesh(1) = .init(1, .{ .base_color_factor = .{ 0.5, 0.5, 0.5, 1 }, .metallic_factor = 0, .roughness_factor = 0.7 });
        const id = try r.addBakedMesh(allocator, card.mesh());
        const ahead, _ = wetAxes();
        try r.addInstances(allocator, id, &.{
            // +z turned up, and turned about y to face back the way the camera looks.
            .{ .position = cardAt(-1, 0.3), .scale = 1, .rotation = math.axisAngle(.{ 1, 0, 0 }, -std.math.pi / 2.0) },
            .{ .position = cardAt(1, 0.8), .scale = 1, .rotation = math.axisAngle(.{ 0, 1, 0 }, std.math.atan2(-ahead[0], -ahead[2])) },
        });

        const map = try clouds.map(allocator);
        errdefer allocator.free(map);
        const cases = try fogCases(allocator);
        errdefer allocator.free(cases);
        const pipeline = try device.createComputePipeline(.{
            .module = try device.createShaderModule(@embedFile("shaders/weatherprobe")),
            .entry = "cs_main",
            .workgroup_size = 64,
            .bindings = &.{ .storage, .storage },
        });
        const cases_buffer = try device.createBuffer(.{ .size = case_count * @sizeOf(Case), .usage = .{ .storage = true, .copy_dst = true } });
        device.writeBuffer(cases_buffer, 0, std.mem.sliceAsBytes(cases));
        const results = try device.createBuffer(.{ .size = case_count * 4, .usage = .{ .storage = true, .copy_src = true } });
        var self: WeatherTest = .{
            .allocator = allocator,
            .device = device,
            .renderer = r,
            .ground = ground,
            .map = map,
            .cases = cases,
            .probe = .{
                .pipeline = pipeline,
                .group = try device.createBindGroup(pipeline, &.{ .{ .buffer = cases_buffer }, .{ .buffer = results } }),
                .results = results,
            },
        };
        try self.choosePoints();
        self.checkBindings();
        self.checkOvercast();
        return self;
    }

    pub fn deinit(self: *WeatherTest) void {
        self.allocator.free(self.dry);
        self.allocator.free(self.points);
        self.allocator.free(self.cases);
        self.allocator.free(self.map);
        self.renderer.deinit(self.allocator);
        self.ground.deinit(self.allocator);
    }

    /// One frame. Null while checks remain, then whether all passed.
    pub fn frame(self: *WeatherTest) !?bool {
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
        // Each step starts a second on at least, so the clouds it wants are taken at once.
        if (self.index == 0) self.seconds = switch (self.step) {
            .shadow => self.shadow_seconds,
            .drift => self.shadow_seconds + drift_seconds,
            else => self.seconds + 1,
        };
        if (self.index == 0 and self.step == .drift) self.redraws = r.cascades.redraws;
        try r.render(self.allocator, &f, self.view(), .{ .seconds = self.seconds, .weather = self.weather() });
        self.read_seconds = self.seconds;
        self.seconds += 1.0 / 60.0;
        self.index += 1;
        switch (self.step) {
            .probe => {
                var pass = f.beginComputePass();
                pass.setPipeline(self.probe.pipeline);
                pass.setBindGroup(self.probe.group);
                pass.dispatch(case_count / 64);
                pass.end();
                f.readBuffer(self.probe.results, 0, case_count * 4);
                self.pending = true;
            },
            .dry, .wet, .snowed, .shadow, .drift, .again => if (self.index == @as(usize, if (self.step == .drift) 4 else settle)) {
                if (self.step == .drift) self.redraws = r.cascades.redraws - self.redraws;
                f.readTexture(r.targets.?.scene);
                self.pending = true;
            },
            .done => unreachable,
        }
        return null;
    }

    fn next(self: *WeatherTest) void {
        self.step = @fromBackingInt(@intCast(@backingInt(self.step) + 1));
        self.index = 0;
    }

    fn weather(self: *const WeatherTest) Weather {
        return switch (self.step) {
            .wet => .{ .wetness = 1 },
            .snowed => .{ .snow = snow },
            .shadow, .drift => .partly,
            else => .clear,
        };
    }

    fn view(self: *const WeatherTest) render.View {
        const size = self.device.size();
        return switch (self.step) {
            .shadow, .drift => cloudView(size),
            else => blk: {
                const ahead, _ = wetAxes();
                const look = ahead * splat(@cos(wet_pitch)) + math.Vec3{ 0, -@sin(wet_pitch), 0 };
                break :blk .init(size, wet_eye, wet_eye + look, std.math.pi / 3.0, 0.1);
            },
        };
    }

    /// (x1): the resolve's bindings, its weather variant's too, as core WebGPU counts them per stage.
    fn checkBindings(self: *WeatherTest) void {
        var textures: u32 = 0;
        var storage: u32 = 0;
        for (render.Renderer.resolve_bindings ++ sky.bindings) |b| switch (b) {
            .texture => textures += 1,
            .storage => storage += 1,
            else => {},
        };
        self.report(textures <= 16 and storage <= 8, "weather (x1): the resolve and its weather variant bind {d} sampled textures and {d} storage buffers (16 and 8 allowed); the cloud map is in the sky texture they had", .{ textures, storage });
    }

    /// (x3): on the CPU, as the renderer and the meter take it.
    fn checkOvercast(self: *WeatherTest) void {
        const clear: Environment = .{};
        const overcast: Environment = .{ .weather = .overcast };
        const share_through = overcast.weather.cloudMean(clear.sunDirection()[1]).share;
        // The meter goes a quarter of the way back to full sun: its light's own drop is 4/3 of its reading's.
        const ev = (clear.meteredExposure() - overcast.meteredExposure()) / 0.75;
        self.report(share_through <= max_share and ev >= overcast_ev[0] and ev <= overcast_ev[1], "weather (x3): under the overcast preset at noon, the sun's mean share through the clouds {d:.5} ({d} allowed), the meter's light {d:.2} stops under clear sky's ({d} to {d} allowed)", .{ share_through, max_share, ev, overcast_ev[0], overcast_ev[1] });
    }

    fn check(self: *WeatherTest, bytes: []const u8) !void {
        switch (self.step) {
            .probe => self.checkFog(std.mem.bytesAsSlice(f32, bytes)),
            .dry => self.dry = try self.allocator.dupe(u8, bytes),
            .wet => self.checkWet(std.mem.bytesAsSlice([4]f16, bytes)),
            .snowed => self.checkSnow(std.mem.bytesAsSlice([4]f16, bytes)),
            .shadow => {
                const light = try self.lightAt(bytes);
                defer self.allocator.free(light);
                const fitted, const span = self.fit(light, self.read_seconds);
                self.report(fitted >= min_fit and span >= min_span, "weather (x5): from {d} m up at {d} s, the ground's light against the sun's share through the cloud map fits a line with R^2 {d:.4} ({d} allowed) over {d} points, the share spanning {d:.2} ({d} wanted)", .{ cloud_height, self.read_seconds, fitted, min_fit, self.points.len, span, min_span });
                self.shadow_seconds = self.read_seconds;
            },
            .drift => {
                const light = try self.lightAt(bytes);
                defer self.allocator.free(light);
                const fitted, _ = self.fit(light, self.read_seconds);
                const stale, _ = self.fit(light, self.shadow_seconds);
                self.report(fitted >= min_fit and stale <= fitted - min_drop and self.redraws == 0, "weather (x4): {d:.2} s later, the shadow fits the clouds drifted by the wind in 64 bits with R^2 {d:.4} ({d} allowed), the earlier drift's with {d:.4} ({d} lower wanted); shadow cascades redrawn meanwhile for the still camera: {d} (none allowed)", .{ self.read_seconds - self.shadow_seconds, fitted, min_fit, stale, min_drop, self.redraws });
            },
            .again => {
                var differ: usize = 0;
                for (std.mem.bytesAsSlice([4]u16, bytes), std.mem.bytesAsSlice([4]u16, self.dry)) |a, b| {
                    if (!std.meta.eql(a, b)) differ += 1;
                }
                const variants = self.renderer.sky.weather;
                self.report(differ == 0 and !variants, "weather (x7): back in clear weather after cloud and wetness, {d} pixels of the scene's light differ from the first clear frame's (none allowed), drawn with the {s} variants", .{ differ, if (variants) "weather" else "clear" });
            },
            .done => unreachable,
        }
        self.next();
    }

    fn lightAt(self: *const WeatherTest, bytes: []const u8) ![]f32 {
        const texels = std.mem.bytesAsSlice([4]f16, bytes);
        const light = try self.allocator.alloc(f32, self.points.len);
        for (light, self.points) |*l, p| l.* = luminance(texels[p.pixel]);
        return light;
    }

    /// (x2).
    fn checkFog(self: *WeatherTest, got: []align(1) const f32) void {
        var worst: f64 = 0;
        var compared: usize = 0;
        var bad: usize = 0;
        for (self.cases, got) |c, g| {
            if (!std.math.isFinite(g) or g < 0) bad += 1;
            const want = integral(c) orelse continue;
            compared += 1;
            worst = @max(worst, @abs(g - want) / (want + 1e-6));
        }
        self.report(worst <= fog_tolerance and bad == 0, "weather (x2): the fog's depth within {e:.2} of a numeric integral in {d} of {d} cases ({e} allowed, relative to the depth and a millionth), and {d} not finite or negative (none allowed)", .{ worst, compared, self.cases.len, fog_tolerance, bad });
    }

    /// (x6).
    fn checkWet(self: *WeatherTest, wet: []align(1) const [4]f16) void {
        const dry = std.mem.bytesAsSlice([4]f16, self.dry);
        const size = self.device.size();
        const v = self.view();
        const ahead, const right = wetAxes();
        var sums: [2]f32 = @splat(0);
        // The ground either side of the cards and their shadows, from 5 to 20 m ahead.
        var along: f32 = 5;
        while (along <= 20) : (along += 1) for ([_]f32{ -8, -6, -4, 4, 6, 8 }) |aside| {
            const p = wet_eye * math.Vec3{ 1, 0, 1 } + ahead * splat(along) + right * splat(aside);
            const i = pixelOf(v, size, p) orelse continue;
            sums[0] += luminance(dry[i]);
            sums[1] += luminance(wet[i]);
        };
        const ground = sums[1] / sums[0];
        var cards: [2]f32 = undefined;
        for (&cards, [_]f32{ -1, 1 }, [_]f32{ 0.3, 0.8 }) |*c, a, h| {
            const centre = pixelOf(v, size, cardAt(a, h)).?;
            var s: [2]f32 = @splat(0);
            for (0..7) |y| for (0..7) |x| {
                const i = centre + y * size[0] + x - 3 - 3 * size[0];
                s[0] += luminance(dry[i]);
                s[1] += luminance(wet[i]);
            };
            c.* = s[1] / s[0];
        }
        self.report(ground >= ground_wet[0] and ground <= ground_wet[1] and cards[0] < cards[1] and cards[1] < 1, "weather (x6): wet, the ground's light at {d:.3} of dry ({d} to {d} allowed: its albedo at 0.45), the card facing up at {d:.3}, the standing card at {d:.3} (darker facing up, both under 1, wanted)", .{ ground, ground_wet[0], ground_wet[1], cards[0], cards[1] });
    }

    fn checkSnow(self: *WeatherTest, white: []align(1) const [4]f16) void {
        const dry = std.mem.bytesAsSlice([4]f16, self.dry);
        const size = self.device.size();
        const v = self.view();
        const ahead, const right = wetAxes();
        var off: [2]f32 = undefined;
        for (&off, [_][2]f32{ .{ 4, 7 }, .{ 14, 20 } }) |*o, reach| {
            var hidden: f32 = 0;
            var wanted: f32 = 0;
            for (0..60) |i| for (0..100) |j| {
                const along = std.math.lerp(reach[0], reach[1], @as(f32, @floatFromInt(i)) / 60);
                const aside = (3 + 5 * @as(f32, @floatFromInt(j / 2)) / 50) * (if (j % 2 == 0) @as(f32, 1) else -1);
                const k = pixelOf(v, size, wet_eye * math.Vec3{ 1, 0, 1 } + ahead * splat(along) + right * splat(aside)) orelse continue;
                hidden += (luminance(white[k]) / luminance(dry[k]) - 1) / (0.82 / grey - 1);
                const slope = wet_eye[1] / @sqrt(wet_eye[1] * wet_eye[1] + along * along + aside * aside);
                wanted += 1 - std.math.pow(f32, 1 - snow, (1 + slope) / (2 * slope));
            };
            o.* = hidden / wanted;
        }
        const card = pixelOf(v, size, cardAt(1, 0.8)).?;
        const bare = luminance(white[card]) / luminance(dry[card]);
        self.report(@min(off[0], off[1]) >= snow_off[0] and @max(off[0], off[1]) <= snow_off[1] and @abs(bare - 1) < 0.02, "weather (x8): snow that hides {d} of level ground from above hides {d:.2} of what domes would 4 to 7 m off and {d:.2} 14 to 20 m off ({d} to {d} allowed), and leaves the standing card's light at {d:.3}", .{ snow, off[0], off[1], snow_off[0], snow_off[1], bare });
    }

    /// (x5): ground points the cloud camera sees, away from the frame's edges, and the drift at which their shares
    /// through the map span the most from gaps to thick cloud.
    fn choosePoints(self: *WeatherTest) !void {
        const size = self.device.size();
        const v = cloudView(size);
        var list: std.ArrayList(Point) = .empty;
        defer list.deinit(self.allocator);
        var z: f32 = -side / 2 + 50;
        while (z < side / 2 - 50) : (z += 8) {
            var x: f32 = -side / 2 + 50;
            while (x < side / 2 - 50) : (x += 8) {
                const i = pixelOf(v, size, .{ x, 0, z }) orelse continue;
                try list.append(self.allocator, .{ .x = x, .z = z, .pixel = i });
            }
        }
        self.points = try list.toOwnedSlice(self.allocator);
        var best: usize = 0;
        for (0..300) |k| {
            const s = long_ago + @as(f64, @floatFromInt(k)) * 20;
            var gaps: usize = 0;
            var thick: usize = 0;
            for (self.points) |p| {
                const t = self.share(p, s);
                if (t > 0.85) gaps += 1;
                if (t < 0.35) thick += 1;
            }
            if (k == 0 or @min(gaps, thick) > best) {
                best = @min(gaps, thick);
                self.shadow_seconds = s;
            }
        }
    }

    /// The R^2 of `light` against the points' shares at `seconds`, and the shares' span.
    fn fit(self: *const WeatherTest, light: []const f32, seconds: f64) struct { f64, f32 } {
        var n: f64 = 0;
        var sx: f64 = 0;
        var sy: f64 = 0;
        var sxx: f64 = 0;
        var syy: f64 = 0;
        var sxy: f64 = 0;
        var lo: f32 = 1;
        var hi: f32 = 0;
        for (self.points, light) |p, l| {
            const t = self.share(p, seconds);
            lo = @min(lo, t);
            hi = @max(hi, t);
            n += 1;
            sx += t;
            sy += l;
            sxx += t * t;
            syy += l * l;
            sxy += t * l;
        }
        const cov = sxy - sx * sy / n;
        return .{ cov * cov / @max((sxx - sx * sx / n) * (syy - sy * sy / n), 1e-30), hi - lo };
    }

    /// The sun's share through the clouds at ground point `p` at `seconds`, as shaders/sky.slang's `cloudShadow`
    /// reads the map, with the drift the wind gives in 64 bits.
    fn share(self: *const WeatherTest, p: Point, seconds: f64) f32 {
        const w: Weather = .partly;
        const l = (Environment{}).sunDirection();
        const mu = @max(l[1], 0.05);
        const along = @as(f64, w.wind_speed) * seconds;
        const drift: [2]f32 = .{ @floatCast(@mod(along * @cos(@as(f64, w.wind_direction)), clouds.tile)), @floatCast(@mod(along * @sin(@as(f64, w.wind_direction)), clouds.tile)) };
        const at: [2]f32 = .{ p.x + l[0] / mu * w.cloud_height - drift[0], p.z + l[2] / mu * w.cloud_height - drift[1] };
        // Texel coordinates in the map, its gutter first, as the shader's.
        var u: [2]f32 = undefined;
        for (&u, at) |*c, a| {
            const f = a / clouds.tile;
            c.* = 1 + (f - @floor(f)) * clouds.texels - 0.5;
        }
        const x0: usize = @intFromFloat(@floor(u[0]));
        const y0: usize = @intFromFloat(@floor(u[1]));
        const fx = u[0] - @floor(u[0]);
        const fy = u[1] - @floor(u[1]);
        const m = self.map;
        const s = clouds.side;
        const r = .{ m[(y0 * s + x0) * 4], m[(y0 * s + x0 + 1) * 4], m[((y0 + 1) * s + x0) * 4], m[((y0 + 1) * s + x0 + 1) * 4] };
        const value = (@as(f32, r[0]) * (1 - fx) + @as(f32, r[1]) * fx) * (1 - fy) + (@as(f32, r[2]) * (1 - fx) + @as(f32, r[3]) * fx) * fy;
        const c = w.cloudAt(value);
        return 1 - c.cover + c.cover * @exp(-c.depth / mu);
    }

    fn report(self: *WeatherTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

/// Away from the sun, level: the way the cameras look, and their right.
fn wetAxes() struct { math.Vec3, math.Vec3 } {
    const l = (Environment{}).sunDirection();
    const ahead = math.normalize(.{ -l[0], 0, -l[2] });
    return .{ ahead, math.normalize(math.cross(ahead, .{ 0, 1, 0 })) };
}

fn cardAt(aside: f32, height: f32) math.Vec3 {
    const ahead, const right = wetAxes();
    return wet_eye * math.Vec3{ 1, 0, 1 } + ahead * splat(card_ahead) + right * splat(aside * card_aside) + math.Vec3{ 0, height, 0 };
}

fn cloudView(size: [2]u32) render.View {
    const ahead, _ = wetAxes();
    const eye: math.Vec3 = .{ 0, cloud_height, 0 };
    return .init(size, eye, eye + ahead * splat(@cos(cloud_pitch)) + math.Vec3{ 0, -@sin(cloud_pitch), 0 }, std.math.pi / 3.0, 0.1);
}

/// The pixel `p` falls in, if it is in front and 4 pixels or more inside the frame.
fn pixelOf(v: render.View, size: [2]u32, p: math.Vec3) ?u32 {
    const clip = math.mulVec(v.view_proj, .{ p[0], p[1], p[2], 1 });
    if (clip[3] <= 0) return null;
    const x = (clip[0] / clip[3] * 0.5 + 0.5) * @as(f32, @floatFromInt(size[0]));
    const y = (0.5 - clip[1] / clip[3] * 0.5) * @as(f32, @floatFromInt(size[1]));
    if (x < 4 or y < 4 or x > @as(f32, @floatFromInt(size[0])) - 4 or y > @as(f32, @floatFromInt(size[1])) - 4) return null;
    return @as(u32, @intFromFloat(y)) * size[0] + @as(u32, @intFromFloat(x));
}

/// Layers, eyes, directions and lengths: the presets' fog and mist and harder layers, eyes from below their bases
/// to 2 km over them, every direction with level and straight up and down among them, lengths to 20 km and the sky's.
fn fogCases(allocator: std.mem.Allocator) ![]Case {
    const cases = try allocator.alloc(Case, case_count);
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    const layers = [_][3]f32{ .{ 0.004, 10, 60 }, .{ 0.05, 0, 8 }, .{ 0.00008, 0, 400 }, .{ 0.0003, 0, 150 }, .{ 1, 0, 0.01 }, .{ 0.02, 300, 1 } };
    const lengths = [_]f32{ 0, 1e-3, 1, 1e6 };
    for (cases, 0..) |*c, i| {
        const layer = layers[i % layers.len];
        const y = switch (i / layers.len % 4) {
            0 => layer[1],
            1 => layer[1] + random.float(f32) * 2000,
            2 => layer[1] + (random.float(f32) - 0.5) * 4 * layer[2],
            else => layer[1] - random.float(f32) * 50,
        };
        const dir: math.Vec3 = switch (i % 7) {
            0 => .{ 1, 0, 0 },
            1 => .{ 0, 1, 0 },
            2 => .{ 0, -1, 0 },
            else => blk: {
                const cy = random.float(f32) * 2 - 1;
                const phi = random.float(f32) * std.math.tau;
                const s = @sqrt(1 - cy * cy);
                break :blk .{ s * @cos(phi), cy, s * @sin(phi) };
            },
        };
        const length = if (i % 11 < lengths.len) lengths[i % 11] else random.float(f32) * 20000;
        c.* = .{ .layer = .{ layer[0], layer[1], layer[2], 0 }, .eye = .{ 3, y, -5, length }, .dir = .{ dir[0], dir[1], dir[2], 0 } };
    }
    return cases;
}

/// The fog's depth through `c` by Simpson's rule in 64 bits over the density's exponent along the path, where it stays
/// within the shader's clamp of 60, and as far as it lies within 60 of its least, past which the rest adds nothing in
/// 32 bits; null where the clamp holds.
fn integral(c: Case) ?f64 {
    const density: f64 = c.layer[0];
    const falloff: f64 = c.layer[2];
    const h = (@as(f64, c.eye[1]) - c.layer[1]) / falloff;
    const length: f64 = c.eye[3];
    const x = length * c.dir[1] / falloff;
    if (h < -60 or h + x < -60) return null;
    if (x == 0) return density * length * @exp(-h);
    const lo = @min(0, x);
    const hi = @min(@max(0, x), @min(h, h + x) + 60 - h);
    const n = 2000;
    var sum: f64 = 0;
    for (0..n + 1) |k| {
        const weight: f64 = if (k == 0 or k == n) 1 else if (k % 2 == 1) 4 else 2;
        sum += weight * @exp(-(h + lo + (hi - lo) * @as(f64, @floatFromInt(k)) / n));
    }
    return density * length / @abs(x) * sum * (hi - lo) / (3 * n);
}

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}

fn luminance(t: [4]f16) f32 {
    return 0.2126 * @as(f32, t[0]) + 0.7152 * @as(f32, t[1]) + 0.0722 * @as(f32, t[2]);
}
