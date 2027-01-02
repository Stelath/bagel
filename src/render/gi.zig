const std = @import("std");
const gpu = @import("../gpu.zig");
const steps = @import("../steps.zig");
const math = @import("math");
const shared = @import("shared.zig");
const Stage = @import("stage.zig").Stage;
const Quality = @import("stage.zig").Quality;
const Solids = @import("solids.zig").Solids;
const lighting = @import("lighting.zig");
const Lighting = lighting.Lighting;
const Bounced = lighting.Bounced;
const shadowmaps = @import("shadowmaps.zig");
const sky = @import("sky.zig");
const glazing = @import("glazing.zig");
const Ground = @import("ground.zig").Ground;
const Rooms = @import("rooms.zig").Rooms;
const Lookouts = @import("lookouts.zig").Lookouts;
const Rays = @import("rays.zig").Rays;
const BakedLight = @import("bakedlight.zig").BakedLight;

pub const level_count = 6;
pub const dims = [3]i32{ 64, 32, 64 };
pub const cells = 64 * 32 * 64;
const accum_words = 8;
const list_capacity = 1 << 19;
const splat_threads = 65536;
const below = 12;
const slack = 1;
const light_columns = 1024;
const min_factor = 4;
const cones = 2;

const Tracing = struct {
    open: bool,
    raw: bool,
    rays: gpu.ComputePipeline,
    share: gpu.ComputePipeline,
    gather: gpu.RenderPipeline,
    gloss: gpu.RenderPipeline,
    gloss_filter: gpu.RenderPipeline,
    stats: gpu.RenderPipeline,
    smooth: gpu.RenderPipeline,
    finish: gpu.RenderPipeline,
    glazing: gpu.RenderPipeline,
    sun: gpu.RenderPipeline,
    air: gpu.ComputePipeline,

    fn init(d: *gpu.Device, open: bool, raw: bool) !Tracing {
        const grainy = if (steps.raw and raw) (if (open) @embedFile("shaders/gi_open_raw") else @embedFile("shaders/gi_rays_raw")) else null;
        const module = try d.createShaderModule(grainy orelse if (open) @embedFile("shaders/gi_open") else @embedFile("shaders/gi_rays"));
        const all = Clipmap.gather_bindings[0..Clipmap.gather_own].* ++ Rooms.bindings ++ Lookouts.bindings ++ Rays.bindings ++ [_]gpu.Binding{ .storage, .storage } ++ Clipmap.gather_bindings[Clipmap.gather_own..].* ++ shadowmaps.bindings;
        return .{
            .open = open,
            .raw = raw,
            .rays = try d.createComputePipeline(.{ .module = module, .entry = "cs_rays", .workgroup_size = 64, .bindings = &all }),
            .air = try d.createComputePipeline(.{ .module = module, .entry = "cs_air", .workgroup_size = 64, .bindings = &all }),
            .share = try d.createComputePipeline(.{ .module = module, .entry = "cs_share", .workgroup_size = 64, .bindings = &all }),
            .gather = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_main", .fragment_entry = "fs_gather", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all }),
            .gloss = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gloss", .fragment_entry = "fs_gloss", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all }),
            .gloss_filter = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gloss_filter", .fragment_entry = "fs_gloss_filter", .color_format = .rgba16_float, .cull_mode = .none, .bindings = Clipmap.gather_bindings[0..5] }),
            .stats = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gather", .fragment_entry = "fs_stats", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all }),
            .smooth = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_main", .fragment_entry = "fs_smooth", .color_format = .rgba16_float, .cull_mode = .none, .bindings = Clipmap.gather_bindings[0..4] }),
            .finish = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_finish", .fragment_entry = "fs_finish", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all }),
            .glazing = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_glazing", .fragment_entry = "fs_glazing", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all }),
            .sun = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_sun", .fragment_entry = "fs_sun", .color_format = null, .depth = .{ .compare = .always, .write = true }, .cull_mode = .none, .bindings = all[0 .. all.len - shadowmaps.bindings.len] }),
        };
    }
};

pub const Settings = struct {
    enabled: bool = true,
    baked: bool = true,
    screen_bounce: bool = false,
    irradiance_volume: bool = false,
    rooms: bool = false,
    ray_detail: ?f32 = null,
    scale: f32 = 1,
    rays: u32 = 2,
    leaf_folds: bool = false,
    bounce_stride: u32 = 2,
    indoors: Indoors = .{},
};

pub const Indoors = struct {
    stride: u32 = 3,
    tile: u32 = 16,
    turns: u32 = 2,
    rays: u32 = 1,
    lines: u32 = 1,
    ray_stride: u32 = 2,
};

pub const Mirrors = struct {
    bounce: *Clipmap,
    solids: *const Solids,
    light: Lighting,
    drawn: bool = false,

    pub fn pane(m: *const Mirrors, id: glazing.GlazingId) glazing.Glazing {
        return m.bounce.glazing.list()[id];
    }

    pub fn draw(m: *Mirrors, s: *const Stage, order: []const glazing.GlazingId, to: gpu.Texture) !void {
        if (m.drawn) return error.GlazingMirroredTwice;
        m.drawn = true;
        return m.bounce.mirrorGlazing(s, m.solids, m.light, order, to);
    }
};

pub const Hidden = struct { below: f32 };

pub const Clipmap = struct {
    pub const Counts = [level_count]u32;
    pub const max_contributors = list_capacity;

    settings: Settings = .{},
    light: Bounced,
    glazing: glazing.Layer,
    land: ?Rays.Land = null,
    grid: gpu.Buffer,
    probes: gpu.Buffer,
    probe_pipeline: gpu.ComputePipeline,
    probes_valid: bool = false,
    accum: gpu.Buffer,
    list: gpu.Buffer,
    uniforms: [level_count]gpu.Buffer,
    history: gpu.Texture = undefined,
    moments: ?[2]gpu.Texture = null,
    list_pipeline: gpu.ComputePipeline,
    splat_pipeline: gpu.ComputePipeline,
    inject_pipelines: [3]gpu.ComputePipeline,
    gather_pipeline: gpu.RenderPipeline,
    weather_pipelines: struct { inject: [3]gpu.ComputePipeline, gather: gpu.RenderPipeline },
    stats_pipeline: gpu.RenderPipeline,
    filter_pipeline: gpu.RenderPipeline,
    mist_pipeline: gpu.RenderPipeline,
    rooms: ?struct { near: Rooms, lookouts: Lookouts, rays: ?Rays = null, traced: ?struct { passes: Tracing, held: gpu.Buffer, given: gpu.Buffer, uniform: gpu.Buffer, light: [3]gpu.Texture } = null, gather: gpu.RenderPipeline, gloss: gpu.RenderPipeline, gloss_filter: gpu.RenderPipeline, reflected: gpu.Texture } = null,
    no_terrain: struct { uniform: gpu.Buffer, heights: gpu.Texture },
    groups: ?Groups = null,
    built: [level_count]?[3]i32 = @splat(null),
    stale: [level_count]bool = @splat(false),
    lit: ?struct { math.Vec3, [2]f32, math.Vec3 } = null,
    scale: f32 = 1,
    resweep: bool = true,
    next: usize = 0,
    last: ?struct { view_proj: math.Mat4, eye: math.Vec3, size: [2]u32, factor: u32, at: [2]i32 } = null,
    frame: u32 = 0,
    built_last: u32 = 0,
    builds: u64 = 0,
    furnace: ?struct { radiance: math.Vec3, albedo: bool } = null,
    cones: u32 = cones,
    baked: ?BakedLight = null,
    share: f32 = 0,

    const Groups = struct {
        instances: gpu.Buffer,
        terrain: gpu.Buffer,
        skyline: gpu.Texture,
        depth: gpu.Texture,
        movers: gpu.Buffer,
        list: [level_count]gpu.BindGroup,
        splat: [level_count]gpu.BindGroup,
        inject: [level_count][3]gpu.BindGroup,
        probes: gpu.BindGroup,
        gather: [2]gpu.BindGroup,
        rooms: [2]gpu.BindGroup,
        rays: [2]gpu.BindGroup,
        sun: [2]gpu.BindGroup,
        share: [2]gpu.BindGroup,
        held: [2]gpu.BindGroup,
        clean: [2][3]gpu.BindGroup,
        gloss: gpu.BindGroup,
        mirror: [2]gpu.BindGroup,
        stats: [2]gpu.BindGroup,
        filter: [2]gpu.BindGroup,
        mist: gpu.BindGroup,
    };

    pub fn init(d: *gpu.Device) !Clipmap {
        const build = try d.createShaderModule(@embedFile("shaders/gibuild"));
        const inject = try d.createShaderModule(@embedFile("shaders/giinject"));
        const gather = try d.createShaderModule(@embedFile("shaders/gi"));
        const storage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true };
        var c: Clipmap = .{
            .light = try .init(d),
            .glazing = try .init(d),
            .probes = try d.createBuffer(.{ .size = probe_count * 6 * 16, .usage = storage }),
            .probe_pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/irradiance")), .entry = "cs_main", .workgroup_size = 64, .bindings = &probe_bindings }),
            .grid = try d.createBuffer(.{ .size = level_count * cells * 16, .usage = storage }),
            .accum = try d.createBuffer(.{ .size = cells * accum_words * 4, .usage = storage }),
            .list = try d.createBuffer(.{ .size = (level_count + list_capacity) * 4, .usage = .{ .storage = true, .copy_dst = true, .copy_src = true } }),
            .uniforms = undefined,
            .list_pipeline = try d.createComputePipeline(.{ .module = build, .entry = "cs_list", .workgroup_size = 64, .bindings = build_bindings[0..6] }),
            .splat_pipeline = try d.createComputePipeline(.{ .module = build, .entry = "cs_splat", .workgroup_size = 64, .bindings = &build_bindings }),
            .inject_pipelines = undefined,
            .gather_pipeline = try d.createRenderPipeline(.{ .module = gather, .vertex_entry = "vs_gather", .fragment_entry = "fs_gather", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &gather_bindings }),
            .weather_pipelines = .{ .inject = undefined, .gather = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/gi_weather")), .vertex_entry = "vs_gather", .fragment_entry = "fs_gather", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &gather_bindings }) },
            .stats_pipeline = try d.createRenderPipeline(.{ .module = gather, .vertex_entry = "vs_gather", .fragment_entry = "fs_stats", .color_format = .rgba16_float, .cull_mode = .none, .bindings = gather_bindings[0..6] }),
            .filter_pipeline = try d.createRenderPipeline(.{ .module = gather, .vertex_entry = "vs_filter", .fragment_entry = "fs_filter", .color_format = .rgba16_float, .cull_mode = .none, .bindings = gather_bindings[0..3] }),
            .mist_pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/mist_weather")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &([_]gpu.Binding{ .uniform, .texture, .uniform, .storage } ++ sky.bindings ++ shadowmaps.bindings) }),
            .no_terrain = .{
                .uniform = try d.createBuffer(.{ .size = @sizeOf(Ground.Uniform), .usage = .{ .uniform = true, .copy_dst = true } }),
                .heights = try d.createTexture(.{ .width = 1, .height = 1, .format = .r16_uint, .usage = .{ .sampled = true, .copy_dst = true } }),
            },
        };
        const inject_weather = try d.createShaderModule(@embedFile("shaders/giinject_weather"));
        for (&c.inject_pipelines, &c.weather_pipelines.inject, [_][:0]const u8{ "cs_inject", "cs_bounce", "cs_commit" }, [_]usize{ inject_bindings.len, inject_bindings.len - 3, 3 }) |*p, *w, entry, n| {
            p.* = try d.createComputePipeline(.{ .module = inject, .entry = entry, .workgroup_size = 64, .bindings = inject_bindings[0..n] });
            w.* = try d.createComputePipeline(.{ .module = inject_weather, .entry = entry, .workgroup_size = 64, .bindings = inject_bindings[0..n] });
        }
        for (&c.uniforms) |*u| u.* = try d.createBuffer(.{ .size = @sizeOf(shared.Gi), .usage = .{ .uniform = true, .copy_dst = true } });
        d.writeBuffer(c.no_terrain.uniform, 0, std.mem.asBytes(&std.mem.zeroes(Ground.Uniform)));
        d.writeTexture(c.no_terrain.heights, 0, 0, &.{ 0, 0 });
        const zeroes = try std.heap.page_allocator.alloc(u8, cells * accum_words * 4);
        defer std.heap.page_allocator.free(zeroes);
        @memset(zeroes, 0);
        d.writeBuffer(c.accum, 0, zeroes);
        return c;
    }

    const build_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage };
    const inject_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .uniform, .texture } ++ sky.bindings ++ shadowmaps.bindings;
    const probe_count = cells / 8;
    const probe_bindings = [_]gpu.Binding{ .uniform, .storage, .storage } ++ sky.bindings;
    const gather_own = 13;
    const gather_bindings = [_]gpu.Binding{ .texture, .uniform, .texture, .uniform, .texture, .texture, .storage, .storage, .storage, .storage, .texture, .texture, .storage } ++ sky.bindings;

    pub fn restart(c: *Clipmap, _: *gpu.Device) void {
        c.built = @splat(null);
        c.stale = @splat(false);
        c.lit = null;
        c.resweep = true;
        c.next = 0;
        c.last = null;
        c.frame = 0;
        c.probes_valid = false;
        if (c.rooms) |*rooms| rooms.near.reset();
    }

    pub fn setQuality(c: *Clipmap, quality: Quality) void {
        c.settings.bounce_stride = switch (quality) {
            .fast => 4,
            .high, .balanced => 3,
            else => 2,
        };
        c.settings.indoors = switch (quality) {
            .ultra => .{ .stride = 2, .tile = 8, .turns = 1, .rays = 4, .lines = 4, .ray_stride = 1 },
            .native, .fast => .{ .stride = 4, .tile = 24 },
            else => .{},
        };
    }

    pub fn deinit(c: *Clipmap, _: *gpu.Device, allocator: std.mem.Allocator) void {
        if (c.rooms) |*x| if (x.rays) |*rays| rays.deinit(allocator);
    }

    pub fn invalidate(c: *Clipmap) void {
        c.stale = @splat(true);
        if (c.rooms) |*r| r.near.reset();
    }

    pub fn moved(c: *Clipmap, m: Solids.Moved) void {
        if (m.voxels) c.stale = @splat(true);
        if (c.rooms) |*r| for (m.spheres) |s| r.near.touch(.{ s[0], s[1], s[2] }, s[3]);
    }

    pub fn lay(c: *Clipmap, allocator: std.mem.Allocator, land: ?Rays.Land) void {
        c.land = land;
        if (c.rooms) |*x| if (x.rays) |*rays| {
            rays.deinit(allocator);
            x.rays = null;
        };
    }

    pub fn draw(c: *Clipmap, s: *const Stage, solids: *const Solids, light: Lighting, ground: ?Ground, hides: f32) !void {
        const d = s.device;
        const frame = s.frame;
        const allocator = s.allocator;
        const view = s.view;
        const e = s.environment;
        c.built_last = 0;
        if (!c.settings.enabled) {
            c.last = null;
            d.writeBuffer(c.light.uniform, 0, std.mem.asBytes(&std.mem.zeroes(shared.Gi)));
            return;
        }
        if (c.moments == null) {
            const desc: gpu.TextureDesc = .{ .width = Bounced.size[0], .height = Bounced.size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } };
            c.history = try d.createTexture(desc);
            c.moments = .{ try d.createTexture(desc), try d.createTexture(desc) };
        }
        const open = !c.settings.rooms and c.settings.rays > 0 and @import("build_options").gpu == .vulkan and d.supportsRays();
        const raw = s.guides;
        if ((c.settings.rooms or open) and c.rooms == null) {
            const bindings = gather_bindings[0..gather_own].* ++ Rooms.bindings ++ Lookouts.bindings ++ gather_bindings[gather_own..].*;
            const module = try d.createShaderModule(@embedFile("shaders/gi_rooms"));
            c.rooms = .{
                .near = try .init(d),
                .lookouts = try .init(d),
                .gather = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gather", .fragment_entry = "fs_gather", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &bindings }),
                .gloss = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gloss", .fragment_entry = "fs_gloss", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &bindings }),
                .gloss_filter = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gloss_filter", .fragment_entry = "fs_gloss_filter", .color_format = .rgba16_float, .cull_mode = .none, .bindings = gather_bindings[0..2] }),
                .reflected = try d.createTexture(.{ .width = Bounced.size[0], .height = Bounced.size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }),
            };
            if (@import("build_options").gpu == .vulkan and c.settings.rays > 0 and d.supportsRays()) {
                const half: gpu.TextureDesc = .{ .width = Bounced.size[0] / 2, .height = Bounced.size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } };
                c.rooms.?.traced = .{
                    .passes = try .init(d, open, raw),
                    .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Gi), .usage = .{ .uniform = true, .copy_dst = true } }),
                    .light = .{ try d.createTexture(half), try d.createTexture(half), try d.createTexture(half) },
                    .held = try d.createBuffer(.{ .size = 2 * (Bounced.size[0] / 2) * Bounced.size[1] * Rays.held_size, .usage = .{ .storage = true, .copy_dst = true } }),
                    .given = try d.createBuffer(.{ .size = (Bounced.size[0] / 2) * Bounced.size[1] * 8, .usage = .{ .storage = true, .copy_dst = true } }),
                };
            }
            c.groups = null;
        }
        if (@import("build_options").gpu == .vulkan) if (c.rooms) |*x| if (x.traced) |*y| if (y.passes.open != open or y.passes.raw != raw) {
            if (y.passes.open != open) {
                if (x.rays) |*old| old.deinit(allocator);
                x.rays = null;
            }
            y.passes = try .init(d, open, raw);
            c.groups = null;
        };
        try c.bind(s, solids, light, ground);
        const groups = c.groups.?;
        const size = s.size;
        const factor = c.spacing(size);
        const texels: [2]u32 = .{ std.math.divCeil(u32, size[0], factor) catch unreachable, std.math.divCeil(u32, size[1], factor) catch unreachable };
        const eye = s.unjittered.lod.eye;
        if (c.share == 1) return c.drawBaked(s, solids, light);
        const lit: @TypeOf(c.lit.?) = .{ e.sunDirection(), light.sky.clouds, e.sky_tint * @as(math.Vec3, @splat(e.sky_light)) };
        const relit = c.lit == null or !std.meta.eql(c.lit.?, lit);
        if (relit) c.stale = @splat(true);
        c.lit = lit;
        const weather = s.weather;
        if (c.scale != c.settings.scale) {
            c.scale = c.settings.scale;
            c.built = @splat(null);
            c.resweep = true;
        }

        var wanted: [level_count][3]i32 = undefined;
        for (&wanted, c.built, 0..) |*w, built, level| {
            const side = c.scale * @as(f32, @floatFromInt(@as(u32, 1) << @intCast(level)));
            inline for (0..3) |k| w[k] = @as(i32, @intFromFloat(@floor(eye[k] / side))) - (if (k == 1) below else @divExact(dims[k], 2));
            if (built) |b| if (@reduce(.And, @abs(@as(@Vector(3, i32), w.*) - @as(@Vector(3, i32), b)) <= @as(@Vector(3, u32), @splat(slack)))) {
                w.* = b;
            };
        }
        var picks: [level_count]usize = undefined;
        var count: usize = 0;
        if (c.built[level_count - 1] == null) {
            for (&picks, 0..) |*p, i| p.* = level_count - 1 - i;
            count = level_count;
        } else for (0..level_count) |i| {
            const level = (c.next + i) % level_count;
            if (c.stale[level] or !std.meta.eql(c.built[level].?, wanted[level])) {
                picks[0] = level;
                count = 1;
                c.next = level + 1;
                break;
            }
        }

        var g = std.mem.zeroes(shared.Gi);
        g.planes = @bitCast(view.lod.planes);
        g.furnace = if (c.furnace) |f| .{ f.radiance[0], f.radiance[1], f.radiance[2], if (f.albedo) 2 else 1 } else @splat(0);
        g.bounce = 1;
        g.ground = @intFromBool(ground != null);
        g.cones = c.cones;
        g.cell = .{ c.scale, 1 / c.scale, 0, hides };
        if (count == level_count) d.writeBuffer(c.list, 0, &std.mem.zeroes([level_count * 4]u8)) else if (count == 1) d.writeBuffer(c.list, @as(u64, picks[0]) * 4, &std.mem.zeroes([4]u8));
        for (picks[0..count]) |level| {
            for (c.built, &g.origin) |b, *o| o.* = if (b) |x| .{ x[0], x[1], x[2], 1 } else @splat(0);
            const old = c.built[level];
            g.old_origin = if (old != null and !c.stale[level]) .{ old.?[0], old.?[1], old.?[2], 1 } else @splat(0);
            g.origin[level] = .{ wanted[level][0], wanted[level][1], wanted[level][2], 1 };
            g.level = @intCast(level);
            d.writeBuffer(c.uniforms[level], 0, std.mem.asBytes(&g));
            const instances = solids.activeCount();
            if (instances > 0) {
                dispatch(s, "gi list", c.list_pipeline, groups.list[level], std.math.divCeil(u32, instances, 64) catch unreachable);
                dispatch(s, "gi splat", c.splat_pipeline, groups.splat[level], splat_threads / 64);
            }
            for (if (weather) c.weather_pipelines.inject else c.inject_pipelines, groups.inject[level], [_][]const u8{ "gi inject", "gi bounce", "gi commit" }) |p, group, name| dispatch(s, name, p, group, cells / 64);
            c.built[level] = wanted[level];
            c.stale[level] = false;
        }
        if (count == level_count and c.resweep) {
            c.resweep = false;
            c.stale = @splat(true);
        }
        c.built_last = @intCast(count);
        c.builds += count;

        for (c.built, &g.origin) |b, *o| o.* = if (b) |x| .{ x[0], x[1], x[2], 1 } else @splat(0);
        g.old_origin = @splat(0);
        g.size = .{ @floatFromInt(texels[0]), @floatFromInt(texels[1]) };
        g.scene = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) };
        g.factor = factor;
        g.jitter = s.jitter;
        g.screen_bounce = @intFromBool(c.settings.screen_bounce);
        if (c.settings.screen_bounce and c.settings.bounce_stride < 4) g.cones = @max(g.cones, 4);
        if (ground) |land| if (land.crowns != null and c.furnace == null) {
            g.inverse_world = 1.0 / (land.end - land.map.origin);
        };
        const rays = if ((c.settings.rooms or open) and c.settings.rays > 0) if (c.rooms.?.rays) |*x| x else null else null;
        const volume: i32 = if (rays == null and c.settings.irradiance_volume and c.settings.bounce_stride < 4) 1 else if (weather and e.weather.fog_shadow_range > 0) 2 else 0;
        if (volume != 0) {
            inline for (0..3) |axis| g.probe_origin[axis] = @divFloor(g.origin[0][axis], 2);
            g.probe_origin[3] = volume;
        }
        g.frame = c.frame;
        g.turns = c.settings.indoors.turns;
        g.lines = c.settings.indoors.lines;
        g.leaf_folds = @intFromBool(c.settings.leaf_folds);
        g.cell[2] = if (open) @import("rays.zig").reach else 0;
        if (rays != null) g.cones = c.settings.rays;
        g.on = if (rays != null) 3 else if (c.settings.rooms) 2 else 1;
        g.tile = c.settings.indoors.tile * @as(u32, if (rays != null) 2 else 1);
        g.gloss_factor = c.laid(size);
        const turn: i32 = @intCast(c.frame & 3);
        g.at = if (rays != null and factor == 2) .{ (turn + 1) >> 1 & 1, turn & 1 } else @splat(@intCast(factor / 2));
        if (c.last) |l| if (s.last != null and l.factor == factor and std.meta.eql(l.size, size)) {
            g.history = if (@backingInt(s.show) >= @backingInt(shared.Show.colour)) 2 else 1;
            g.last_view_proj = @bitCast(l.view_proj);
            g.last_view_proj[3] = .{ 0, 0, l.view_proj[3][2], 0 };
            g.last_eye = .{ l.eye[0], l.eye[1], l.eye[2], 0 };
            g.moved = solids.motion_count;
            g.last_at = l.at;
        };
        const at = g.at;
        if (rays != null) {
            d.writeBuffer(c.rooms.?.traced.?.uniform, 0, std.mem.asBytes(&g));
            g.factor = g.gloss_factor;
            g.at = @splat(@intCast(g.factor / 2));
            for (&g.size, size) |*to, n| to.* = @floatFromInt(std.math.divCeil(u32, n, g.factor) catch unreachable);
        }
        d.writeBuffer(c.light.uniform, 0, std.mem.asBytes(&g));
        const air_by_rays = rays != null and volume == 2;
        if (volume != 0 and !air_by_rays) {
            if (!c.probes_valid or count > 0) dispatch(s, "irradiance volume", c.probe_pipeline, groups.probes, probe_count * 6 / 64);
            c.probes_valid = true;
        } else c.probes_valid = false;
        const slot = c.frame & 1;
        const rooms = if (c.settings.rooms or open) if (c.rooms) |*x| x else null else null;
        if (rooms) |x| {
            const sun = e.sunLight(0)[1] / shared.light_unit;
            const floor = c.groundOf(ground);
            if (open) try x.near.leaveOut(s, solids, light, floor, c.grid, sun) else try x.near.draw(s, solids, light, floor, &c.glazing, c.grid, .{ .sun = sun, .changed = relit, .traced = rays != null, .rays = c.settings.indoors.rays });
            x.lookouts.draw(s, g.tile);
        }
        if (rays) |x| {
            try x.place(allocator, solids, frame, eye);
            if (air_by_rays) dispatch(s, "air by rays", rooms.?.traced.?.passes.air, groups.rays[slot], probe_count / 64);
            dispatch(s, "gi rays", rooms.?.traced.?.passes.rays, groups.rays[slot], (texels[0] + 7) / 8 * ((texels[1] + 7) / 8));
            dispatch(s, "gi share", rooms.?.traced.?.passes.share, groups.share[slot], (texels[0] + 7) / 8 * ((texels[1] + 7) / 8));
            if (light.shadows.by_rays) {
                var near = frame.beginRenderPass(.{ .color = null, .depth = .{ .texture = light.shadows.depth, .layer = shadowmaps.cascade_count + 1 } });
                s.passes.label("sun rays");
                near.setPipeline(rooms.?.traced.?.passes.sun);
                near.setBindGroup(groups.sun[slot]);
                near.draw(3, 1);
                near.end();
            }
        }
        const traced = if (rays != null) rooms.?.traced.? else null;
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = if (traced) |x| x.light[slot] else c.history } });
        s.passes.label("gi gather");
        pass.setPipeline(if (rays != null) rooms.?.traced.?.passes.gather else if (rooms) |x| x.gather else if (weather) c.weather_pipelines.gather else c.gather_pipeline);
        pass.setBindGroup(if (rays != null) groups.held[slot] else if (rooms != null) groups.rooms[slot] else groups.gather[slot]);
        pass.draw(3, 1);
        pass.end();
        if (rooms) |x| {
            pass = frame.beginRenderPass(.{ .color = .{ .texture = x.reflected } });
            s.passes.label("rooms gloss");
            pass.setPipeline(if (traced) |y| y.passes.gloss else x.gloss);
            pass.setBindGroup(if (traced != null) groups.mirror[slot] else groups.rooms[slot]);
            pass.draw(3, 1);
            pass.end();
        }
        pass = frame.beginRenderPass(.{ .color = .{ .texture = c.moments.?[slot] } });
        s.passes.label("gi moments");
        pass.setPipeline(if (traced) |x| x.passes.stats else c.stats_pipeline);
        pass.setBindGroup(if (traced != null) groups.clean[slot][0] else groups.stats[slot]);
        pass.draw(3, 1);
        pass.end();
        if (traced) |x| if (!raw) {
            pass = frame.beginRenderPass(.{ .color = .{ .texture = x.light[2] } });
            s.passes.label("gi smooth");
            pass.setPipeline(x.passes.smooth);
            pass.setBindGroup(groups.clean[slot][1]);
            pass.draw(3, 1);
            pass.end();
        };
        pass = frame.beginRenderPass(.{ .color = .{ .texture = c.light.texture } });
        s.passes.label("gi filter");
        pass.setPipeline(if (traced) |x| x.passes.finish else c.filter_pipeline);
        pass.setBindGroup(if (traced != null) groups.clean[slot][2] else groups.filter[slot]);
        pass.draw(3, 1);
        if (rooms) |x| {
            pass.setPipeline(if (traced) |y| y.passes.gloss_filter else x.gloss_filter);
            pass.setBindGroup(groups.gloss);
            pass.draw(3, 1);
            x.lookouts.show(&pass);
        }
        if (c.share > 0) try c.baked.?.draw(s, solids, light, &pass);
        if (weather and e.weather.fog_shadow_range > 0) {
            pass.setPipeline(c.mist_pipeline);
            pass.setBindGroup(groups.mist);
            pass.draw(3, 1);
        }
        pass.end();
        c.last = .{ .view_proj = view.view_proj, .eye = eye, .size = size, .factor = factor, .at = at };
        c.frame +%= 1;
    }

    pub fn weigh(c: *Clipmap, s: *const Stage, clouds: [2]f32) lighting.Weighed {
        const on = c.settings.enabled;
        c.share = if (c.baked) |*b| if (on and c.settings.baked and !c.traces()) b.weigh(s.device, s.environment.*, clouds) else 0 else 0;
        return .{ .share = c.share, .rooms = on and c.settings.rooms, .rays = if (c.rooms) |x| x.rays != null and on and c.settings.rays > 0 else false };
    }

    fn drawBaked(c: *Clipmap, s: *const Stage, solids: *const Solids, light: Lighting) !void {
        const view = s.view;
        const size = s.size;
        const factor = c.spacing(size);
        var g = std.mem.zeroes(shared.Gi);
        g.size = .{ @floatFromInt(std.math.divCeil(u32, size[0], factor) catch unreachable), @floatFromInt(std.math.divCeil(u32, size[1], factor) catch unreachable) };
        g.scene = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) };
        g.factor = factor;
        g.gloss_factor = factor;
        g.at = @splat(@intCast(factor / 2));
        g.jitter = s.jitter;
        g.cell = .{ c.settings.scale, 1 / c.settings.scale, 0, -1e9 };
        g.tile = c.settings.indoors.tile;
        g.lines = c.settings.indoors.lines;
        g.on = 1;
        s.device.writeBuffer(c.light.uniform, 0, std.mem.asBytes(&g));
        var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = c.light.texture } });
        s.passes.label("baked light");
        try c.baked.?.draw(s, solids, light, &pass);
        if (s.weather and s.environment.weather.fog_shadow_range > 0) {
            pass.setPipeline(c.mist_pipeline);
            pass.setBindGroup(c.groups.?.mist);
            pass.draw(3, 1);
        }
        pass.end();
        c.last = .{ .view_proj = view.view_proj, .eye = view.lod.eye, .size = size, .factor = factor, .at = g.at };
        c.frame +%= 1;
    }

    pub fn inside(c: *const Clipmap) ?*const Rooms {
        if (!c.settings.enabled or !c.settings.rooms) return null;
        return if (c.rooms) |*x| &x.near else null;
    }

    fn mirrorGlazing(c: *Clipmap, s: *const Stage, solids: *const Solids, light: Lighting, order: []const glazing.GlazingId, to: gpu.Texture) !void {
        const count = try c.glazing.arrange(s.device, order);
        s.passes.label("glazing mirror");
        if (!c.settings.enabled or !c.traces()) return c.glazing.mirror(s, solids.targets.?.scene, solids.targets.?.depth, light, count, to);
        var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = to } });
        pass.setPipeline(c.rooms.?.traced.?.passes.glazing);
        pass.setBindGroup(c.groups.?.held[(c.frame -% 1) & 1]);
        pass.draw(6 * count, 1);
        pass.end();
    }

    fn dispatch(s: *const Stage, name: []const u8, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, groups: u32) void {
        var pass = s.frame.beginComputePass();
        s.passes.label(name);
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(groups);
        pass.end();
    }

    fn groundOf(c: *const Clipmap, ground: ?Ground) [2]gpu.Resource {
        return if (ground) |t| .{ .{ .buffer = t.uniform }, .{ .texture = t.heights } } else .{ .{ .buffer = c.no_terrain.uniform }, .{ .texture = c.no_terrain.heights } };
    }

    fn spacing(c: *const Clipmap, size: [2]u32) u32 {
        const s = c.settings;
        const least = if (c.traces()) s.indoors.ray_stride else if (s.screen_bounce) @max(2, if (s.rooms) s.indoors.stride else s.bounce_stride) else min_factor;
        return @max(least, c.fits(size));
    }

    pub fn laid(c: *const Clipmap, size: [2]u32) u32 {
        return if (c.traces()) c.fits(size) else c.spacing(size);
    }

    fn traces(c: *const Clipmap) bool {
        return c.settings.rays > 0 and if (c.rooms) |x| x.traced != null else false;
    }

    fn fits(c: *const Clipmap, size: [2]u32) u32 {
        const most: [2]u32 = if (c.traces()) .{ Bounced.size[0] / 2, Bounced.size[1] } else .{ if (c.settings.rooms or c.share > 0) 960 else light_columns, 640 };
        return @max(std.math.divCeil(u32, size[0], most[0]) catch unreachable, std.math.divCeil(u32, size[1], most[1]) catch unreachable);
    }

    fn bind(c: *Clipmap, s: *const Stage, solids: *const Solids, light: Lighting, ground: ?Ground) !void {
        const d = s.device;
        const st = solids.stream.?;
        const t = solids.targets.?;
        const floor = c.groundOf(ground);
        const skyline = if (ground) |land| if (land.crowns) |crowns| crowns.horizons else t.scene else t.scene;
        const movers = solids.motion orelse c.probes;
        if (c.groups) |g| if (std.meta.eql(g.instances, st.instances) and std.meta.eql(g.terrain, floor[0].buffer) and std.meta.eql(g.skyline, skyline) and std.meta.eql(g.depth, t.depth) and std.meta.eql(g.movers, movers)) return;
        const air = light.sky.resources();
        var g: Groups = .{ .instances = st.instances, .terrain = floor[0].buffer, .skyline = skyline, .depth = t.depth, .movers = movers, .list = undefined, .splat = undefined, .inject = undefined, .gather = undefined, .rooms = undefined, .rays = undefined, .sun = undefined, .share = undefined, .held = undefined, .clean = undefined, .gloss = undefined, .mirror = undefined, .stats = undefined, .filter = undefined, .probes = try d.createBindGroup(c.probe_pipeline, &([_]gpu.Resource{ .{ .buffer = c.light.uniform }, .{ .buffer = c.grid }, .{ .buffer = c.probes } } ++ air)), .mist = try d.createBindGroup(c.mist_pipeline, &([_]gpu.Resource{ .{ .buffer = s.uniform }, .{ .texture = t.depth }, .{ .buffer = c.light.uniform }, .{ .buffer = c.probes } } ++ air ++ light.shadows.resources())) };
        for (0..level_count) |level| {
            const u = c.uniforms[level];
            const build = [_]gpu.Resource{
                .{ .buffer = s.uniform }, .{ .buffer = u },         .{ .buffer = st.instances }, .{ .buffer = st.instance_meshes }, .{ .buffer = st.meshes },
                .{ .buffer = c.list },    .{ .buffer = st.voxels }, .{ .buffer = c.accum },
            };
            g.list[level] = try d.createBindGroup(c.list_pipeline, build[0..6]);
            g.splat[level] = try d.createBindGroup(c.splat_pipeline, &build);
            const inject = [_]gpu.Resource{ .{ .buffer = u }, .{ .buffer = c.accum }, .{ .buffer = c.grid } } ++ floor ++ air ++ light.shadows.resources();
            for (&g.inject[level], c.inject_pipelines, [_]usize{ inject.len, inject.len - 3, 3 }) |*group, p, n| group.* = try d.createBindGroup(p, inject[0..n]);
        }
        if (c.rooms) |*x| if (x.traced != null and (x.rays == null or !std.meta.eql(x.rays.?.of, st.instances))) {
            if (x.rays) |*old| old.deinit(s.allocator);
            x.rays = null;
            x.rays = try .init(d, s.allocator, solids, ground, c.land, c.settings.ray_detail orelse if (c.settings.rooms) Rays.detail else null);
        };
        for (0..2) |slot| {
            const common = [_]gpu.Resource{ .{ .texture = c.light.texture }, .{ .buffer = c.light.uniform }, .{ .texture = c.moments.?[1 - slot] }, .{ .buffer = s.uniform }, .{ .texture = t.depth }, .{ .texture = t.ids } };
            const gather = common ++ [_]gpu.Resource{
                .{ .buffer = st.draws }, .{ .buffer = st.clusters }, .{ .buffer = st.materials }, .{ .buffer = c.grid }, .{ .texture = t.scene }, .{ .texture = skyline }, .{ .buffer = c.probes },
            };
            g.gather[slot] = try d.createBindGroup(c.gather_pipeline, &(gather ++ air));
            if (c.rooms) |x| g.rooms[slot] = try d.createBindGroup(x.gather, &(gather ++ x.near.resources() ++ x.lookouts.resources() ++ air));
            if (c.rooms) |x| if (x.rays) |rays| {
                const y = x.traced.?;
                var own = gather;
                own[0] = .{ .texture = y.light[1 - slot] };
                own[1] = .{ .buffer = y.uniform };
                const all = own ++ x.near.resources() ++ x.lookouts.resources() ++ rays.resources(st, solids.sampler, y.held, y.given, movers) ++ [_]gpu.Resource{ .{ .buffer = c.glazing.rows }, .{ .buffer = c.probes } } ++ air ++ light.shadows.resources();
                g.rays[slot] = try d.createBindGroup(y.passes.rays, &all);
                g.sun[slot] = try d.createBindGroup(y.passes.sun, all[0 .. all.len - shadowmaps.bindings.len]);
                g.share[slot] = try d.createBindGroup(y.passes.share, &all);
                g.held[slot] = try d.createBindGroup(y.passes.gather, &all);
                var mirror = all;
                mirror[0] = gather[0];
                g.mirror[slot] = try d.createBindGroup(y.passes.gloss, &mirror);
                var stats = all;
                stats[0] = .{ .texture = y.light[slot] };
                g.clean[slot][0] = try d.createBindGroup(y.passes.stats, &stats);
                var clean = common;
                clean[0] = .{ .texture = y.light[slot] };
                clean[1] = .{ .buffer = y.uniform };
                clean[2] = .{ .texture = c.moments.?[slot] };
                g.clean[slot][1] = try d.createBindGroup(y.passes.smooth, clean[0..4]);
                var finish = all;
                finish[0] = .{ .texture = y.light[if (y.passes.raw) slot else 2] };
                finish[2] = .{ .texture = c.moments.?[slot] };
                g.clean[slot][2] = try d.createBindGroup(y.passes.finish, &finish);
            };
            var stats = common;
            stats[0] = .{ .texture = c.history };
            g.stats[slot] = try d.createBindGroup(c.stats_pipeline, &stats);
            stats[2] = .{ .texture = c.moments.?[slot] };
            g.filter[slot] = try d.createBindGroup(c.filter_pipeline, stats[0..3]);
        }
        if (c.rooms) |*x| {
            try x.lookouts.bind(s, solids, light, &x.near, c.grid);
            const of = [_]gpu.Resource{ .{ .texture = x.reflected }, .{ .buffer = c.light.uniform }, .{ .texture = c.moments.?[0] }, .{ .buffer = s.uniform }, .{ .texture = t.depth } };
            g.gloss = if (x.traced) |y| try d.createBindGroup(y.passes.gloss_filter, &of) else try d.createBindGroup(x.gloss_filter, of[0..2]);
        }
        c.groups = g;
    }
};

test "shaders repeat these constants" {
    try shared.expectMirrored("shared.slang", .{ .{ "GI_LEVELS", level_count }, .{ "GI_DIM", dims }, .{ "GI_CELLS", cells } });
    try shared.expectMirrored("cones.slang", .{.{ "GI_ACCUM", accum_words }});
    try shared.expectMirrored("gibuild.slang", .{ .{ "LIST_CAPACITY", list_capacity }, .{ "SPLAT_THREADS", splat_threads } });
}
