const std = @import("std");
const bagel = @import("bagel");
const gpu = bagel.gpu;
const math = @import("math");
const format = @import("world_format");
const shallow_waves = @import("world_format").shallow_waves;
const surface = @import("surface.zig");
const live_water = @import("live.zig");
const Live = live_water.Live;
const plunge = @import("plunge.zig");
const View = bagel.View;

pub const Settings = struct {
    pub const Plunge = plunge.Settings;

    level: f32 = 0,
    cascade: ?@import("cascade.zig").Settings = null,
    plunge: ?plunge.Settings = null,
    wind_speed: f32 = 5,
    wind_direction: f32 = 0,
    fetch: f32 = 4000,
    swell: f32 = 0.2,
    period: f32 = 5,
    parcels: u32 = 0,
    fine: u32 = 1,
    tide: f32 = 0.2,
    medium: surface.Medium = .{ .absorption = .{ 0.35, 0.07, 0.05 }, .scattering = .{ 0.02, 0.03, 0.035 } },
    silt: surface.Medium = .{ .absorption = .{ 0.1, 0.25, 0.65 }, .scattering = .{ 2.6, 2.1, 1.4 } },

    pub fn wind(s: Settings) [2]f32 {
        return .{ s.wind_speed * @cos(s.wind_direction), s.wind_speed * @sin(s.wind_direction) };
    }

    pub fn hides(s: Settings) f32 {
        const lost = @reduce(.Min, @as(@Vector(3, f32), s.medium.absorption) + @as(@Vector(3, f32), s.medium.scattering));
        return s.level - @log(2.0) / (2 * @max(lost, 1e-6));
    }
};

test "murky water hides the ground sooner than clear" {
    const clear: Settings = .{ .level = 3 };
    const murky: Settings = .{ .level = 3, .medium = .{ .absorption = .{ 2, 1.6, 1.8 }, .scattering = .{ 0.4, 0.4, 0.4 } } };
    try std.testing.expectApproxEqAbs(@as(f32, 3 - 0.1733), murky.hides(), 0.001);
    try std.testing.expect(clear.hides() < 3 - 4);
}

pub const wave_count = 84;
const gravity = math.gravity;
const tension = 7.4e-5;
const shortest = 0.031;
const earth_radius = 6.36e6;
const tiled = 14;
const band = 9;
const tile = 32;
const fine_tile = 4;
const tile_texels = 512;

pub const Uniform = extern struct {
    waves: [wave_count][4]f32,
    variance: [4]f32,
    map: [4]f32,
    shore: [4]f32,
    grid: [4]f32,
    tile: [4]f32,
    mesh: [4]f32,
    plunge: plunge.Uniform,
    silt_absorption: [4]f32,
    silt_scattering: [4]f32,
};

const lot = 16;
const rings = [3]f32{ 90, 600, 110 };
const cell_px = 6;
const most_lots = 128;
const map_side = 1024;

const Mesh = struct {
    step: f32,
    lots: [2]u32,
    finer: f32,
    closed: bool,

    fn of(view: @FieldType(View, "lod"), span: f32, fine: u32) Mesh {
        const wanted = @as(f32, @floatFromInt(fine)) * std.math.tau * view.proj_px / (cell_px * view.threshold_px * lot);
        const turn = @ceil(std.math.clamp(wanted, 64, (most_lots - 4) * std.math.tau / @max(span, 0.01)));
        const step = std.math.tau / (turn * lot);
        const finer = @log(160.0 / 6.0) / (rings[1] * step);
        const across = @min(@ceil(span / (step * lot)) + 3, turn);
        return .{ .step = step, .lots = .{ @trunc(across), @ceil(finer * (rings[0] + rings[1] + rings[2]) / lot) }, .finer = finer, .closed = across == turn };
    }
};

pub const Wave = struct { k: [2]f64, amplitude: f64, speed: f64, phase: f64 };

/// JONSWAP (Hasselmann et al. 1973).
pub fn waves(s: Settings) [wave_count]Wave {
    var out: [wave_count]Wave = undefined;
    var rng = std.Random.DefaultPrng.init(29);
    const random = rng.random();
    const u: f64 = @max(s.wind_speed, 0.3);
    const fetch: f64 = @max(s.fetch, 10);
    const peak = 22 * std.math.cbrt(gravity * gravity / (u * fetch));
    const alpha = 0.076 * std.math.pow(f64, u * u / (fetch * gravity), 0.22);
    const first = 0.45 * peak * peak / gravity;
    const step = @log(std.math.tau / shortest / first) / wave_count;
    for (&out, 0..) |*w, i| {
        const k = first * @exp(step * (@as(f64, @floatFromInt(i)) + 0.15 + 0.7 * random.float(f64)));
        const wide = std.math.clamp(0.35 + 0.16 * @log(k / (peak * peak / gravity)), 0.3, 1);
        const a = s.wind_direction + std.math.clamp(random.floatNorm(f64), -2, 2) * wide;
        var number: [2]f64 = .{ k * @cos(a), k * @sin(a) };
        const side: f64 = if (i < tiled + 4 * band) tile else fine_tile;
        if (i >= tiled) for (&number) |*n| {
            n.* = @round(n.* * side / std.math.tau) * std.math.tau / side;
        };
        const speed = @sqrt(gravity * k + tension * k * k * k);
        const f = @sqrt(gravity * k);
        const width: f64 = if (f < peak) 0.07 else 0.09;
        const near = @exp(-0.5 * std.math.pow(f64, (f - peak) / (width * peak), 2));
        const density = alpha * gravity * gravity / std.math.pow(f64, f, 5) * @exp(-1.25 * std.math.pow(f64, peak / f, 4)) * std.math.pow(f64, 3.3, near) * 0.5 * @sqrt(gravity / k);
        w.* = .{ .k = number, .amplitude = @sqrt(2 * density * k * step), .speed = speed, .phase = std.math.tau * random.float(f64) };
    }
    std.mem.sort(Wave, out[tiled..][0 .. 4 * band], {}, longer);
    std.mem.sort(Wave, out[tiled + 4 * band ..], {}, longer);
    return out;
}

fn longer(_: void, a: Wave, b: Wave) bool {
    return std.math.hypot(a.k[0], a.k[1]) < std.math.hypot(b.k[0], b.k[1]);
}

fn variance(all: [wave_count]Wave, wind: f64) [3]f64 {
    var v: [3]f64 = @splat(0);
    for (all) |w| {
        const a = 0.5 * w.amplitude * w.amplitude;
        v[0] += a * w.k[0] * w.k[0];
        v[1] += a * w.k[1] * w.k[1];
        v[2] += a * w.k[0] * w.k[1];
    }
    const rest = @max(0.003 + 0.00512 * wind - v[0] - v[1], 0.1 * (v[0] + v[1]));
    return .{ v[0] + rest / 2, v[1] + rest / 2, v[2] };
}

/// The eikonal equation by fast sweeping (Zhao 2005).
pub fn arrivals(allocator: std.mem.Allocator, depth: []const f32, side: usize, cell: f32) ![]f32 {
    const none = 1000;
    const t = try allocator.alloc(f32, depth.len);
    for (t, depth) |*v, d| v.* = if (d <= 0) 0 else none;
    for (0..8) |sweep| for (0..side) |j| for (0..side) |i| {
        const x = if (sweep & 1 == 0) i else side - 1 - i;
        const z = if (sweep & 2 == 0) j else side - 1 - j;
        const at = z * side + x;
        if (depth[at] <= 0) continue;
        const a = @min(if (x > 0) t[at - 1] else none, if (x + 1 < side) t[at + 1] else none);
        const b = @min(if (z > 0) t[at - side] else none, if (z + 1 < side) t[at + side] else none);
        const slow = cell / shallow_waves.speed(depth[at]);
        const met = if (@abs(a - b) >= slow) @min(a, b) + slow else 0.5 * (a + b + @sqrt(2 * slow * slow - (a - b) * (a - b)));
        t[at] = @min(t[at], met);
    };
    return t;
}

fn seen(ground: format.Ground, level: f32, eye: math.Vec3, from: f32, to: f32) bool {
    const end = ground.origin + ground.spacing * @as(f32, @floatFromInt(ground.n - 1));
    const directions = 48;
    for (0..directions + 1) |i| {
        const a = from + (to - from) * @as(f32, @floatFromInt(i)) / directions;
        var highest: f32 = -std.math.inf(f32);
        var r: f32 = 0.5;
        while (true) : (r += 2 + 0.01 * r) {
            const x = eye[0] + r * @cos(a);
            const z = eye[2] + r * @sin(a);
            const in = x > ground.origin and x < end and z > ground.origin and z < end;
            const h = if (in) ground.height(x, z) else level - 1;
            if (h < level and (level - eye[1]) / r >= highest) return true;
            if (!in) {
                if (0 >= highest) return true;
                break;
            }
            highest = @max(highest, (h - eye[1]) / r);
        }
    }
    return false;
}

pub const Sea = struct {
    settings: Settings,
    throws: bool,
    waves: [wave_count]Wave,
    variance: [3]f64,
    ground: format.Ground,
    plunge: plunge.Uniform = .{},
    on: bool = true,
    visible: bool = false,
    uniform: gpu.Buffer,
    medium: gpu.Buffer,
    shore_map: gpu.Texture,
    speckle: gpu.Texture,
    indices: gpu.Buffer,
    args: gpu.Buffer,
    pipelines: [2]gpu.RenderPipeline,
    spray_pipelines: [2]gpu.RenderPipeline,
    grid_pipelines: [2]gpu.RenderPipeline,
    grid_sampler: gpu.Sampler,
    bands: gpu.Texture,
    fine_bands: gpu.Texture,
    bands_sampler: gpu.Sampler,
    bands_pipeline: gpu.RenderPipeline,
    fine_pipeline: gpu.RenderPipeline,
    bands_group: gpu.BindGroup,

    const own_bindings = [_]gpu.Binding{ .uniform, .uniform, .uniform, .texture, .texture, .texture, .texture, .texture, .texture, .sampler, .uniform, .texture, .texture, .texture, .texture, .texture, .texture, .texture };

    pub const Target = struct {
        grid: gpu.Texture,
        moved: gpu.Texture,
        depth: gpu.Texture,
        grid_group: gpu.BindGroup,
        group: ?gpu.BindGroup = null,
        spray_group: ?gpu.BindGroup = null,
    };

    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, ground: format.Ground, settings: Settings) !Sea {
        if (settings.cascade) |c| _ = try c.flight(settings.level);
        var index: [lot * lot][6]u32 = undefined;
        for (&index, 0..) |*cell, i| {
            const a: u32 = @intCast(i / lot * (lot + 1) + i % lot);
            const b = a + lot + 1;
            cell.* = .{ a, b, a + 1, a + 1, b, b + 1 };
        }
        const indices = try d.createBuffer(.{ .size = @sizeOf(@TypeOf(index)), .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(indices, 0, std.mem.asBytes(&index));
        const args = try d.createBuffer(.{ .size = 20, .usage = .{ .indirect = true, .copy_dst = true } });
        var pipelines: [2]gpu.RenderPipeline = undefined;
        var spray_pipelines: [2]gpu.RenderPipeline = undefined;
        inline for (.{ "", "_weather" }, 0..) |suffix, i| {
            const code: []const u8 = if (settings.parcels > 0) @embedFile("shaders/sea" ++ suffix ++ "_throws") else @embedFile("shaders/sea" ++ suffix);
            pipelines[i] = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(code),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                .depth = .{ .compare = .always, .write = true },
                .cull_mode = .none,
                .bindings = if (settings.parcels > 0) &(own_bindings ++ [_]gpu.Binding{ .texture, .texture, .texture, .texture } ++ bagel.light_bindings) else &(own_bindings ++ bagel.light_bindings),
            });
            spray_pipelines[i] = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/spray" ++ suffix)),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                .cull_mode = .none,
                .blend = .over,
                .bindings = &([_]gpu.Binding{ .uniform, .storage, .texture } ++ bagel.light_bindings),
            });
        }
        const all = waves(settings);
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        const side: u32 = @intCast(mapSide(ground));
        const shore_map = try d.createTexture(.{ .width = side, .height = side, .format = .rgba16_float, .usage = .{ .sampled = true, .copy_dst = true } });
        try writeShoreMap(d, allocator, shore_map, ground, settings.level);
        const speckle = try d.createTexture(.{ .width = speckle_side, .height = speckle_side, .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
        const chances = try allocator.alloc(u8, 4 * speckle_side * speckle_side);
        defer allocator.free(chances);
        var chance: std.Random.DefaultPrng = .init(1);
        chance.random().bytes(chances);
        d.writeTexture(speckle, 0, 0, chances);
        var band_pipelines: [2]gpu.RenderPipeline = undefined;
        inline for (&band_pipelines, .{ "", "_fine" }) |*p, suffix| p.* = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/seabands" ++ suffix)),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .cull_mode = .none,
            .bindings = &.{.uniform},
        });
        var grid_pipelines: [2]gpu.RenderPipeline = undefined;
        inline for (&grid_pipelines, .{ "", "_throws" }) |*p, suffix| p.* = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/seagrid" ++ suffix)),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rg16_float,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .none,
            .bindings = &.{ .uniform, .uniform, .texture, .sampler, .uniform, .texture, .texture, .texture },
        });
        const bands: gpu.TextureDesc = .{ .width = tile_texels, .height = tile_texels, .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } };
        return .{
            .bands = try d.createTexture(bands),
            .fine_bands = try d.createTexture(bands),
            .bands_sampler = try d.createSampler(.{}),
            .bands_pipeline = band_pipelines[0],
            .fine_pipeline = band_pipelines[1],
            .bands_group = try d.createBindGroup(band_pipelines[0], &.{.{ .buffer = uniform }}),
            .settings = settings,
            .throws = settings.parcels > 0,
            .waves = all,
            .variance = variance(all, settings.wind_speed),
            .ground = ground,
            .uniform = uniform,
            .medium = try d.createBuffer(.{ .size = @sizeOf(surface.Uniform), .usage = .{ .uniform = true, .copy_dst = true } }),
            .shore_map = shore_map,
            .speckle = speckle,
            .indices = indices,
            .args = args,
            .pipelines = pipelines,
            .spray_pipelines = spray_pipelines,
            .grid_pipelines = grid_pipelines,
            .grid_sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
        };
    }

    pub fn set(self: *Sea, d: *gpu.Device, allocator: std.mem.Allocator, new: ?Settings) !void {
        if (new) |s| if (s.cascade) |c| {
            _ = try c.flight(s.level);
        };
        self.on = new != null;
        const settings = new orelse return;
        if (settings.level != self.settings.level) try writeShoreMap(d, allocator, self.shore_map, self.ground, settings.level);
        self.settings = settings;
        self.waves = waves(settings);
        self.variance = variance(self.waves, settings.wind_speed);
    }

    pub fn target(self: *const Sea, d: *gpu.Device, size: [2]u32, view: gpu.Buffer, live: *const Live) !Target {
        const desc: gpu.TextureDesc = .{ .width = size[0], .height = size[1], .format = .depth32_float, .usage = .{ .render_target = true, .sampled = true } };
        return .{
            .grid = try d.createTexture(desc),
            .moved = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rg16_float, .usage = .{ .render_target = true, .sampled = true } }),
            .depth = try d.createTexture(desc),
            .grid_group = try d.createBindGroup(self.grid_pipelines[0], &.{ .{ .buffer = view }, .{ .buffer = self.uniform }, .{ .texture = self.shore_map }, .{ .sampler = self.grid_sampler }, .{ .buffer = live.uniform }, .{ .texture = live.shape }, .{ .texture = live.flow }, .{ .texture = live.way } }),
        };
    }

    pub fn light(self: *const Sea, d: *gpu.Device, t: *Target, view: gpu.Buffer, under: bagel.Scene, live: *const Live, lights: bagel.Lighting) !void {
        t.spray_group = try d.createBindGroup(self.spray_pipelines[0], &([_]gpu.Resource{ .{ .buffer = view }, .{ .buffer = live.spray }, .{ .texture = t.depth } } ++ lights.resources()));
        const own = [_]gpu.Resource{
            .{ .buffer = view },         .{ .buffer = self.medium },     .{ .buffer = self.uniform }, .{ .texture = under.colour },    .{ .texture = under.depth },
            .{ .texture = t.grid },      .{ .texture = self.shore_map }, .{ .texture = self.bands },  .{ .texture = self.fine_bands }, .{ .sampler = self.bands_sampler },
            .{ .buffer = live.uniform }, .{ .texture = live.shape },     .{ .texture = live.flow },   .{ .texture = live.way },        .{ .texture = live.nets },
            .{ .texture = live.foam },   .{ .texture = self.speckle },   .{ .texture = t.moved },
        };
        var lace: [3]gpu.Resource = @splat(.{ .texture = live.none });
        if (live.lace) |l| for (&lace, l.maps) |*r, map| {
            r.* = .{ .texture = map };
        };
        t.group = try d.createBindGroup(self.pipelines[0], if (self.throws) &(own ++ [_]gpu.Resource{ .{ .texture = live.moves orelse live.none }, lace[0], lace[1], lace[2] } ++ lights.resources()) else &(own ++ lights.resources()));
    }

    pub fn prepare(self: *Sea, d: *gpu.Device, view: View, time: f64, moving: bool) bool {
        const s = self.settings;
        const eye = view.lod.eye;
        const from, const span = sweep(view);
        self.visible = self.on and seen(self.ground, s.level, eye, from, from + span);
        const mesh: Mesh = .of(view.lod, span, s.fine);
        d.writeBuffer(self.args, 0, std.mem.asBytes(&[5]u32{ 6 * lot * lot, mesh.lots[0] * mesh.lots[1], 0, 0, 0 }));
        const step = mesh.step;
        var u: Uniform = .{
            .waves = undefined,
            .variance = .{ @floatCast(self.variance[0]), @floatCast(self.variance[1]), @floatCast(self.variance[2]), std.math.tau / shortest },
            .map = undefined,
            .shore = undefined,
            .grid = .{ (@floor(from / step) - lot) * step, step, 1.5 * @sqrt(2 * earth_radius * @max(eye[1] - s.level, 0.5)) + 2000, if (moving) 1 else 0 },
            .tile = .{ @mod(eye[0], tile), @mod(eye[2], tile), s.tide, 0 },
            .mesh = .{ mesh.finer, @floatFromInt(mesh.lots[0]), if (mesh.closed) 0 else 1, 0 },
            .plunge = if (s.plunge != null) self.plunge else .{},
            .silt_absorption = s.silt.absorption ++ [1]f32{0},
            .silt_scattering = s.silt.scattering ++ [1]f32{0},
        };
        const near = self.state(time);
        u.map = near.map;
        u.shore = near.shore;
        for (&u.waves, self.waves) |*to, w| to.* = .{
            @floatCast(w.k[0]),
            @floatCast(w.k[1]),
            @floatCast(w.amplitude),
            @floatCast(@mod(w.k[0] * eye[0] + w.k[1] * eye[2] - w.speed * time + w.phase, std.math.tau)),
        };
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&u));
        d.writeBuffer(self.medium, 0, std.mem.asBytes(&surface.Uniform.of(s.medium, @floatCast(time), moving)));
        return self.visible;
    }

    pub fn state(self: *const Sea, time: f64) live_water.SeaState {
        const s = self.settings;
        return .{
            .map = .{ self.ground.origin, 1 / (self.ground.spacing * @as(f32, @floatFromInt(self.ground.n - 1))), if (self.on) s.level else -1e6, earth_radius },
            .shore = .{ @floatCast(@mod(time, 4096 * @as(f64, s.period))), s.period, s.swell, 0.6 * s.swell },
            .tide = s.tide,
            .wind = s.wind(),
            .throws = s.parcels > 0,
        };
    }

    fn sweep(view: View) [2]f32 {
        const down: math.Vec3 = .{ 0, -1, 0 };
        for (view.lod.planes) |p| {
            if (math.dot(math.xyz(p), down) < 0) break;
        } else return .{ 0, std.math.tau };
        const f = view.ray[2];
        const ahead = std.math.atan2(f[2], f[0]);
        var most: f32 = 0;
        for ([_]f32{ -1, 1 }) |x| for ([_]f32{ -1, 1 }) |y| {
            const r = f + view.ray[0] * @as(math.Vec3, @splat(x)) + view.ray[1] * @as(math.Vec3, @splat(y));
            const a = std.math.atan2(r[2], r[0]) - ahead;
            most = @max(most, @abs(std.math.atan2(@sin(a), @cos(a))));
        };
        return .{ ahead - most, 2 * most };
    }

    pub fn drawWaves(self: *const Sea, frame: *gpu.Frame, t: Target) void {
        if (self.visible) for ([_]gpu.Texture{ self.bands, self.fine_bands }, [_]gpu.RenderPipeline{ self.bands_pipeline, self.fine_pipeline }) |to, pipeline| {
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = to } });
            pass.setPipeline(pipeline);
            pass.setBindGroup(self.bands_group);
            pass.draw(3, 1);
            pass.end();
        };
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = t.moved, .clear = .{ 0, 0, 0, 0 } }, .depth = .{ .texture = t.grid } });
        if (self.visible) {
            pass.setPipeline(self.grid_pipelines[@intFromBool(self.settings.parcels > 0)]);
            pass.setBindGroup(t.grid_group);
            pass.setIndexBuffer(self.indices);
            pass.drawIndexedIndirect(self.args, 0);
        }
        pass.end();
    }

    pub fn draw(self: *const Sea, pass: *gpu.RenderPass, t: Target, weather: bool) void {
        pass.setPipeline(self.pipelines[@intFromBool(weather)]);
        pass.setBindGroup(t.group.?);
        pass.draw(3, 1);
    }

    pub fn drawSpray(self: *const Sea, frame: *gpu.Frame, scene: gpu.Texture, t: Target, weather: bool, clumps: u32) void {
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = scene, .load = .load } });
        pass.setPipeline(self.spray_pipelines[@intFromBool(weather)]);
        pass.setBindGroup(t.spray_group.?);
        pass.draw(3 * clumps, 1);
        pass.end();
    }
};

fn mapSide(ground: format.Ground) usize {
    return @min(ground.n, map_side);
}

const speckle_side = 256;

fn writeShoreMap(d: *gpu.Device, allocator: std.mem.Allocator, map: gpu.Texture, ground: format.Ground, level: f32) !void {
    const side = mapSide(ground);
    const cell = ground.spacing * @as(f32, @floatFromInt(ground.n - 1)) / @as(f32, @floatFromInt(side));
    const depth = try allocator.alloc(f32, side * side);
    defer allocator.free(depth);
    for (depth, 0..) |*v, i| {
        const x = ground.origin + (@as(f32, @floatFromInt(i % side)) + 0.5) * cell;
        const z = ground.origin + (@as(f32, @floatFromInt(i / side)) + 0.5) * cell;
        v.* = level - ground.height(x, z);
    }
    const t = try arrivals(allocator, depth, side, cell);
    defer allocator.free(t);
    const texels = try allocator.alloc([4]f16, side * side);
    defer allocator.free(texels);
    for (texels, 0..) |*out, i| {
        const x = i % side;
        const z = i / side;
        const gx = t[z * side + @min(x + 1, side - 1)] - t[z * side + (x -| 1)];
        const gz = t[@min(z + 1, side - 1) * side + x] - t[(z -| 1) * side + x];
        const l = @max(@sqrt(gx * gx + gz * gz), 1e-6);
        out.* = .{ @floatCast(@min(t[i], 60)), @floatCast(std.math.clamp(-depth[i], -500, 500)), @floatCast(gx / l), @floatCast(gz / l) };
    }
    d.writeTexture(map, 0, 0, std.mem.sliceAsBytes(texels));
}

const testing = std.testing;

test "the waves: as high as the wind and fetch say, longest first, along the wind" {
    const s: Settings = .{ .wind_speed = 6, .wind_direction = 1, .fetch = 4000 };
    const all = waves(s);
    var energy: f64 = 0;
    var along: f64 = 0;
    for (all) |w| {
        const k = std.math.hypot(w.k[0], w.k[1]);
        energy += 0.5 * w.amplitude * w.amplitude;
        along += 0.5 * w.amplitude * w.amplitude * (w.k[0] * @cos(1.0) + w.k[1] * @sin(1.0)) / k;
    }
    for ([_]f32{ 2, 3.2, 5, 6, 9, 14 }) |wind| {
        var last: f64 = 0;
        for (waves(.{ .wind_speed = wind, .wind_direction = 1, .fetch = 4000 }), 0..) |w, i| {
            const k = std.math.hypot(w.k[0], w.k[1]);
            const slack: f64 = if (i == tiled) std.math.pi / @as(f64, tile) * @sqrt(2.0) else if (i == tiled + 4 * band) std.math.pi / @as(f64, fine_tile) * @sqrt(2.0) else 0;
            try testing.expect(k >= last - slack);
            last = k;
        }
    }
    const height = 0.0016 * @sqrt(gravity * s.fetch) * s.wind_speed / gravity;
    try testing.expectApproxEqRel(height, 4 * @sqrt(energy), 0.25);
    try testing.expect(along > 0.7 * energy);
    const v = variance(all, 6);
    try testing.expect(v[0] > 0 and v[1] > 0 and v[2] * v[2] < v[0] * v[1]);
}

test "arrivals: time to a straight shore over an even bed is distance over speed, and round a corner too" {
    const side = 64;
    var depth: [side * side]f32 = undefined;
    for (&depth, 0..) |*d, i| d.* = if (i % side < 8) -1 else 1;
    const t = try arrivals(testing.allocator, &depth, side, 2);
    defer testing.allocator.free(t);
    const c = shallow_waves.speed(1);
    try testing.expectEqual(@as(f32, 0), t[20 * side + 7]);
    try testing.expectApproxEqRel(2 * 30 / c, t[20 * side + 37], 0.01);
}

test "the sea is seen over low land and past the world's end, not behind a wall" {
    var h: [65 * 65]f32 = undefined;
    for (&h, 0..) |*v, i| v.* = if (i % 65 < 40) 1 else -2;
    var g: format.Ground = .{ .n = 65, .spacing = 2, .origin = -64, .h = &h };
    const eye: math.Vec3 = .{ 0, 2.7, 0 };
    try testing.expect(seen(g, 0, eye, -0.2, 0.2));
    try testing.expect(seen(g, 0, eye, 3, 3.3));
    for (&h, 0..) |*v, i| if (i % 65 == 38) {
        v.* = 9;
    };
    g.h = &h;
    try testing.expect(!seen(g, 0, eye, -0.2, 0.2));
}

test "the grid follows the picture's pixels and the error allowed, and covers the view" {
    var view = View.init(.{ 2560, 1440 }, .{ 0, 2, 0 }, .{ 1, 2, 0 }, 1, 0.1).lod;
    var last: f32 = 0;
    for ([_]f32{ 1, 0.75, 0.5 }) |error_px| {
        view.threshold_px = error_px;
        const mesh: Mesh = .of(view, 1.6, 1);
        try std.testing.expect(mesh.finer > last);
        last = mesh.finer;
        for ([_]f32{ 0.3, 1.6, std.math.tau }) |span| {
            const m: Mesh = .of(view, span, 1);
            const wide = m.step * @as(f32, @floatFromInt(lot * m.lots[0]));
            try std.testing.expect(if (m.closed) @abs(wide - std.math.tau) < 1e-3 else wide - 3 * lot * m.step >= span - 1e-3);
            try std.testing.expect(m.closed == (span > 6));
            try std.testing.expect(m.lots[0] <= most_lots);
            const circle = std.math.tau / (m.step * lot);
            try std.testing.expectApproxEqAbs(@round(circle), circle, 1e-2);
            try std.testing.expect(@as(f32, @floatFromInt(m.lots[1] * lot)) >= m.finer * (rings[0] + rings[1] + rings[2]) - 0.1);
        }
    }
}

test "layouts match slangc's reflection" {
    inline for (.{ "metal", "spirv", "wgsl" }) |kind| {
        const reflection = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/sea/" ++ kind), .{});
        defer reflection.deinit();
        try bagel.expectLayout(Uniform, reflection.value, "sea");
    }
}
