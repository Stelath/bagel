//! Indirect light (milestone 10): light gathered through a voxel clipmap of the world in place of the open sky's, so
//! foliage and ground see only the sky they see and sunlit surfaces light their neighbours.
//!
//! The clipmap is `level_count` nested levels of `dims` cells, level L's 2^L metres a side times `Settings.scale`, centred on the camera and
//! snapped to their cells, the coarsest reaching about 1 km; a cell is the light it scatters and its extinction per
//! metre (shaders/shared.slang's `Gi`). A level is built on the GPU from the instances' baked voxel forms and the
//! terrain (shaders/gibuild.slang, shaders/giinject.slang): when its place moves, only its new cells, kept in place
//! by storing each cell at its world coordinates modulo `dims`; when the sun moves or the world changes, whole. At
//! most one level is built a frame, but every level on the first, coarsest first, after which every level is built
//! once more, one a frame, so that the bounce light each build gathers from the last reads built light.
//!
//! The gather (shaders/gi.slang), after the visibility passes, casts cones through the clipmap from one scene pixel in
//! `factor` squared, blends them into a history of its own and leaves irradiance in `Light`'s texture, which shading
//! reads through the sky's seam (`giAt` in shaders/sky.slang) in place of the sky's irradiance.
//!
//! Where the device traces rays (`Settings.rays`) those find the light instead, meeting the scene's own triangles (rays.zig),
//! and texels share what theirs found with their neighbours and the next frame. Out of doors the clipmap still gives the light
//! past the rays' reach.

const std = @import("std");
const gpu = @import("../gpu.zig");
const steps = @import("../steps.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const terrain = @import("terrain.zig");
const Environment = @import("environment.zig").Environment;
const Rooms = @import("rooms.zig").Rooms;
const Lookouts = @import("lookouts.zig").Lookouts;
const Rays = @import("rays.zig").Rays;
const BakedLight = @import("bakedlight.zig").BakedLight;

/// Mirrored by shaders/shared.slang's GI_LEVELS and GI_DIM.
pub const level_count = 6;
pub const dims = [3]i32{ 64, 32, 64 };
pub const cells = 64 * 32 * 64;
/// shaders/cones.slang's GI_ACCUM: words per cell of a build's sums.
const accum_words = 8;
/// shaders/gibuild.slang's LIST_CAPACITY: instances one build splats.
// The outer level reaches 270k contributors in the dense reference site.
const list_capacity = 1 << 19;
const splat_threads = 65536;
/// Of a level's cells up, those below the eye's.
const below = 12;
/// Cells the eye may stray from a level's centre before the level moves, so that a camera at a cell's edge does not
/// rebuild it back and forth.
const slack = 1;
/// The gathered texture's texels, fixed so that every group of the sky's seam outlives a change of the surface's
/// size: one texel per `min_factor` squared pixels of scenes up to 4096 x 2560, fewer past that. Only light indoors
/// takes all of the width, half of it for reflections.
///
/// shortcut: every Vulkan card holds the larger one, 0.3 GB, though only light by rays fills it; size it by the device when
/// a small card without rays matters.
pub const light_size: [2]u32 = if (@import("build_options").gpu == .vulkan) .{ 5120, 1440 } else .{ 1920, 640 };
const light_columns = 1024;
const min_factor = 4;
/// Cones a side each gathered texel casts.
const cones = 2;

/// The passes that find the light by rays, built for the open air or for rooms.
const Tracing = struct {
    open: bool,
    /// The light goes into the picture with its grain, for a package (src/steps.zig): `smooth` is left out.
    raw: bool,
    rays: gpu.ComputePipeline,
    share: gpu.ComputePipeline,
    gather: gpu.RenderPipeline,
    gloss: gpu.RenderPipeline,
    gloss_filter: gpu.RenderPipeline,
    stats: gpu.RenderPipeline,
    smooth: gpu.RenderPipeline,
    finish: gpu.RenderPipeline,
    panes: gpu.RenderPipeline,
    /// The sun close by, into the shadow maps' last layer, which it therefore does not bind.
    sun: gpu.RenderPipeline,
    /// The light in the fog.
    air: gpu.ComputePipeline,

    fn init(d: *gpu.Device, open: bool, raw: bool) !Tracing {
        const grainy = if (steps.raw and raw) (if (open) @embedFile("shaders/gi_open_raw") else @embedFile("shaders/gi_rays_raw")) else null;
        const module = try d.createShaderModule(grainy orelse if (open) @embedFile("shaders/gi_open") else @embedFile("shaders/gi_rays"));
        const all = Clipmap.gather_bindings[0..Clipmap.gather_own].* ++ Rooms.bindings ++ Lookouts.bindings ++ Rays.bindings ++ [_]gpu.Binding{ .storage, .storage } ++ Clipmap.gather_bindings[Clipmap.gather_own..].* ++ @import("shadow.zig").bindings;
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
            .panes = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_panes", .fragment_entry = "fs_panes", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &all }),
            .sun = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_sun", .fragment_entry = "fs_sun", .color_format = null, .depth = .{ .compare = .always, .write = true }, .cull_mode = .none, .bindings = all[0 .. all.len - @import("shadow.zig").bindings.len] }),
        };
    }
};

pub const Settings = struct {
    enabled: bool = true,
    /// Use the light the game baked, where it has any and the sun stands as it did (bakedlight.zig).
    baked: bool = true,
    /// Replace occluded directions in the cone estimate with nearby reflected light.
    screen_bounce: bool = false,
    irradiance_volume: bool = false,
    /// Light indoors: walls that block it and bounces between them within some metres of the eye (rooms.zig).
    rooms: bool = false,
    /// `Effects.ray_detail`.
    ray_detail: ?f32 = null,
    /// Metres a side of the finest level's cells: how small a thing may be and still shade and light what is round it.
    scale: f32 = 1,
    /// Rays each gathered texel sends out in hardware, where the device can trace them, indoors and out; elsewhere, and at 0,
    /// the cells and the clipmap do it alone. Set it before the first frame.
    rays: u32 = 2,
    /// Leaves too lose light to what stands within a hand's breadth or two, as solid things do where rays find the light.
    leaf_folds: bool = false,
    /// Spacing in render pixels for the near-field gather.
    bounce_stride: u32 = 2,
    indoors: Indoors = .{},
};

/// What light indoors may cost: `App.setQuality` picks one of these.
pub const Indoors = struct {
    /// Spacing in render pixels of the gather, in place of `bounce_stride`.
    stride: u32 = 3,
    /// Pixels along each side of the tiles of the picture that lookouts stand in (lookouts.zig), at least: there are never
    /// more than 160 by 90 of them.
    tile: u32 = 16,
    /// Frames in which a lookout looks each of its ways once.
    turns: u32 = 2,
    /// How many times as many rays the cells' faces cast (rooms.zig).
    rays: u32 = 1,
    /// Lines along which each pixel looks for what stands close by (shaders/folds.slang).
    lines: u32 = 1,
    /// `stride` where rays find the light (`Settings.rays`).
    ray_stride: u32 = 2,
};

/// What shading reads: the sky's (sky.zig), so it comes with its resources, as the shadow maps do.
pub const Light = struct {
    /// `shared.Gi`, rewritten every frame.
    uniform: gpu.Buffer,
    /// `rgba16_float`, `light_size`: per gathered texel rgb irradiance, a the distance from the eye it was gathered at.
    texture: gpu.Texture,

    pub const bindings = [_]gpu.Binding{ .uniform, .texture };

    pub fn init(d: *gpu.Device) !Light {
        const l: Light = .{
            .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Gi), .usage = .{ .uniform = true, .copy_dst = true } }),
            .texture = try d.createTexture(.{ .width = light_size[0], .height = 2 * light_size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } }),
        };
        d.writeBuffer(l.uniform, 0, std.mem.asBytes(&std.mem.zeroes(shared.Gi)));
        return l;
    }

    pub fn resources(l: *const Light) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = l.uniform }, .{ .texture = l.texture } };
    }
};

pub const Clipmap = struct {
    pub const Counts = [level_count]u32;
    pub const max_contributors = list_capacity;

    /// `level_count * cells` float4s, by level then storage index.
    grid: gpu.Buffer,
    probes: gpu.Buffer,
    probe_pipeline: gpu.ComputePipeline,
    probes_valid: bool = false,
    /// `accum_words` per cell of the level being built.
    accum: gpu.Buffer,
    /// A count per level, then up to `list_capacity` instance indices: the level built last's, as each level is built
    /// at most once a frame.
    list: gpu.Buffer,
    /// `shared.Gi` for each level's build: a frame may build several, each seeing the levels built before it.
    uniforms: [level_count]gpu.Buffer,
    /// Unfiltered gather plus log luminance moments and normal in alternating slots; made for the first frame with this light.
    history: gpu.Texture = undefined,
    moments: ?[2]gpu.Texture = null,
    list_pipeline: gpu.ComputePipeline,
    splat_pipeline: gpu.ComputePipeline,
    inject_pipelines: [3]gpu.ComputePipeline,
    gather_pipeline: gpu.RenderPipeline,
    /// Under weather, with the same groups: the inject with the sun's mean share through the clouds (MEAN_CLOUDS), the
    /// gather seeing them (WEATHER).
    weather_pipelines: struct { inject: [3]gpu.ComputePipeline, gather: gpu.RenderPipeline },
    stats_pipeline: gpu.RenderPipeline,
    filter_pipeline: gpu.RenderPipeline,
    mist_pipeline: gpu.RenderPipeline,
    /// Made when first asked for, with the gather that reads it.
    rooms: ?struct { near: Rooms, lookouts: Lookouts, rays: ?Rays = null, traced: ?struct { passes: Tracing, held: gpu.Buffer, given: gpu.Buffer, uniform: gpu.Buffer, light: [3]gpu.Texture } = null, gather: gpu.RenderPipeline, gloss: gpu.RenderPipeline, gloss_filter: gpu.RenderPipeline, reflected: gpu.Texture } = null,
    /// Bound in place of a terrain's uniform and heights without one.
    no_terrain: struct { uniform: gpu.Buffer, heights: gpu.Texture },
    groups: ?Groups = null,
    /// Each level's place, its cell (0, 0, 0) in its world cells, as last built; null before.
    built: [level_count]?[3]i32 = @splat(null),
    /// Levels to build whole: the sun, the clouds' steps or the world changed since.
    stale: [level_count]bool = @splat(false),
    /// The sun and the clouds' cover and depth (`Sky.clouds`) the levels were built for.
    lit: ?struct { math.Vec3, [2]f32, math.Vec3 } = null,
    /// The scale they were built at.
    scale: f32 = 1,
    /// Every level is built once more after the first frame's, one a frame.
    resweep: bool = true,
    /// Where the round of levels to build goes on from.
    next: usize = 0,
    /// Last gather projection, eye, scene size and sample spacing.
    last: ?struct { view_proj: math.Mat4, eye: math.Vec3, size: [2]u32, factor: u32, at: [2]i32 } = null,
    frame: u32 = 0,
    /// Levels the last frame built, and levels built in all.
    built_last: u32 = 0,
    builds: u64 = 0,
    /// The self-test's: a uniform radiance standing for the sky, with no sun, and every cell's light that too unless
    /// `albedo`, which keeps the albedos as they are.
    furnace: ?struct { radiance: math.Vec3, albedo: bool } = null,
    /// The self-test's: cones a side each gathered texel casts.
    cones: u32 = cones,
    /// The light the game baked, if any, and how much of the light it is: 1 for all, when nothing here is built.
    baked: ?BakedLight = null,
    share: f32 = 0,

    const Groups = struct {
        instances: gpu.Buffer,
        terrain: gpu.Buffer,
        depth: gpu.Texture,
        panes: gpu.Buffer,
        movers: gpu.Buffer,
        list: [level_count]gpu.BindGroup,
        splat: [level_count]gpu.BindGroup,
        /// cs_inject's, cs_bounce's and cs_commit's.
        inject: [level_count][3]gpu.BindGroup,
        probes: gpu.BindGroup,
        gather: [2]gpu.BindGroup,
        /// The same with light indoors, and what its reflections' filter takes.
        rooms: [2]gpu.BindGroup,
        rays: [2]gpu.BindGroup,
        sun: [2]gpu.BindGroup,
        share: [2]gpu.BindGroup,
        held: [2]gpu.BindGroup,
        /// Of light by rays: its moments, and what takes its grain out.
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
            .mist_pipeline = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/mist_weather")), .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &([_]gpu.Binding{ .uniform, .texture, .uniform, .storage } ++ @import("sky.zig").own_bindings ++ @import("shadow.zig").bindings) }),
            .no_terrain = .{
                .uniform = try d.createBuffer(.{ .size = @sizeOf(terrain.Uniform), .usage = .{ .uniform = true, .copy_dst = true } }),
                .heights = try d.createTexture(.{ .width = 1, .height = 1, .format = .r16_uint, .usage = .{ .sampled = true, .copy_dst = true } }),
            },
        };
        const inject_weather = try d.createShaderModule(@embedFile("shaders/giinject_weather"));
        for (&c.inject_pipelines, &c.weather_pipelines.inject, [_][:0]const u8{ "cs_inject", "cs_bounce", "cs_commit" }, [_]usize{ inject_bindings.len, inject_bindings.len - 3, 3 }) |*p, *w, entry, n| {
            p.* = try d.createComputePipeline(.{ .module = inject, .entry = entry, .workgroup_size = 64, .bindings = inject_bindings[0..n] });
            w.* = try d.createComputePipeline(.{ .module = inject_weather, .entry = entry, .workgroup_size = 64, .bindings = inject_bindings[0..n] });
        }
        for (&c.uniforms) |*u| u.* = try d.createBuffer(.{ .size = @sizeOf(shared.Gi), .usage = .{ .uniform = true, .copy_dst = true } });
        d.writeBuffer(c.no_terrain.uniform, 0, std.mem.asBytes(&std.mem.zeroes(terrain.Uniform)));
        d.writeTexture(c.no_terrain.heights, 0, 0, &.{ 0, 0 });
        // The sums start at zero; each build leaves its cells' at zero.
        const zeroes = try std.heap.page_allocator.alloc(u8, cells * accum_words * 4);
        defer std.heap.page_allocator.free(zeroes);
        @memset(zeroes, 0);
        d.writeBuffer(c.accum, 0, zeroes);
        return c;
    }

    /// shaders/gibuild.slang's; cs_list takes the first six.
    const build_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage };
    /// shaders/giinject.slang's, then the sky's and the sun shadows'; cs_bounce takes all but the shadows', cs_commit
    /// the first three.
    const inject_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .uniform, .texture } ++ @import("sky.zig").own_bindings ++ @import("shadow.zig").bindings;
    const probe_count = cells / 8;
    const probe_bindings = [_]gpu.Binding{ .uniform, .storage, .storage } ++ @import("sky.zig").own_bindings;
    const gather_own = 13;
    /// shaders/gi.slang's, then the sky's own; moments and spatial filtering read prefixes.
    const gather_bindings = [_]gpu.Binding{ .texture, .uniform, .texture, .uniform, .texture, .texture, .storage, .storage, .storage, .storage, .texture, .texture, .storage } ++ @import("sky.zig").own_bindings;

    /// Marks every level stale, as the world's instances have changed.
    pub fn invalidate(c: *Clipmap) void {
        c.stale = @splat(true);
        if (c.rooms) |*r| r.near.reset();
    }

    /// The same for one instance's change, given the bounding spheres (radius in w) it had and has. Without `voxels` it is in
    /// no level, so a leaf falls without their light being worked out again; the cells indoors hold it all the same.
    pub fn moved(c: *Clipmap, spheres: [2]math.Vec4, voxels: bool) void {
        if (voxels) c.stale = @splat(true);
        if (c.rooms) |*r| for (spheres) |s| r.near.touch(.{ s[0], s[1], s[2] }, s[3]);
    }

    /// Builds what is stale for `view` (the frame's, with its jitter; `unjittered` without) and `e`, gathers the
    /// light shading reads, and writes what it reads. With the renderer's `gi` off, only tells shading so.
    pub fn draw(c: *Clipmap, allocator: std.mem.Allocator, r: *render.Renderer, frame: *gpu.Frame, view: render.View, unjittered: render.View, e: Environment) !void {
        const d = r.device;
        c.built_last = 0;
        if (!r.gi.enabled) {
            c.last = null;
            d.writeBuffer(r.sky.gi.uniform, 0, std.mem.asBytes(&std.mem.zeroes(shared.Gi)));
            return;
        }
        if (c.moments == null) {
            const desc: gpu.TextureDesc = .{ .width = light_size[0], .height = light_size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } };
            c.history = try d.createTexture(desc);
            c.moments = .{ try d.createTexture(desc), try d.createTexture(desc) };
        }
        const open = !r.gi.rooms and r.gi.rays > 0 and @import("build_options").gpu == .vulkan and d.supportsRays();
        const raw = r.taa.guides != null;
        if ((r.gi.rooms or open) and c.rooms == null) {
            const bindings = gather_bindings[0..gather_own].* ++ Rooms.bindings ++ Lookouts.bindings ++ gather_bindings[gather_own..].*;
            const module = try d.createShaderModule(@embedFile("shaders/gi_rooms"));
            c.rooms = .{
                .near = try .init(d),
                .lookouts = try .init(d),
                .gather = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gather", .fragment_entry = "fs_gather", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &bindings }),
                .gloss = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gloss", .fragment_entry = "fs_gloss", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &bindings }),
                .gloss_filter = try d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_gloss_filter", .fragment_entry = "fs_gloss_filter", .color_format = .rgba16_float, .cull_mode = .none, .bindings = gather_bindings[0..2] }),
                .reflected = try d.createTexture(.{ .width = light_size[0], .height = light_size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }),
            };
            if (@import("build_options").gpu == .vulkan and r.gi.rays > 0 and d.supportsRays()) {
                const half: gpu.TextureDesc = .{ .width = light_size[0] / 2, .height = light_size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } };
                c.rooms.?.traced = .{
                    .passes = try .init(d, open, raw),
                    .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Gi), .usage = .{ .uniform = true, .copy_dst = true } }),
                    .light = .{ try d.createTexture(half), try d.createTexture(half), try d.createTexture(half) },
                    .held = try d.createBuffer(.{ .size = 2 * (light_size[0] / 2) * light_size[1] * Rays.held_size, .usage = .{ .storage = true, .copy_dst = true } }),
                    .given = try d.createBuffer(.{ .size = (light_size[0] / 2) * light_size[1] * 8, .usage = .{ .storage = true, .copy_dst = true } }),
                };
            }
            c.groups = null;
        }
        if (@import("build_options").gpu == .vulkan) if (c.rooms) |*x| if (x.traced) |*y| if (y.passes.open != open or y.passes.raw != raw) {
            if (y.passes.open != open) {
                // The game has gone indoors or out: what rays meet is as fine as that asks (rays.zig).
                if (x.rays) |*old| old.deinit(allocator);
                x.rays = null;
            }
            y.passes = try .init(d, open, raw);
            c.groups = null;
        };
        try c.bind(r, allocator);
        const groups = c.groups.?;
        const size = r.targets.?.size;
        const factor = c.spacing(r.gi, size);
        const texels: [2]u32 = .{ std.math.divCeil(u32, size[0], factor) catch unreachable, std.math.divCeil(u32, size[1], factor) catch unreachable };
        const eye = unjittered.lod.eye;
        if (c.share == 1) return c.drawBaked(r, frame, view, size, e);
        // The light injected follows the sun, and the clouds' steps.
        const lit: @TypeOf(c.lit.?) = .{ e.sunDirection(), r.sky.clouds, e.sky_tint * @as(math.Vec3, @splat(e.sky_light)) };
        const relit = c.lit == null or !std.meta.eql(c.lit.?, lit);
        if (relit) c.stale = @splat(true);
        c.lit = lit;
        const weather = r.sky.weather;
        if (c.scale != r.gi.scale) {
            c.scale = r.gi.scale;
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
            // The first frame: all, coarsest first, so each level's bounce reads the coarser ones'.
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
        g.ground = @intFromBool(r.terrain != null);
        g.cones = c.cones;
        g.cell = .{ c.scale, 1 / c.scale, 0, if (r.water) |w| if (w.sea) |sea| sea.settings.hides() else -1e9 else -1e9 };
        // Timed Metal passes submit immediately. Clear the selected counters
        // before dispatch so readback retains the actual demand on every backend.
        if (count == level_count) d.writeBuffer(c.list, 0, &std.mem.zeroes([level_count * 4]u8)) else if (count == 1) d.writeBuffer(c.list, @as(u64, picks[0]) * 4, &std.mem.zeroes([4]u8));
        for (picks[0..count]) |level| {
            for (c.built, &g.origin) |b, *o| o.* = if (b) |x| .{ x[0], x[1], x[2], 1 } else @splat(0);
            const old = c.built[level];
            g.old_origin = if (old != null and !c.stale[level]) .{ old.?[0], old.?[1], old.?[2], 1 } else @splat(0);
            g.origin[level] = .{ wanted[level][0], wanted[level][1], wanted[level][2], 1 };
            g.level = @intCast(level);
            d.writeBuffer(c.uniforms[level], 0, std.mem.asBytes(&g));
            const instances = r.activeCount();
            if (instances > 0) {
                c.dispatch(r, frame, "gi list", c.list_pipeline, groups.list[level], std.math.divCeil(u32, instances, 64) catch unreachable);
                c.dispatch(r, frame, "gi splat", c.splat_pipeline, groups.splat[level], splat_threads / 64);
            }
            for (if (weather) c.weather_pipelines.inject else c.inject_pipelines, groups.inject[level], [_][]const u8{ "gi inject", "gi bounce", "gi commit" }) |p, group, name| c.dispatch(r, frame, name, p, group, cells / 64);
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
        g.jitter = r.taa.jitter();
        g.screen_bounce = @intFromBool(r.gi.screen_bounce);
        if (r.gi.screen_bounce and r.gi.bounce_stride < 4) g.cones = @max(g.cones, 4);
        if (r.canopy != null and c.furnace == null) {
            const t = r.terrain.?.selection.uniform;
            g.inverse_world = 1.0 / (t.map_spacing * @as(f32, @floatFromInt(t.map_texels)));
        }
        const rays = if ((r.gi.rooms or open) and r.gi.rays > 0) if (c.rooms.?.rays) |*x| x else null else null;
        // Where rays find the light the shading needs no volume, and by cones it would let too much of the sky into the fog.
        const volume: i32 = if (rays == null and r.gi.irradiance_volume and r.gi.bounce_stride < 4) 1 else if (weather and e.weather.fog_shadow_range > 0) 2 else 0;
        if (volume != 0) {
            // Never rotate the lattice with the camera. Overlapping probes keep identical world positions.
            inline for (0..3) |axis| g.probe_origin[axis] = @divFloor(g.origin[0][axis], 2);
            g.probe_origin[3] = volume;
        }
        g.frame = c.frame;
        g.turns = r.gi.indoors.turns;
        g.lines = r.gi.indoors.lines;
        g.leaf_folds = @intFromBool(r.gi.leaf_folds);
        g.cell[2] = if (open) @import("rays.zig").reach else 0;
        if (rays != null) g.cones = r.gi.rays;
        g.on = if (rays != null) 3 else if (r.gi.rooms) 2 else 1;
        // Where rays find the light, lookouts only tell how it changes as a bump turns the surface.
        g.tile = r.gi.indoors.tile * @as(u32, if (rays != null) 2 else 1);
        // Each pixel's own mirror image, where rays find it.
        g.gloss_factor = c.laid(r.gi, size);
        // Rays look from another pixel of each square every frame, or of a strip a pixel wide only every other bit has light.
        const turn: i32 = @intCast(c.frame & 3);
        g.at = if (rays != null and factor == 2) .{ (turn + 1) >> 1 & 1, turn & 1 } else @splat(@intCast(factor / 2));
        if (c.last) |l| if (r.taa.last != null and l.factor == factor and std.meta.eql(l.size, size)) {
            g.history = if (@backingInt(r.show) >= @backingInt(@import("shadow.zig").Show.colour)) 2 else 1;
            g.last_view_proj = @bitCast(l.view_proj);
            g.last_view_proj[3] = .{ 0, 0, l.view_proj[3][2], 0 };
            g.last_eye = .{ l.eye[0], l.eye[1], l.eye[2], 0 };
            g.moved = @intCast(r.taa.transform_count);
            g.last_at = l.at;
        };
        const at = g.at;
        if (rays != null) {
            d.writeBuffer(c.rooms.?.traced.?.uniform, 0, std.mem.asBytes(&g));
            // To all others the light is what the last pass lays out.
            g.factor = g.gloss_factor;
            g.at = @splat(@intCast(g.factor / 2));
            for (&g.size, size) |*to, n| to.* = @floatFromInt(std.math.divCeil(u32, n, g.factor) catch unreachable);
        }
        d.writeBuffer(r.sky.gi.uniform, 0, std.mem.asBytes(&g));
        const air_by_rays = rays != null and volume == 2;
        if (volume != 0 and !air_by_rays) {
            if (!c.probes_valid or count > 0) c.dispatch(r, frame, "irradiance volume", c.probe_pipeline, groups.probes, probe_count * 6 / 64);
            c.probes_valid = true;
        } else c.probes_valid = false;
        const slot = c.frame & 1;
        const rooms = if (r.gi.rooms or open) if (c.rooms) |*x| x else null else null;
        if (rooms) |x| {
            const sun = e.sunLight(0)[1] / render.light_unit;
            if (open) try x.near.leaveOut(r, c.grid, sun) else try x.near.draw(r, frame, eye, c.grid, sun, relit, rays != null);
            x.lookouts.draw(r, frame, size, g.tile);
        }
        if (rays) |x| {
            try x.place(allocator, r, frame, eye);
            if (air_by_rays) c.dispatch(r, frame, "air by rays", rooms.?.traced.?.passes.air, groups.rays[slot], probe_count / 64);
            c.dispatch(r, frame, "gi rays", rooms.?.traced.?.passes.rays, groups.rays[slot], (texels[0] + 7) / 8 * ((texels[1] + 7) / 8));
            c.dispatch(r, frame, "gi share", rooms.?.traced.?.passes.share, groups.share[slot], (texels[0] + 7) / 8 * ((texels[1] + 7) / 8));
            if (r.cascades.by_rays) {
                var near = frame.beginRenderPass(.{ .color = null, .depth = .{ .texture = r.sky.shadows.depth, .layer = @import("shadow.zig").cascade_count + 1 } });
                r.label("sun rays");
                near.setPipeline(rooms.?.traced.?.passes.sun);
                near.setBindGroup(groups.sun[slot]);
                near.draw(3, 1);
                near.end();
            }
        }
        const traced = if (rays != null) rooms.?.traced.? else null;
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = if (traced) |x| x.light[slot] else c.history } });
        r.label("gi gather");
        pass.setPipeline(if (rays != null) rooms.?.traced.?.passes.gather else if (rooms) |x| x.gather else if (weather) c.weather_pipelines.gather else c.gather_pipeline);
        pass.setBindGroup(if (rays != null) groups.held[slot] else if (rooms != null) groups.rooms[slot] else groups.gather[slot]);
        pass.draw(3, 1);
        pass.end();
        if (rooms) |x| {
            pass = frame.beginRenderPass(.{ .color = .{ .texture = x.reflected } });
            r.label("rooms gloss");
            pass.setPipeline(if (traced) |y| y.passes.gloss else x.gloss);
            pass.setBindGroup(if (traced != null) groups.mirror[slot] else groups.rooms[slot]);
            pass.draw(3, 1);
            pass.end();
        }
        pass = frame.beginRenderPass(.{ .color = .{ .texture = c.moments.?[slot] } });
        r.label("gi moments");
        pass.setPipeline(if (traced) |x| x.passes.stats else c.stats_pipeline);
        pass.setBindGroup(if (traced != null) groups.clean[slot][0] else groups.stats[slot]);
        pass.draw(3, 1);
        pass.end();
        if (traced) |x| if (!raw) {
            pass = frame.beginRenderPass(.{ .color = .{ .texture = x.light[2] } });
            r.label("gi smooth");
            pass.setPipeline(x.passes.smooth);
            pass.setBindGroup(groups.clean[slot][1]);
            pass.draw(3, 1);
            pass.end();
        };
        pass = frame.beginRenderPass(.{ .color = .{ .texture = r.sky.gi.texture } });
        r.label("gi filter");
        pass.setPipeline(if (traced) |x| x.passes.finish else c.filter_pipeline);
        pass.setBindGroup(if (traced != null) groups.clean[slot][2] else groups.filter[slot]);
        pass.draw(3, 1);
        if (rooms) |x| {
            pass.setPipeline(if (traced) |y| y.passes.gloss_filter else x.gloss_filter);
            pass.setBindGroup(groups.gloss);
            pass.draw(3, 1);
            x.lookouts.show(&pass);
        }
        if (c.share > 0) try c.baked.?.draw(r, &pass);
        if (weather and e.weather.fog_shadow_range > 0) {
            pass.setPipeline(c.mist_pipeline);
            pass.setBindGroup(groups.mist);
            pass.draw(3, 1);
        }
        pass.end();
        c.last = .{ .view_proj = view.view_proj, .eye = eye, .size = size, .factor = factor, .at = at };
        c.frame +%= 1;
    }

    /// Settles `share` for the frame. Where rays find the light that is as good, and follows all that moves.
    pub fn weigh(c: *Clipmap, r: *const render.Renderer, e: Environment) void {
        c.share = if (c.baked) |*b| if (r.gi.enabled and r.gi.baked and !c.traces(r.gi)) b.weigh(r.device, e, r.sky.clouds) else 0 else 0;
    }

    /// A frame whose light is all baked: one lookup, and nothing kept from frame to frame.
    fn drawBaked(c: *Clipmap, r: *render.Renderer, frame: *gpu.Frame, view: render.View, size: [2]u32, e: Environment) !void {
        const factor = c.spacing(r.gi, size);
        var g = std.mem.zeroes(shared.Gi);
        g.size = .{ @floatFromInt(std.math.divCeil(u32, size[0], factor) catch unreachable), @floatFromInt(std.math.divCeil(u32, size[1], factor) catch unreachable) };
        g.scene = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) };
        g.factor = factor;
        g.gloss_factor = factor;
        g.at = @splat(@intCast(factor / 2));
        g.jitter = r.taa.jitter();
        g.cell = .{ r.gi.scale, 1 / r.gi.scale, 0, -1e9 };
        g.tile = r.gi.indoors.tile;
        g.lines = r.gi.indoors.lines;
        g.on = 1;
        r.device.writeBuffer(r.sky.gi.uniform, 0, std.mem.asBytes(&g));
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = r.sky.gi.texture } });
        r.label("baked light");
        try c.baked.?.draw(r, &pass);
        if (r.sky.weather and e.weather.fog_shadow_range > 0) {
            pass.setPipeline(c.mist_pipeline);
            pass.setBindGroup(c.groups.?.mist);
            pass.draw(3, 1);
        }
        pass.end();
        // The live light, once the sun has moved, starts from this.
        c.last = .{ .view_proj = view.view_proj, .eye = view.lod.eye, .size = size, .factor = factor, .at = g.at };
        c.frame +%= 1;
    }

    /// What the first `count` panes of glass mirror, by rays into `to`, between `draw` and the scene's shading; false where
    /// none find the light.
    pub fn mirrorPanes(c: *const Clipmap, r: *render.Renderer, frame: *gpu.Frame, to: gpu.Texture, count: u32) bool {
        if (!r.gi.enabled or !c.traces(r.gi)) return false;
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = to } });
        pass.setPipeline(c.rooms.?.traced.?.passes.panes);
        pass.setBindGroup(c.groups.?.held[(c.frame -% 1) & 1]);
        pass.draw(6 * count, 1);
        pass.end();
        return true;
    }

    fn dispatch(_: *const Clipmap, r: *render.Renderer, frame: *gpu.Frame, name: []const u8, pipeline: gpu.ComputePipeline, group: gpu.BindGroup, groups: u32) void {
        var pass = frame.beginComputePass();
        r.label(name);
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.dispatch(groups);
        pass.end();
    }

    /// Pixels of the scene along each side of a gathered texel.
    fn spacing(c: *const Clipmap, s: Settings, size: [2]u32) u32 {
        const least = if (c.traces(s)) s.indoors.ray_stride else if (s.screen_bounce) @max(2, if (s.rooms) s.indoors.stride else s.bounce_stride) else min_factor;
        return @max(least, c.fits(s, size));
    }

    /// Pixels of the scene along each side of a texel of the finished light, which rays gather coarser than it is laid out.
    pub fn laid(c: *const Clipmap, s: Settings, size: [2]u32) u32 {
        return if (c.traces(s)) c.fits(s, size) else c.spacing(s, size);
    }

    fn traces(c: *const Clipmap, s: Settings) bool {
        return s.rays > 0 and if (c.rooms) |x| x.traced != null else false;
    }

    /// The least spacing whose light the texture holds.
    fn fits(c: *const Clipmap, s: Settings, size: [2]u32) u32 {
        // Reflections indoors lie beside the light, in the other half of its width.
        const most: [2]u32 = if (c.traces(s)) .{ light_size[0] / 2, light_size[1] } else .{ if (s.rooms or c.share > 0) 960 else light_columns, 640 };
        return @max(std.math.divCeil(u32, size[0], most[0]) catch unreachable, std.math.divCeil(u32, size[1], most[1]) catch unreachable);
    }

    /// (Re)makes the groups for the renderer's stream, terrain and targets when any of them is new.
    fn bind(c: *Clipmap, r: *render.Renderer, allocator: std.mem.Allocator) !void {
        const d = r.device;
        const st = r.stream.?;
        const t = r.targets.?;
        const ground = if (r.terrain) |*x| .{ x.uniform_buffer, x.heights } else .{ c.no_terrain.uniform, c.no_terrain.heights };
        const panes = if (r.panes) |x| x.rows else c.probes;
        const movers = r.taa.transforms orelse c.probes;
        if (c.groups) |g| if (std.meta.eql(g.instances, st.instances) and std.meta.eql(g.terrain, ground[0]) and std.meta.eql(g.depth, t.depth) and std.meta.eql(g.panes, panes) and std.meta.eql(g.movers, movers)) return;
        const sky = r.sky.resources();
        var g: Groups = .{ .instances = st.instances, .terrain = ground[0], .depth = t.depth, .panes = panes, .movers = movers, .list = undefined, .splat = undefined, .inject = undefined, .gather = undefined, .rooms = undefined, .rays = undefined, .sun = undefined, .share = undefined, .held = undefined, .clean = undefined, .gloss = undefined, .mirror = undefined, .stats = undefined, .filter = undefined, .probes = try d.createBindGroup(c.probe_pipeline, &([_]gpu.Resource{ .{ .buffer = r.sky.gi.uniform }, .{ .buffer = c.grid }, .{ .buffer = c.probes } } ++ sky[0..@import("sky.zig").own_bindings.len].*)), .mist = try d.createBindGroup(c.mist_pipeline, &([_]gpu.Resource{ .{ .buffer = r.view_buffer }, .{ .texture = t.depth }, .{ .buffer = r.sky.gi.uniform }, .{ .buffer = c.probes } } ++ sky[0..6].*)) };
        for (0..level_count) |level| {
            const u = c.uniforms[level];
            const build = [_]gpu.Resource{
                .{ .buffer = r.view_buffer }, .{ .buffer = u },         .{ .buffer = st.instances }, .{ .buffer = st.instance_meshes }, .{ .buffer = st.meshes },
                .{ .buffer = c.list },        .{ .buffer = st.voxels }, .{ .buffer = c.accum },
            };
            g.list[level] = try d.createBindGroup(c.list_pipeline, build[0..6]);
            g.splat[level] = try d.createBindGroup(c.splat_pipeline, &build);
            const inject = [_]gpu.Resource{ .{ .buffer = u }, .{ .buffer = c.accum }, .{ .buffer = c.grid }, .{ .buffer = ground[0] }, .{ .texture = ground[1] } } ++ sky[0 .. inject_bindings.len - 5].*;
            for (&g.inject[level], c.inject_pipelines, [_]usize{ inject.len, inject.len - 3, 3 }) |*group, p, n| group.* = try d.createBindGroup(p, inject[0..n]);
        }
        if (c.rooms) |*x| if (x.traced != null and (x.rays == null or !std.meta.eql(x.rays.?.of, st.instances))) {
            if (x.rays) |*old| old.deinit(allocator);
            x.rays = null;
            x.rays = try .init(r, allocator);
        };
        for (0..2) |slot| {
            const common = [_]gpu.Resource{ .{ .texture = r.sky.gi.texture }, .{ .buffer = r.sky.gi.uniform }, .{ .texture = c.moments.?[1 - slot] }, .{ .buffer = r.view_buffer }, .{ .texture = t.depth }, .{ .texture = t.ids } };
            const gather = common ++ [_]gpu.Resource{
                .{ .buffer = st.draws }, .{ .buffer = st.clusters }, .{ .buffer = st.materials }, .{ .buffer = c.grid }, .{ .texture = t.scene }, .{ .texture = if (r.canopy) |canopy| canopy.horizons else t.scene }, .{ .buffer = c.probes },
            };
            const air = sky[0..@import("sky.zig").own_bindings.len].*;
            g.gather[slot] = try d.createBindGroup(c.gather_pipeline, &(gather ++ air));
            if (c.rooms) |x| g.rooms[slot] = try d.createBindGroup(x.gather, &(gather ++ x.near.resources() ++ x.lookouts.resources() ++ air));
            if (c.rooms) |x| if (x.rays) |rays| {
                const y = x.traced.?;
                var own = gather;
                own[0] = .{ .texture = y.light[1 - slot] };
                own[1] = .{ .buffer = y.uniform };
                const all = own ++ x.near.resources() ++ x.lookouts.resources() ++ rays.resources(st, r.sampler, y.held, y.given, movers) ++ [_]gpu.Resource{ .{ .buffer = panes }, .{ .buffer = c.probes } } ++ sky[0 .. air.len + @import("shadow.zig").bindings.len].*;
                g.rays[slot] = try d.createBindGroup(y.passes.rays, &all);
                g.sun[slot] = try d.createBindGroup(y.passes.sun, all[0 .. all.len - @import("shadow.zig").bindings.len]);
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
            try x.lookouts.bind(r, &x.near, c.grid);
            const of = [_]gpu.Resource{ .{ .texture = x.reflected }, .{ .buffer = r.sky.gi.uniform }, .{ .texture = c.moments.?[0] }, .{ .buffer = r.view_buffer }, .{ .texture = t.depth } };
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
