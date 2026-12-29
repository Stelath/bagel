//! Culling, clustered LOD selection and shading, written once on the GPU interface. A frame is the sky's tables
//! that have gone stale (src/render/sky.zig), then these passes:
//!
//! 1. Compute. Each plain mesh's instance set is culled into its own indexed indirect draw. Every baked mesh
//!    shares one geometry stream (vertices, indices, clusters, materials and three texture arrays), and one
//!    dispatch sorts every baked instance by its size on screen: near ones are walked by a second dispatch,
//!    which selects (instance, cluster) pairs and appends each to one of four pair lists by its material:
//!    alpha-tested or not, two-sided or not. Far ones, under `far.switch_px` tall, are drawn from their mesh's
//!    voxel form: a third dispatch sorts them into one voxel draw per voxel level. Counts go straight into the
//!    draw arguments and never return to the CPU. This is pass one of two-pass occlusion culling (Haar and
//!    Aaltonen 2015; Nanite): what last frame's depth pyramid, seen from last frame's camera, hides is left for
//!    pass two.
//! 2. Visibility. The terrain's depth and id, and the grass's (made just before, src/render/grass.zig), then one indexed indirect draw per list writes depth and a 32-bit
//!    id per pixel: the pair in the upper 25 bits, the triangle in its cluster in the lower 7. One-sided lists
//!    are back-face culled, and only the alpha-tested lists read a texture and discard. Voxel splats write depth
//!    too, so they hide what is behind them in the pyramid. Over `far.band` metres past the switch an instance
//!    draws both ways, its clusters and its voxels keeping complementary pixels of an ordered dither.
//! 3. Occlusion, while any of it is on: a compute pass per level builds the depth pyramid from that depth; pass
//!    two of selection tests what pass one left against it and appends what it does not hide to the far end of
//!    the same lists; a second visibility pass draws those. Pass two's pyramid is the next frame's pass one's.
//!    Nothing visible is missed: whatever pass one did not draw is tested against this frame's own depth.
//! 4. Shading, into a 16-bit float target in linear scene-referred light: the resolve shades every pixel once
//!    from its id, or gives it the sky; then plain meshes, the terrain and the splats draw forward into the same
//!    colour and depth targets, the last two shading only the pixels they won in the visibility passes.
//! 5. Falling water, while any of it may be seen, over the scene (src/render/falls.zig). Then water, likewise: a copy of
//!    the scene with the water drawn over it (src/render/water.zig), which everything after reads in the scene's place.
//!    Glass the same way over both, while there is any in view (src/render/glass.zig).
//! 6. Tone: exposure and the tone curve, into the surface; with a lens or a grade (`Environment.lens`, `.grade`), its
//!    variant from src/render/lens.zig, whose depth of field comes before the anti-aliasing and whose glare after it.

const std = @import("std");
const gpu = @import("../gpu.zig");
const Shading = @import("shading.zig").Shading;
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const baked = @import("baked");
const lod = @import("lod.zig");
const Environment = @import("environment.zig").Environment;
const Sky = @import("sky.zig").Sky;
const sky_bindings = @import("sky.zig").bindings;
const terrain = @import("terrain.zig");
const Terrain = terrain.Terrain;
const canopy_layer = @import("canopy.zig");
const Canopy = canopy_layer.Canopy;
const Grass = @import("grass.zig").Grass;
const streamed = @import("streamed.zig");
const shadow = @import("shadow.zig");
const gi = @import("gi.zig");
const Meter = @import("meter.zig").Meter;
const world = @import("../world/world.zig");
const Taa = @import("taa.zig").Taa;
const Lens = @import("lens.zig").Lens;
const Between = @import("between.zig").Between;
const wind = @import("wind.zig");
const hairs = @import("hairs.zig");
const water = @import("water.zig");
const glass_layer = @import("glass.zig");
const falls = @import("falls.zig");
const skin_layer = @import("skin.zig");
const bend_layer = @import("bend.zig");
const pane_layer = @import("panes.zig");
const marks_layer = @import("marks.zig");
const grain_layer = @import("grains.zig");
const plume_layer = @import("plume.zig");
const pack_layer = @import("pack.zig");
const live = @import("live.zig");
const sea_layer = @import("sea.zig");
const world_format = @import("world_format");

pub const Instance = shared.Instance;

pub const Vertex = @import("mesh.zig").Vertex;

pub const Mesh = struct {
    vertices: []const Vertex,
    /// Triangle list, counter-clockwise seen from outside.
    indices: []const u32,
    /// Bounding sphere in the mesh's own space: xyz centre, w radius.
    bounds: math.Vec4,
    color: [3]f32 = @splat(0.5),
};

pub const MeshId = u32;

/// Must match [numthreads] in shaders/cull.slang, shaders/select.slang and shaders/pyramid.slang.
const workgroup_size = 64;
/// shaders/shared.slang's RETEST_THREADS: selection's pass two is this many threads, whatever it has to test.
pub const retest_threads = 65536;
/// shaders/shared.slang's WALK_LANES and PART_CLUSTERS: threads of selection's walk per part of an instance, and the most
/// clusters of one, up to 32 parts.
const walk_lanes = 32;
const part_clusters = 8192;
/// Depth pyramid levels at most: enough for a surface 65536 pixels wide.
const max_levels = 16;

/// The four pair lists, by the bits of shaders/shared.slang's `listOf`: alpha-tested 2, two-sided 1.
pub const list_count = 4;

/// Pairs each list holds, 8 bytes each. Pairs past `Renderer.capacity` are dropped and counted. Ids keep 25
/// bits for the pair's index in the four lists.
pub const pair_capacity = 1 << 20;

comptime {
    std.debug.assert(list_count * pair_capacity <= 1 << 25);
}

/// What a pixel of the id target holds where nothing was drawn; from `voxel_base` up to the terrain's, a voxel splat.
pub const no_id = 0xffff_ffff;
pub const voxel_base = 1 << 29;
pub const terrain_id = 0xffff_fffe;
pub const canopy_id = 0xffff_fffd;
pub const grass_id = 0xf800_0000;

/// Instances in the stream at most: their indices share a word with flags in selection's lists.
pub const max_instances = 1 << 23;
/// Far levels at most, two voxel draws each per pass.
const max_far_levels = shared.far_slots / 2;
/// Records in one voxel level at most: a splat's vertex index keeps 20 bits for its record and corner.
const max_level_records = 1 << 18;

pub const Far = lod.Far;

/// Voxels along the finest level of a form baked without `voxel_side`: what `Far.switch_px` is a size of.
const usual_voxel_side = 16;

/// Every pair draws this many indices, counting from 0; the visibility shader collapses those past its triangles.
const cluster_indices = blk: {
    var indices: [baked.max_triangles * 3]u32 = undefined;
    for (&indices, 0..) |*index, i| index.* = i;
    break :blk indices;
};

/// What a frame is drawn from.
pub const View = struct {
    /// With the jitter of temporal anti-aliasing while it is on (`Renderer.taa`), as every pass draws.
    view_proj: math.Mat4,
    /// Without it: for whatever must not shake with it, such as shadow cascades fitted to the view.
    unjittered: math.Mat4,
    /// Frustum planes, eye and error threshold, in the form the CPU reference takes them.
    lod: lod.View,
    /// The view ray through normalised device coordinates (x, y) is ray[2] + x ray[0] + y ray[1].
    ray: [3]math.Vec3,

    /// From `eye` towards `target` with Y up, onto a surface of `size` pixels, at one pixel of error.
    pub fn init(size: [2]u32, eye: math.Vec3, target: math.Vec3, fov_y: f32, near: f32) View {
        return tilted(size, eye, target, .{ 0, 1, 0 }, fov_y, near);
    }

    /// As `init`, with `above` up in the picture.
    pub fn tilted(size: [2]u32, eye: math.Vec3, target: math.Vec3, above: math.Vec3, fov_y: f32, near: f32) View {
        const aspect = @as(f32, @floatFromInt(size[0])) / @as(f32, @floatFromInt(size[1]));
        const view_proj = math.mul(math.perspective(fov_y, aspect, near), math.lookAt(eye, target, above));
        // The camera's axes, as `math.lookAt` builds them.
        const forward = math.normalize(target - eye);
        const right = math.normalize(math.cross(forward, above));
        const up = math.cross(right, forward);
        const t = @tan(fov_y / 2);
        return .{
            .view_proj = view_proj,
            .unjittered = view_proj,
            .lod = .{
                .planes = math.frustumPlanes(view_proj),
                .eye = eye,
                .proj_px = @as(f32, @floatFromInt(size[1])) / (2 * t),
                .threshold_px = 1,
                .near = near,
            },
            .ray = .{ right * splat(t * aspect), up * splat(t), forward },
        };
    }

    /// `v` through a lens as `Lens.wide` says, from the bottom of the picture to its top as much as before.
    pub fn through(v: View, by: f32) View {
        if (by == 0) return v;
        const t = math.length(v.ray[1]);
        const angle = std.math.atan(t);
        const wider = @sin(angle) / bent(by, angle, @cos(angle)) / t;
        var w = v;
        for ([_]*math.Mat4{ &w.view_proj, &w.unjittered }) |m| {
            for (m) |*column| {
                column[0] /= wider;
                column[1] /= wider;
            }
            m[0][2] = by;
        }
        for (w.ray[0..2]) |*r| r.* *= splat(wider);
        w.lod.proj_px /= wider;
        // Towards the picture's edge a lens under 1 draws things larger than in its middle, so they may be less coarse.
        const edge = @cos(@max(1 - by, 0) * angle);
        w.lod.threshold_px *= edge * edge;
        w.lod.planes = everywhere;
        return w;
    }

    /// As it was given to `through`: the shaders' `wideOf`.
    pub fn wide(v: View) f32 {
        return v.unjittered[0][2];
    }
};

/// Planes that everything is inside of.
pub const everywhere: [6]math.Vec4 = @splat(.{ 0, 0, 0, 1 });

/// What the shaders' `throughLens` divides by for a point a metre off, `angle` off the axis and `ahead` along it.
pub fn bent(wide: f32, angle: f32, ahead: f32) f32 {
    if (angle < 1e-3) return ahead;
    const c = 1 - wide;
    const r = if (c > 1e-3) @tan(@min(c * angle, 1.5)) / c else if (c < -1e-3) @sin(@min(-c * angle, std.math.pi / 2.0)) / -c else angle;
    return @sin(angle) / r;
}

test "a wide lens" {
    const flat = View.init(.{ 1920, 1080 }, .{ 3, 2, 1 }, .{ 3, 2, 0 }, 1.9, 0.1);
    try std.testing.expectEqual(flat, flat.through(0));
    for ([_]f32{ 0.5, 1, 1.5 }) |by| {
        const v = flat.through(by);
        // The top of the picture is where it was, 1.9 / 2 radians up.
        const up: math.Vec3 = .{ 0, @sin(0.95), -@cos(0.95) };
        const p = math.mulVec(v.view_proj, math.Vec4{ 3 + 5 * up[0], 2 + 5 * up[1], 1 + 5 * up[2], 1 });
        try std.testing.expectApproxEqAbs(@as(f32, 1), p[1] / (5 * bent(by, 0.95, up[2] * -1)), 1e-4);
        try std.testing.expectEqual(by, v.wide());
        // Only the one that draws things larger towards the edge asks for finer ones.
        try std.testing.expectEqual(by < 1, v.lod.threshold_px < flat.lod.threshold_px);
        // Near the middle it is an ordinary picture.
        try std.testing.expectApproxEqAbs(@as(f32, 1), bent(by, 0.01, @cos(0.01)), 2e-4);
    }
}

/// Shaders take light in units of this many lux (and lux per steradian), so a sunlit white surface reads about
/// 40 and the scene's 16-bit float target holds highlights a thousand times brighter before it overflows.
pub const light_unit = 1024;

/// The material fields that name a texture, each with its arrays' format uncompressed, and its compressed format
/// on the GPU and as baked; arrays are compressed where the device samples it and every texture in them is.
const kinds = .{
    .{ "base_color_texture", gpu.TextureFormat.rgba8_unorm_srgb, gpu.TextureFormat.bc7_rgba_unorm_srgb, baked.Format.bc7_srgb },
    .{ "normal_texture", gpu.TextureFormat.rgba8_unorm, gpu.TextureFormat.bc5_rg_unorm, baked.Format.bc5_unorm },
    .{ "metallic_roughness_texture", gpu.TextureFormat.rgba8_unorm, gpu.TextureFormat.bc7_rgba_unorm, baked.Format.bc7_unorm },
};

/// Texture arrays per kind, one per size class, so a texture keeps its own size without padding to the largest.
/// Four, since WebGPU lets a stage sample 16 textures: the resolve's ids, 3 kinds of 4 and the sky's 2.
const size_classes = 4;

/// The first texture of `mesh` the material arrays cannot hold, if any.
pub fn unsupportedTexture(mesh: baked.Mesh) ?u32 {
    for (mesh.textures, 0..) |t, i| if (t.width != t.height or !std.math.isPowerOfTwo(t.width)) return @intCast(i);
    return null;
}

pub const Renderer = struct {
    device: *gpu.Device,
    cull_pipeline: gpu.ComputePipeline,
    forward_pipeline: Shading,
    /// The forward and resolve pipelines under weather (their shaders built with WEATHER), with the same groups.
    weather_pipelines: struct { forward: Shading, resolve: Shading },
    /// The camera's selection, visibility and resolve under wind (shaders built with WIND), made with the first frame
    /// with wind, so a game without it compiles none; on the same groups but the opaque lists'. The sun's cascades
    /// are drawn still.
    wind_pipelines: ?WindPipelines = null,
    /// Selection's pass one, its walk, then pass two.
    select_pipelines: [3]gpu.ComputePipeline,
    /// Sorts each pass's far entries into the far list.
    far_pipeline: gpu.ComputePipeline,
    /// Splats of the visibility passes, outside the band, then in it.
    voxel_pipelines: [2]gpu.RenderPipeline,
    /// The depth pyramid's first level, from the depth, then each further level.
    pyramid_pipelines: [2]gpu.ComputePipeline,
    /// One per pair list.
    visibility_pipelines: [list_count]gpu.RenderPipeline,
    /// Desktop hardware mesh shader pipelines (Metal 3 / VK_EXT_mesh_shader) when supported.
    mesh_visibility: ?[list_count]gpu.RenderPipeline = null,
    mesh_voxel: ?[2]gpu.RenderPipeline = null,
    far_slot_buffers: ?[2 * shared.far_slots]gpu.Buffer = null,
    resolve_pipeline: Shading,
    tone_pipeline: gpu.RenderPipeline,
    /// The self-test's forward reference for the resolve: back-face culled, then not.
    reference_pipelines: [2]gpu.RenderPipeline,
    /// `cluster_indices`, the index buffer of every pair list's draw.
    cluster_indices: gpu.Buffer,
    /// Trilinear, repeating, anisotropic: for every material texture.
    sampler: gpu.Sampler,
    /// `shared.View` and `shared.Tone`, rewritten each frame; one `shared.List` per list, pass one's then pass two's.
    view_buffer: gpu.Buffer,
    tone_buffer: gpu.Buffer,
    list_buffers: [2 * list_count]gpu.Buffer,
    /// `shared.Occlusion` for selection's pass one (last frame's pyramid) and pass two (this frame's), rewritten
    /// each frame; one `shared.PyramidLevel` per level of the pyramid.
    occlusion_buffers: [2]gpu.Buffer,
    level_buffers: [max_levels]gpu.Buffer,
    /// Every level of the depth pyramid, grown with the surface; `pyramid_texels` it holds.
    pyramid: ?gpu.Buffer = null,
    pyramid_texels: usize = 0,
    /// The pyramid's view once a frame has built it, until the surface changes size; pass one tests against it.
    history: ?shared.Occlusion = null,
    /// The parts of culling switched on.
    culling: shared.Culling = .{},
    far: Far = .{},
    /// How finely live water is worked out, from the next frame on.
    live_detail: live.Detail = .{},
    /// Per-mesh projected diameters. Zero inherits the switch or keeps all detail.
    detail: std.ArrayList(struct { name: []const u8 = "", switch_px: f32 = 0, minimum_px: f32 = 0, mineral: bool = false, voxels: bool = true, slices: [2 * shared.mesh_slices][4]f32 = @splat(@splat(0)) }) = .empty,
    canopy_start: f32 = 0,
    /// Per mesh in `baked`, per material: how it moves in the wind (`setWind`).
    wind: std.ArrayList([]wind.Response) = .empty,
    /// The wind of the last `render`, all zero for none.
    wind_now: shared.Wind = .{},
    /// How far that went since the `render` before, `wind.way`.
    wind_went: f32 = 0,
    /// What each pass of the last frame did, after the sky's, for `Device.passTimes`.
    pass_labels: [128][]const u8 = undefined,
    pass_count: usize = 0,
    sky: Sky,
    /// Null until the first frame, then rebuilt whenever the surface changes size.
    targets: ?Targets = null,
    meshes: std.ArrayList(GpuMesh) = .empty,
    /// Plain meshes' instance sets.
    sets: std.ArrayList(Set) = .empty,
    /// Copies of every baked mesh, to build the stream from; and every baked instance with its mesh's index in `baked`.
    baked: std.ArrayList(baked.Mesh) = .empty,
    baked_instances: std.ArrayList(Instance) = .empty,
    /// The baked mesh of each, `shared.moves` with it once it has been moved.
    instance_meshes: std.ArrayList(u32) = .empty,
    /// Whether any has.
    moving: bool = false,
    /// `lod.Walk.bounds` and `places` of each mesh in `baked`.
    bounds: std.ArrayList([]lod.Bounds) = .empty,
    places: std.ArrayList([]baked.Place) = .empty,
    /// Built before the first frame and again before the frame after any baked mesh or instance is added.
    stream: ?*Stream = null, // apart: it is most of the renderer, which a Debug build copies about as it sets up
    stale: bool = true,
    /// The largest side in texels a material texture is drawn at, a power of two; larger ones lose their finest
    /// levels. Read when the stream is built.
    texture_size: u32 = 4096,
    /// Pairs each list keeps this frame, at most `pair_capacity`.
    capacity: u32 = pair_capacity,
    /// Keeps the pair lists of the last frame instead of selecting again, so frames read back one after the
    /// other see the same lists, which selection fills in no fixed order.
    freeze: bool = false,
    /// Shades the pair lists forward, as each fragment is rasterised, instead of through the visibility buffer;
    /// the self-test's reference for the resolve.
    reference: bool = false,
    /// A baked world's ground and streamed instances, from `drawWorld` on.
    terrain: ?Terrain = null,
    streamed: ?streamed.Streamed = null,
    /// The world's forest past `far.handover`, from `drawCanopy` on.
    canopy: ?Canopy = null,
    /// The blades of the ground layers that grow them, from `drawWorld` on; `grass.?.on` to draw them.
    grass: ?Grass = null,
    /// The sun's shadows, and the passes that draw them.
    shadows: shadow.Settings = .{},
    cascades: shadow.Cascades,
    /// Indirect light, and the clipmap and passes that gather it.
    gi: gi.Settings = .{},
    clipmap: gi.Clipmap,
    /// The scene's exposure meter (`Environment.follow_scene`), on by default: `meter.on`.
    meter: Meter,
    /// Temporal anti-aliasing and render scale, on by default: `taa.on`, `taa.scale`, and `taa.cut()` when the camera jumps.
    taa: Taa,
    /// Made with the first frame that has a lens or a grade, so a game without either compiles none of it.
    lens: ?Lens = null,
    between: Between = .{},
    /// Off, the environment's lens, or its grade but for the white balance, is left out, for diagnostics.
    lens_on: bool = true,
    grade_on: bool = true,
    /// Draws one part of the picture in its place, for diagnostics.
    show: shadow.Show = .picture,
    frame_seconds: f32 = 1.0 / 60.0,
    last_wind: ?shared.Wind = null,
    /// The world's water, from `drawWater` on: `water.on`, `water.ripples`.
    water: ?water.Water = null,
    /// Light under skin, in a game with a package that leaves it to this.
    skin: ?skin_layer.Skin = null,
    /// Meshes that are bent, from the first `bend` on.
    bender: ?bend_layer.Bender = null,
    /// Glass, from the first `addGlass` on.
    glass: ?glass_layer.Layer = null,
    /// Falling water, from `drawFalls` on.
    falls: ?falls.Falls = null,
    cascade: ?@import("cascade.zig").Cascade = null,
    surf: ?@import("surf.zig").Surf = null,
    plunge: ?@import("plunge.zig").Plunge = null,
    /// Marks in the ground, from `drawMarks` on.
    marks: ?marks_layer.Marks = null,
    /// Loose matter in the air and lying about, from `drawGrains` on.
    grains: ?grain_layer.Grains = null,
    /// A thick cloud of what is thrown up fast, from `drawPlume` on.
    plume: ?plume_layer.Plume = null,
    loose: pack_layer.Loose = .{},
    /// Loose ground, from `layPack` on.
    pack: ?pack_layer.Pack = null,
    /// The last one taken away, whose memory the next takes over.
    spare_pack: ?pack_layer.Pack = null,
    grain_tone: ?struct { picture: gpu.Texture, group: gpu.BindGroup } = null,
    /// Panes of glass, from `drawPanes` on.
    panes: ?pane_layer.Panes = null,
    /// What they bind, made again with the targets and when light indoors goes on or off.
    pane_group: ?pane_layer.Panes.Group = null,

    const GpuMesh = union(enum) {
        plain: struct { vertices: gpu.Buffer, indices: gpu.Buffer, index_count: u32, bounds: math.Vec4, color: [3]f32 },
        /// Into `baked`.
        baked: u32,
    };

    pub const Set = struct {
        mesh: MeshId,
        count: u32,
        camera: gpu.Buffer,
        instances: gpu.Buffer,
        /// Visible instance indices.
        list: gpu.Buffer,
        /// One `shared.DrawArgs`, readable with `Frame.readBuffer`.
        args: gpu.Buffer,
        cull_group: gpu.BindGroup,
        draw_group: gpu.BindGroup,
    };

    /// The geometry stream of every baked mesh, and the pair lists. Its buffers stay until the device goes,
    /// since the GPU interface frees only textures one by one.
    pub const Stream = struct {
        vertices: gpu.Buffer,
        /// Each mesh's, counting from its first vertex in `vertices`.
        indices: gpu.Buffer,
        /// Each mesh's, pointing into `indices` and at materials in `materials`.
        clusters: gpu.Buffer,
        /// `shared.Selectable` per cluster, in the same order.
        selectables: gpu.Buffer,
        /// `shared.BakedMesh` per baked mesh.
        meshes: gpu.Buffer,
        instances: gpu.Buffer,
        instance_meshes: gpu.Buffer,
        instance_count: u32,
        /// Entries the walk list may hold past one an instance.
        more_parts: u32,
        /// `baked.Material`s, each mesh's in turn, with texture indices turned into size classes and layers.
        materials: gpu.Buffer,
        /// One per size class of each entry of `kinds`; a class no texture is in gets a 1x1 array.
        arrays: [kinds.len][size_classes]gpu.Texture,
        /// The four lists, `pair_capacity` pairs apart.
        draws: gpu.Buffer,
        /// One `shared.Counts`: a `shared.ClusterArgs` per list, pass one's then pass two's, readable with
        /// `Frame.readBuffer`, then what pass one left for pass two.
        args: gpu.Buffer,
        /// `instance_count` words each: the instances pass one left for pass two, its walk list and the far
        /// entries; then the pairs pass one left for pass two, at most `list_count * pair_capacity`.
        retest: gpu.Buffer,
        /// A `shared.FarLevel` per voxel level of every mesh drawn as voxels, then their records, then each
        /// record's voxel, four to a 16-byte word from `far_positions`.
        voxels: gpu.Buffer,
        far_positions: u32,
        /// Far instances sorted by voxel draw, after `shared.far_header` words saying where each draw starts.
        far_list: gpu.Buffer,
        /// Index buffer of every voxel draw: one triangle per record.
        splat_indices: gpu.Buffer,
        /// Records of each far level.
        far_records: [max_far_levels]u32,
        /// Where each voxel draw's indices start in `splat_indices`.
        far_first: [2 * shared.far_slots]u32,
        far_level_count: u32,
        /// The far list's sort for each pass, and the voxel pipelines'.
        far_groups: [2]gpu.BindGroup,
        voxel_groups: [2]gpu.BindGroup,
        /// Pass one's lists, then pass two's; and under wind, from its first frame, the opaque lists' own, which read
        /// the materials too.
        visibility_groups: [2 * list_count]gpu.BindGroup,
        wind_groups: ?[2 * list_count]gpu.BindGroup = null,
        stand_group: gpu.BindGroup = undefined,
        mesh_vis_groups: ?[2 * list_count]gpu.BindGroup = null,
        mesh_wind_groups: ?[2 * list_count]gpu.BindGroup = null,
        mesh_voxel_groups: ?[2 * shared.far_slots]gpu.BindGroup = null,
        meshlets: ?gpu.Buffer = null,
        meshlet_verts: ?gpu.Buffer = null,
        meshlet_tris: ?gpu.Buffer = null,
        reference_groups: [2 * list_count]gpu.BindGroup,
    };

    /// The resolve's without and with weather.
    const WindPipelines = struct { select: [3]gpu.ComputePipeline, visibility: [list_count]gpu.RenderPipeline, mesh_visibility: ?[list_count]gpu.RenderPipeline = null, resolve: [2]Shading, stand: gpu.ComputePipeline, last: gpu.Buffer };

    pub const Targets = struct {
        size: [2]u32,
        /// Sampled by the pyramid's first level.
        depth: gpu.Texture,
        /// `r32_uint`: the visibility pass's ids.
        ids: gpu.Texture,
        /// `rgba16_float`: linear scene-referred light, before exposure.
        scene: gpu.Texture,
        resolve_group: gpu.BindGroup,
        tone_group: gpu.BindGroup,
        meter_group: gpu.BindGroup,
        /// With water: its target and the groups that read it.
        water: ?water.Water.Target,
        glass: ?glass_layer.Layer.Target,
        falls: ?falls.Falls.Groups,
        skin: ?skin_layer.Skin.Target,
        /// Selection's pass one, its walk and pass two, which read the stream and the pyramid.
        select_groups: [3]gpu.BindGroup,
        /// The pyramid's levels at this size, and its batched 4-level compute passes.
        levels: [max_levels]shared.PyramidLevel,
        level_count: usize,
        pyramid_passes: [4]u32,
        pyramid_pass_count: usize,
        pyramid_groups: [4]gpu.BindGroup,
    };

    pub fn init(device: *gpu.Device) !Renderer {
        const d = device;
        const indices = try d.createBuffer(.{ .size = @sizeOf(@TypeOf(cluster_indices)), .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(indices, 0, std.mem.asBytes(&cluster_indices));
        const visibility = try d.createShaderModule(@embedFile("shaders/visibility"));
        const reference = try d.createShaderModule(@embedFile("shaders/reference"));
        const select = try d.createShaderModule(@embedFile("shaders/select"));
        const pyramid = try d.createShaderModule(@embedFile("shaders/pyramid"));
        const voxel = try d.createShaderModule(@embedFile("shaders/voxel"));
        // Reversed depth: near is 1, so nearer means greater.
        const depth: gpu.DepthState = .{ .compare = .greater, .write = true };
        const forward: gpu.RenderPipelineDesc = .{
            .module = undefined,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .vertex = .{ .stride = @sizeOf(Vertex), .attributes = &.{
                .{ .format = .float32x3, .offset = @offsetOf(Vertex, "position"), .location = 0 },
                .{ .format = .float32x3, .offset = @offsetOf(Vertex, "normal"), .location = 1 },
            } },
            .color_format = .rgba16_float,
            .depth = depth,
            .cull_mode = .back,
            .bindings = &([_]gpu.Binding{ .uniform, .storage, .storage } ++ sky_bindings),
        };
        var self: Renderer = .{
            .device = d,
            .skin = if (@import("build_options").spreads) try .init(d) else null,
            .cull_pipeline = try d.createComputePipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/cull")),
                .entry = "cs_main",
                .workgroup_size = workgroup_size,
                .bindings = &.{ .uniform, .storage, .storage, .storage },
            }),
            .forward_pipeline = try .init(d, forward, "mesh"),
            .weather_pipelines = .{ .forward = try .init(d, forward, "mesh_weather"), .resolve = try .init(d, resolving, "resolve_weather") },
            .select_pipelines = undefined,
            .far_pipeline = try d.createComputePipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/far")),
                .entry = "cs_main",
                .workgroup_size = workgroup_size,
                .bindings = &.{ .uniform, .uniform, .storage, .storage, .storage },
            }),
            .voxel_pipelines = undefined,
            .pyramid_pipelines = undefined,
            .visibility_pipelines = undefined,
            .resolve_pipeline = try .init(d, resolving, "resolve"),
            .tone_pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/tone")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = d.colorFormat(),
                .cull_mode = .none,
                .bindings = &.{ .uniform, .texture, .storage },
            }),
            .reference_pipelines = undefined,
            .cluster_indices = indices,
            .sampler = try d.createSampler(.{ .max_anisotropy = 8 }),
            .view_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.View), .usage = .{ .uniform = true, .copy_dst = true } }),
            .tone_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.Tone), .usage = .{ .uniform = true, .copy_dst = true } }),
            .list_buffers = undefined,
            .occlusion_buffers = undefined,
            .level_buffers = undefined,
            .sky = try .init(d),
            .cascades = try .init(d),
            .clipmap = try .init(d),
            .meter = try .init(d),
            .taa = try .init(d),
        };
        try selectPipelines(d, select, &self.select_pipelines);
        for (&self.voxel_pipelines, [_][:0]const u8{ "vs_solid", "vs_main" }, [_][:0]const u8{ "fs_id", "fs_id_band" }) |*pipeline, vs_entry, entry| pipeline.* = try d.createRenderPipeline(.{
            .module = voxel,
            .vertex_entry = vs_entry,
            .fragment_entry = entry,
            .color_format = .r32_uint,
            .depth = depth,
            .cull_mode = .none,
            .bindings = &voxel_bindings,
        });
        for (&self.pyramid_pipelines, [_][:0]const u8{ "cs_first", "cs_down" }, [_][]const gpu.Binding{ &.{ .uniform, .storage, .texture }, &.{ .uniform, .storage } }) |*pipeline, entry, bindings|
            pipeline.* = try d.createComputePipeline(.{ .module = pyramid, .entry = entry, .workgroup_size = workgroup_size, .bindings = bindings });
        for (&self.occlusion_buffers) |*b| b.* = try d.createBuffer(.{ .size = @sizeOf(shared.Occlusion), .usage = .{ .uniform = true, .copy_dst = true } });
        for (&self.level_buffers) |*b| b.* = try d.createBuffer(.{ .size = @sizeOf(shared.PyramidLevel), .usage = .{ .uniform = true, .copy_dst = true } });
        try visibilityPipelines(d, visibility, visibility_opaque_bindings, &self.visibility_pipelines);
        if (d.supportsMeshShaders()) {
            const vis_mesh_mod = try d.createShaderModule(@embedFile("shaders/visibility_mesh"));
            var mv: [list_count]gpu.RenderPipeline = undefined;
            try meshVisibilityPipelines(d, vis_mesh_mod, mesh_visibility_opaque_bindings, &mv);
            self.mesh_visibility = mv;
            const vox_mesh_mod = try d.createShaderModule(@embedFile("shaders/voxel_mesh"));
            var mvox: [2]gpu.RenderPipeline = undefined;
            for (&mvox, [_][:0]const u8{ "fs_id", "fs_id_band" }) |*pipeline, entry| pipeline.* = try d.createMeshPipeline(.{
                .module = vox_mesh_mod,
                .mesh_entry = "ms_voxel",
                .fragment_entry = entry,
                .color_format = .r32_uint,
                .depth = depth,
                .cull_mode = .none,
                .bindings = &mesh_voxel_bindings,
                .workgroup_size = 64,
            });
            self.mesh_voxel = mvox;
            var slot_bufs: [2 * shared.far_slots]gpu.Buffer = undefined;
            for (&slot_bufs, 0..) |*buf, slot|
                buf.* = try self.upload(std.mem.asBytes(&shared.List{ .index = @intCast(slot), .top = 0 }), .{ .uniform = true, .copy_dst = true });
            self.far_slot_buffers = slot_bufs;
        }
        for (&self.list_buffers, 0..) |*buffer, i|
            buffer.* = try self.upload(std.mem.asBytes(&shared.List{ .index = @intCast(i % list_count), .top = @intFromBool(i >= list_count) }), .{ .uniform = true, .copy_dst = true });
        for (&self.reference_pipelines, [_]gpu.CullMode{ .back, .none }) |*pipeline, cull| pipeline.* = try d.createRenderPipeline(.{
            .module = reference,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = depth,
            .cull_mode = cull,
            .bindings = &(reference_bindings ++ sky_bindings),
        });
        return self;
    }

    pub const select_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .storage };

    /// Selection's pass one, its walk and pass two, from `module`.
    fn selectPipelines(d: *gpu.Device, module: gpu.ShaderModule, to: *[3]gpu.ComputePipeline) !void {
        for (to, [_][:0]const u8{ "cs_first", "cs_walk", "cs_second" }, 0..) |*pipeline, entry, i| pipeline.* = try d.createComputePipeline(.{
            .module = module,
            .entry = entry,
            .workgroup_size = workgroup_size,
            // Pass one reads neither clusters nor pairs.
            .bindings = if (i == 0) select_bindings[0..8] else &select_bindings,
        });
    }

    /// A visibility pipeline per list from `module`, the opaque lists' taking the first `opaque_bindings`.
    fn visibilityPipelines(d: *gpu.Device, module: gpu.ShaderModule, opaque_bindings: usize, to: *[list_count]gpu.RenderPipeline) !void {
        for (to, 0..) |*pipeline, i| {
            const alpha_tested = i & 2 != 0;
            pipeline.* = try d.createRenderPipeline(.{
                .module = module,
                .vertex_entry = if (alpha_tested) "vs_alpha" else "vs_opaque",
                .fragment_entry = if (alpha_tested) "fs_alpha" else "fs_opaque",
                .color_format = .r32_uint,
                // Reversed depth: near is 1, so nearer means greater.
                .depth = .{ .compare = .greater, .write = true },
                .cull_mode = if (i & 1 != 0) .none else .back,
                .bindings = if (alpha_tested) &visibility_alpha_bindings else visibility_alpha_bindings[0..opaque_bindings],
            });
        }
    }

    fn meshVisibilityPipelines(d: *gpu.Device, module: gpu.ShaderModule, opaque_bindings: usize, to: *[list_count]gpu.RenderPipeline) !void {
        for (to, 0..) |*pipeline, i| {
            const alpha_tested = i & 2 != 0;
            pipeline.* = try d.createMeshPipeline(.{
                .module = module,
                .mesh_entry = if (alpha_tested) "ms_alpha" else "ms_opaque",
                .fragment_entry = if (alpha_tested) "fs_alpha" else "fs_opaque",
                .color_format = .r32_uint,
                .depth = .{ .compare = .greater, .write = true },
                .cull_mode = if (i & 1 != 0) .none else .back,
                .bindings = if (alpha_tested) &mesh_visibility_alpha_bindings else mesh_visibility_alpha_bindings[0..opaque_bindings],
                .workgroup_size = 64,
            });
        }
    }

    const resolving: gpu.RenderPipelineDesc = .{
        .module = undefined,
        .vertex_entry = "vs_main",
        .fragment_entry = "fs_main",
        .color_format = .rgba16_float,
        // Drawn in the pass that keeps the visibility pass's depth for the forward draws.
        .depth = .{ .compare = .always, .write = false },
        .cull_mode = .none,
        .bindings = &(resolve_bindings ++ sky_bindings),
    };

    /// Whether mesh shaders draw what moves in the wind too. On an RTX 5080 they take a third longer than the vertex shader for it,
    /// though they are quicker at what stands still. Not measured on Metal.
    const wind_meshes = @import("build_options").gpu == .metal;

    /// The wind's pipelines, made with the first frame that has wind, and the stream's groups for them.
    fn windPipelines(self: *Renderer) !*const WindPipelines {
        const d = self.device;
        if (self.wind_pipelines == null) {
            var p: WindPipelines = undefined;
            p.mesh_visibility = null;
            try selectPipelines(d, try d.createShaderModule(@embedFile("shaders/select_wind")), &p.select);
            try visibilityPipelines(d, try d.createShaderModule(@embedFile("shaders/visibility_wind")), visibility_opaque_bindings + 1, &p.visibility);
            if (wind_meshes and self.mesh_visibility != null) {
                var mv: [list_count]gpu.RenderPipeline = undefined;
                try meshVisibilityPipelines(d, try d.createShaderModule(@embedFile("shaders/visibility_mesh_wind")), mesh_visibility_opaque_bindings + 1, &mv);
                p.mesh_visibility = mv;
            }
            p.resolve = .{ try .init(d, resolving, "resolve_wind"), try .init(d, resolving, "resolve_weather_wind") };
            p.stand = try d.createComputePipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/windstand")),
                .entry = "cs_main",
                .workgroup_size = 64,
                .bindings = &.{ .uniform, .uniform, .storage, .storage, .storage },
            });
            p.last = try d.createBuffer(.{ .size = @sizeOf(shared.Wind), .usage = .{ .uniform = true, .copy_dst = true } });
            self.wind_pipelines = p;
        }
        const p = &self.wind_pipelines.?;
        const s = self.stream.?;
        if (s.wind_groups == null) {
            s.stand_group = try d.createBindGroup(p.stand, &.{ .{ .buffer = self.view_buffer }, .{ .buffer = p.last }, .{ .buffer = s.instances }, .{ .buffer = s.instance_meshes }, .{ .buffer = s.meshes } });
            var groups: [2 * list_count]gpu.BindGroup = undefined;
            for (&groups, s.visibility_groups, self.list_buffers, 0..) |*g, own, list, i| g.* = if (i & 2 != 0) own else try d.createBindGroup(p.visibility[i % list_count], &.{
                .{ .buffer = self.view_buffer }, .{ .buffer = list },      .{ .buffer = s.instances }, .{ .buffer = s.clusters },
                .{ .buffer = s.draws },          .{ .buffer = s.indices }, .{ .buffer = s.vertices },  .{ .buffer = s.materials },
            });
            s.wind_groups = groups;
        }
        if (p.mesh_visibility) |mv| if (s.mesh_vis_groups) |vis_groups| if (s.mesh_wind_groups == null) {
            var groups: [2 * list_count]gpu.BindGroup = undefined;
            for (&groups, vis_groups, self.list_buffers, 0..) |*g, own, list, i| g.* = if (i & 2 != 0) own else try d.createBindGroup(mv[i % list_count], &.{
                .{ .buffer = self.view_buffer }, .{ .buffer = list },         .{ .buffer = s.instances },       .{ .buffer = s.clusters },
                .{ .buffer = s.draws },          .{ .buffer = s.meshlets.? }, .{ .buffer = s.meshlet_verts.? }, .{ .buffer = s.meshlet_tris.? },
                .{ .buffer = s.vertices },       .{ .buffer = s.args },       .{ .buffer = s.materials },
            });
            s.mesh_wind_groups = groups;
        };
        return p;
    }

    /// Bindings of shaders/visibility.slang; the opaque lists' pipelines take only the first ones.
    pub const visibility_alpha_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage } ++ @as([size_classes]gpu.Binding, @splat(.texture)) ++ [_]gpu.Binding{.sampler};
    pub const visibility_opaque_bindings = 7;
    const mesh_visibility_alpha_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .storage } ++ @as([size_classes]gpu.Binding, @splat(.texture)) ++ [_]gpu.Binding{.sampler};
    const mesh_visibility_opaque_bindings = 10;
    pub const voxel_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .storage };
    const mesh_voxel_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage };
    const material_bindings = @as([kinds.len * size_classes]gpu.Binding, @splat(.texture)) ++ [_]gpu.Binding{.sampler};
    pub const resolve_bindings = [_]gpu.Binding{ .uniform, .texture, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .storage } ++ material_bindings;
    pub const reference_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage, .storage, .storage, .storage } ++ material_bindings;

    /// GPU objects belong to the device and go with `Device.deinit`.
    pub fn deinit(self: *Renderer, allocator: std.mem.Allocator) void {
        self.taa.deinit(self.device);
        self.between.deinit(self.device);
        for (self.baked.items) |m| freeMesh(allocator, m);
        self.baked.deinit(allocator);
        self.detail.deinit(allocator);
        for (self.wind.items) |w| allocator.free(w);
        self.wind.deinit(allocator);
        for (self.bounds.items) |b| allocator.free(b);
        self.bounds.deinit(allocator);
        for (self.places.items) |p| allocator.free(p);
        self.places.deinit(allocator);
        if (self.bender) |*b| b.deinit(allocator);
        self.baked_instances.deinit(allocator);
        self.instance_meshes.deinit(allocator);
        self.meshes.deinit(allocator);
        self.sets.deinit(allocator);
        if (self.terrain) |*t| t.deinit(allocator);
        if (self.pack) |*p| p.deinit(self.device, allocator);
        if (self.spare_pack) |*p| p.deinit(self.device, allocator);
        if (self.streamed) |*s| s.deinit(allocator);
        if (self.clipmap.rooms) |*x| if (x.rays) |*rays| rays.deinit(allocator);
        if (self.stream) |s| allocator.destroy(s);
        if (self.canopy) |*c| c.deinit(allocator);
        if (self.water) |*w| w.deinit(allocator);
        if (self.panes) |*g| g.deinit(self.device, allocator);
        if (self.marks) |*m| m.deinit(self.device);
        if (self.grains) |*g| g.deinit(self.device);
        if (self.plume) |*p| p.deinit(self.device);
        if (self.glass) |*g| g.deinit(allocator);
        if (self.falls) |*f| f.deinit(allocator);
        if (self.cascade) |*c| c.deinit(self.device);
        if (self.surf) |*s| s.deinit(self.device);
        if (self.plunge) |*p| p.deinit(self.device);
        if (self.grass) |*g| g.deinit(allocator);
    }

    /// Draws `w`'s terrain, its ground blended from `layers` (see shaders/terrain.slang), and its streamed
    /// instances with a baked mesh per kind, from the next frame on. `w` must outlive the renderer; its changes
    /// reach the GPU through `applyWorld`.
    pub fn drawWorld(self: *Renderer, allocator: std.mem.Allocator, w: *const world.World, world_kinds: []const streamed.Kind, layers: []const terrain.Layer) !void {
        self.terrain = try .init(self.device, allocator, w.index, w.ground, layers, self.texture_size, sky_bindings, self.sky.resources());
        self.grass = try Grass.init(self.device, allocator, &self.terrain.?, layers, self.view_buffer, sky_bindings, self.sky.resources());
        self.streamed = try .init(allocator, w, world_kinds);
        var leaves: canopy_layer.Leaves = .{};
        for (world_kinds, w.index.kind_totals) |k, n| if (k.mesh) |m| leaves.add(self.baked.items[m], n);
        self.terrain.?.selection.uniform.leaf = leaves.mean();
        self.stale = true;
    }

    /// Draws the forest of the world `drawWorld` draws past `handover` metres from the eye from the world's canopy
    /// maps `shape` and `look` (src/world/format.zig), and its instances only nearer than that and over the
    /// `far.handover_band` past it, from the next frame on.
    pub fn drawCanopy(self: *Renderer, allocator: std.mem.Allocator, shape: []const u8, look: []const u8, handover: f32) !void {
        const t = if (self.terrain) |*t| t else return error.NoWorldDrawn;
        self.canopy = try .init(self.device, allocator, t, self.view_buffer, shape, look, sky_bindings, self.sky.resources());
        if (self.grass) |*g| {
            const shelter = try allocator.alloc(u8, @as(usize, g.texels) * g.texels);
            allocator.free(g.shelter);
            g.shelter = shelter;
            for (shelter, 0..) |*v, i| v.* = world_format.canopyCover(shape, g.texels, i);
        }
        self.far.handover = handover;
        self.canopy_start = handover;
        self.clipmap.groups = null;
        if (self.water != null) if (self.targets) |targets| try self.buildTargets(targets.size);
    }

    /// Draws water of `medium` along the stream `lines` (`World.stream`) of the world `drawWorld` draws, whose
    /// `ground` hides it from the eye, and a sea if given, from the next frame on. Both must outlive the renderer.
    pub fn drawWater(self: *Renderer, allocator: std.mem.Allocator, lines: []const world_format.StreamLine, ground: world_format.Ground, medium: water.Medium, sea: ?sea_layer.Settings) !void {
        var new: water.Water = try .init(self.device, allocator, lines, ground, &self.terrain.?, medium, if (sea) |s| try .init(self.device, allocator, ground, s, sky_bindings) else null, self.live_detail, sky_bindings);
        if (self.water) |*w| {
            new.on = w.on;
            new.ripples = w.ripples;
            new.live.on = w.live.on;
            new.live.setPosts(w.live.posts[0..w.live.post_count]);
            w.live.deinit(self.device);
            w.deinit(allocator);
        }
        self.water = new;
        self.stirWater();
        if (self.targets) |t| try self.buildTargets(t.size);
    }

    /// Another sea over `ground` from the next frame on, or null for none; the first adds it to whatever water there is.
    pub fn setSea(self: *Renderer, allocator: std.mem.Allocator, ground: world_format.Ground, sea: ?sea_layer.Settings) !void {
        if (self.water) |*w| if (w.sea) |*s| return s.set(self.device, allocator, sea);
        if (sea == null) return;
        const lines: []const world_format.StreamLine, const medium: water.Medium = if (self.water) |w| .{ w.lines, w.medium } else .{ &.{}, .{ .absorption = @splat(0), .scattering = @splat(0) } };
        try self.drawWater(allocator, lines, ground, medium, sea);
    }

    /// Draws `instances` of `m` as glass from the next frame on; returns the first's number in `glass`.
    pub fn addGlass(self: *Renderer, allocator: std.mem.Allocator, m: @import("mesh.zig").Mesh, glass: glass_layer.Glass, instances: []const Instance) !glass_layer.GlassId {
        if (self.glass == null) self.glass = try .init(self.device, sky_bindings);
        const first = try self.glass.?.add(self.device, allocator, m, glass, instances);
        if (self.targets) |targets| try self.buildTargets(targets.size);
        return first;
    }

    /// Draws `strands` and `sheets` of falling water, in place of any before, from the next frame on.
    pub fn drawFalls(self: *Renderer, allocator: std.mem.Allocator, strands: []const falls.Strand, sheets: []const falls.Sheet) !void {
        if (self.falls) |*f| {
            try f.set(self.device, allocator, strands, sheets);
        } else {
            if (strands.len + sheets.len == 0) return;
            self.falls = try .init(self.device, allocator, strands, sheets, sky_bindings);
            if (self.targets) |t| try self.buildTargets(t.size);
        }
        self.stirWater();
    }

    /// Draws `panes` of glass, in place of any before, from the next frame on; see `Panes.init` for `dirt`.
    pub fn drawPanes(self: *Renderer, allocator: std.mem.Allocator, panes: []const pane_layer.Pane, dirt: []const u8) !void {
        const new: pane_layer.Panes = try .init(self.device, allocator, panes, dirt);
        if (self.panes) |*g| g.deinit(self.device, allocator);
        self.panes = new;
        self.dropPaneGroup();
    }

    pub fn drawMarks(self: *Renderer, allocator: std.mem.Allocator, marks: []const marks_layer.Mark, stamps: []const u8, side: u32, lighter: f32) !void {
        const t = if (self.terrain) |*t| t else return error.NoWorldDrawn;
        const new: marks_layer.Marks = try .init(self.device, allocator, marks, stamps, side, lighter);
        try t.setMarks(self.device, new.squares, sky_bindings, self.sky.resources());
        if (self.marks) |*m| m.deinit(self.device);
        self.marks = new;
    }

    /// Lays loose ground in place of any before; null takes it away.
    pub fn layPack(self: *Renderer, allocator: std.mem.Allocator, desc: ?pack_layer.Desc) !void {
        if (self.pack) |p| self.spare_pack = p;
        self.pack = null;
        if (desc) |new| {
            if (self.spare_pack != null and std.meta.eql(self.spare_pack.?.desc.size, new.size)) {
                try self.spare_pack.?.again(self.device, allocator, new);
                self.pack = self.spare_pack;
            } else {
                self.pack = try .init(self.device, allocator, new, self.view_buffer, &sky_bindings, &self.sky.resources());
                if (self.spare_pack) |*p| p.deinit(self.device, allocator);
            }
            self.spare_pack = null;
        }
        if (self.grains) |*g| g.sweep();
        if (self.plume) |*p| p.sweep();
        // What rays meet has changed.
        if (self.clipmap.rooms) |*x| if (x.rays) |*rays| {
            rays.deinit(allocator);
            x.rays = null;
        };
    }

    /// Makes room for a plume in `box` about the camera, in place of any before; null for none. The game must ask for
    /// `.extras = .{ .plumes = true }` in its build.
    pub fn drawPlume(self: *Renderer, box: ?plume_layer.Box) !void {
        if (comptime !@import("build_options").plumes) return error.PlumesLeftOut;
        if (self.plume) |*p| p.deinit(self.device);
        self.plume = null;
        if (box) |b| self.plume = try .init(self.device, b, &sky_bindings);
    }

    /// Makes room for grains of `kinds`, in place of any before.
    pub fn drawGrains(self: *Renderer, grains: []const grain_layer.Kind) !void {
        const new: grain_layer.Grains = try .init(self.device, grains, &sky_bindings);
        if (self.grains) |*g| g.deinit(self.device);
        self.grains = new;
        for ([_]*?pack_layer.Pack{ &self.pack, &self.spare_pack }) |pack| if (pack.*) |*p| {
            p.traded = null; // it knew the old ones' buffers
        };
    }

    /// Where the strands land in the live water they stir it.
    fn stirWater(self: *Renderer) void {
        const w = if (self.water) |*w| w else return;
        const f = if (self.falls) |*f| f else return w.live.setPours(&.{});
        var pours: [falls.max_strands]live.Pour = undefined;
        for (pours[0..f.strands.len], f.strands) |*p, s| p.* = s.foot();
        w.live.setPours(pours[0..f.strands.len]);
    }

    /// Uploads what one `World.update` changed, before the frame that should show it.
    pub fn applyWorld(self: *Renderer, changes: []const world.Change) void {
        const s = if (self.streamed) |*s| s else return;
        s.apply(self.device, if (self.stale) null else self.worldTarget(), changes);
        if (changes.len > 0) {
            self.cascades.invalidate();
            self.clipmap.invalidate();
        }
    }

    fn worldTarget(self: *const Renderer) streamed.Target {
        const st = self.stream.?;
        return .{ .instances = st.instances, .instance_meshes = st.instance_meshes, .base = @intCast(self.baked_instances.items.len), .empty = @intCast(self.baked.items.len) };
    }

    pub fn addMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: Mesh) !MeshId {
        const vertices = try self.upload(std.mem.sliceAsBytes(mesh.vertices), .{ .vertex = true, .copy_dst = true });
        const indices = try self.upload(std.mem.sliceAsBytes(mesh.indices), .{ .index = true, .copy_dst = true });
        try self.meshes.append(allocator, .{ .plain = .{ .vertices = vertices, .indices = indices, .index_count = @intCast(mesh.indices.len), .bounds = mesh.bounds, .color = mesh.color } });
        return @intCast(self.meshes.items.len - 1);
    }

    /// Copies a baked mesh into the geometry stream, which is built again before the next frame. `mesh` may be
    /// freed afterwards.
    /// shortcut: keeps a copy of every baked mesh in memory and builds the whole stream again whenever one is
    /// added, leaving the old buffers to the device; append into buffers with room to spare once games add
    /// meshes while running or memory matters.
    pub fn addBakedMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: baked.Mesh) !MeshId {
        if (unsupportedTexture(mesh) != null) return error.TextureNotSquarePowerOfTwo;
        var copy: baked.Mesh = .{ .bounds = mesh.bounds, .vertices = &.{}, .indices = &.{}, .clusters = &.{}, .materials = &.{}, .textures = &.{}, .texture_data = &.{}, .voxel_levels = &.{}, .bricks = &.{}, .voxels = &.{} };
        errdefer freeMesh(allocator, copy);
        // The parts' vertices, indices and clusters follow the mesh's own, as `lod.walkOf` counts them.
        copy.vertices = try joined(allocator, baked.Vertex, mesh.vertices, mesh.part_vertices);
        const indices = try joined(allocator, u32, mesh.indices, mesh.part_indices);
        copy.indices = indices;
        var at: [2]usize = .{ mesh.vertices.len, mesh.indices.len };
        for (mesh.parts) |p| {
            for (indices[at[1]..][0..p.index_count]) |*i| i.* += @intCast(at[0]);
            at[0] += p.vertex_count;
            at[1] += p.index_count;
        }
        const walk = try lod.walkOf(allocator, mesh);
        copy.clusters = walk.clusters;
        errdefer allocator.free(walk.bounds);
        errdefer allocator.free(walk.places);
        copy.part_clusters = try dupe(allocator, baked.Cluster, mesh.part_clusters);
        copy.parts = try dupe(allocator, baked.Part, mesh.parts);
        copy.places = try dupe(allocator, baked.Place, mesh.places);
        copy.joints = try dupe(allocator, baked.Joints, mesh.joints);
        copy.materials = try dupe(allocator, baked.Material, mesh.materials);
        copy.textures = try dupe(allocator, baked.Texture, mesh.textures);
        copy.texture_data = try dupe(allocator, u8, mesh.texture_data);
        copy.voxel_levels = try dupe(allocator, baked.VoxelLevel, mesh.voxel_levels);
        copy.bricks = try dupe(allocator, baked.Brick, mesh.bricks);
        copy.voxels = try dupe(allocator, baked.Voxel, mesh.voxels);
        copy.follows = try dupe(allocator, baked.Follow, mesh.follows);
        try self.meshes.ensureUnusedCapacity(allocator, 1);
        try self.detail.ensureUnusedCapacity(allocator, 1);
        try self.wind.ensureUnusedCapacity(allocator, 1);
        try self.bounds.ensureUnusedCapacity(allocator, 1);
        try self.places.ensureUnusedCapacity(allocator, 1);
        const responses = try allocator.alloc(wind.Response, mesh.materials.len);
        errdefer allocator.free(responses);
        @memset(responses, .still);
        try self.baked.append(allocator, copy);
        self.bounds.appendAssumeCapacity(walk.bounds);
        self.places.appendAssumeCapacity(walk.places);
        // Voxels hold no light of their own: what glows keeps its clusters.
        self.detail.appendAssumeCapacity(.{ .switch_px = for (mesh.materials) |m| {
            if (m.finish.glows()) break -1;
        } else 0 });
        self.wind.appendAssumeCapacity(responses);
        self.meshes.appendAssumeCapacity(.{ .baked = @intCast(self.baked.items.len - 1) });
        self.stale = true;
        return @intCast(self.meshes.items.len - 1);
    }

    /// Frees `mesh`, which has no instances any more; its id draws nothing from then on.
    pub fn removeMesh(self: *Renderer, allocator: std.mem.Allocator, mesh: MeshId) void {
        switch (self.meshes.items[mesh]) {
            .plain => |*m| {
                self.device.destroyBuffer(m.vertices);
                self.device.destroyBuffer(m.indices);
                m.index_count = 0;
            },
            .baked => |i| {
                freeMesh(allocator, self.baked.items[i]);
                self.baked.items[i] = .{ .bounds = @splat(0), .vertices = &.{}, .indices = &.{}, .clusters = &.{}, .materials = &.{}, .textures = &.{}, .texture_data = &.{}, .voxel_levels = &.{}, .bricks = &.{}, .voxels = &.{} };
                allocator.free(self.bounds.items[i]);
                self.bounds.items[i] = &.{};
                allocator.free(self.places.items[i]);
                self.places.items[i] = &.{};
                allocator.free(self.wind.items[i]);
                self.wind.items[i] = &.{};
                self.stale = true;
            },
        }
    }

    /// Has baked mesh `mesh` bent from now on, no point of it by more than `reach` metres: by `count` moves of the game's own, or
    /// as the person `by`. The number returned is for `bender`.
    pub fn bend(self: *Renderer, allocator: std.mem.Allocator, mesh: MeshId, by: union(enum) { moves: u32, person: baked.rigged.Rig }, reach: f32) !usize {
        if (self.meshes.items[mesh] != .baked) return error.MeshNotBendable;
        const at = self.meshes.items[mesh].baked;
        if (self.bender == null) self.bender = try .init(self.device);
        const m = &self.baked.items[at];
        const index = switch (by) {
            .moves => |count| try self.bender.?.add(self.device, allocator, at, m.*, count),
            .person => |rig| try self.bender.?.addPerson(self.device, allocator, at, m.*, rig),
        };
        // shortcut: its clusters are culled by where they were baked, that much larger; spheres that go along once a body walks.
        m.bounds[3] += reach;
        for (self.bounds.items[at]) |*b| {
            b.sphere[3] += reach;
            b.cone[3] = 1;
        }
        self.stale = true;
        return index;
    }

    /// Whether baked mesh `mesh` is bent.
    pub fn bends(self: *const Renderer, mesh: u32) bool {
        return if (self.bender) |*b| b.of(mesh) != null else false;
    }

    /// Has the shadows and the gathered light of instance `index`, whose mesh was bent, drawn again though it stands where it did.
    pub fn stirInstance(self: *Renderer, index: usize) void {
        const at = self.baked_instances.items[index];
        const entry = &self.instance_meshes.items[index];
        const mesh = entry.* & ~shared.moves;
        const apart = entry.* != mesh;
        if (!apart) {
            entry.* |= shared.moves;
            self.moving = true;
            if (!self.stale) if (self.stream) |s| self.device.writeBuffer(s.instance_meshes, index * 4, std.mem.asBytes(entry));
        }
        const sphere = sphereOf(self.baked.items[mesh].bounds, at);
        // A face goes some millimetres a frame at most.
        self.cascades.moved(.{ sphere, sphere }, 0.002, apart);
    }

    /// Puts instance `index` of the baked ones at `to`; one of scale 0 is not there.
    pub fn moveInstance(self: *Renderer, index: usize, to: Instance) void {
        const at = &self.baked_instances.items[index];
        const from = at.*;
        if (std.meta.eql(from, to)) return;
        at.* = to;
        const entry = &self.instance_meshes.items[index];
        const mesh = entry.* & ~shared.moves;
        const apart = entry.* != mesh;
        const st: ?*Stream = if (self.stale) null else self.stream;
        if (st) |s| self.device.writeBuffer(s.instances, index * @sizeOf(Instance), std.mem.asBytes(&to));
        if (!apart and from.scale != 0 and to.scale != 0) {
            entry.* |= shared.moves;
            self.moving = true;
            if (st) |s| self.device.writeBuffer(s.instance_meshes, index * 4, std.mem.asBytes(entry));
        }
        const bounds = self.baked.items[mesh].bounds;
        const spheres = [2]math.Vec4{ sphereOf(bounds, from), sphereOf(bounds, to) };
        // The farthest any point of it can have gone: with its centre, by its growth, and round.
        const turn = @reduce(.Add, @as(math.Vec4, from.rotation) * @as(math.Vec4, to.rotation));
        const way = math.length(math.xyz(spheres[1]) - math.xyz(spheres[0])) + @abs(spheres[1][3] - spheres[0][3]) + 2 * spheres[1][3] * @sqrt(@max(0, 1 - turn * turn));
        self.cascades.moved(spheres, way, apart);
        self.clipmap.moved(spheres, self.detail.items[mesh].voxels);
    }

    /// Mesh-space sphere `b` placed by `at`.
    fn sphereOf(b: math.Vec4, at: Instance) math.Vec4 {
        const c = @as(math.Vec3, at.position) + math.rotate(at.rotation, math.Vec3{ b[0], b[1], b[2] }) * @as(math.Vec3, @splat(at.scale));
        return .{ c[0], c[1], c[2], b[3] * at.scale };
    }

    /// Draws the instances of baked mesh `mesh` from voxels below `px` pixels instead of `far.switch_px`, from
    /// when the stream is next built; 0 uses the default, times as much as its voxel form is finer than usual, and -1 keeps
    /// landmark clusters.
    pub fn setSwitch(self: *Renderer, mesh: MeshId, px: f32) void {
        self.detail.items[self.meshes.items[mesh].baked].switch_px = px;
        self.stale = true;
    }

    /// Moves material `material` of baked mesh `mesh` in the wind as `response`, from when the stream is next built;
    /// `wind.Response.still` for not at all, as every material starts.
    pub fn setWind(self: *Renderer, mesh: MeshId, material: u32, response: wind.Response) void {
        const at = self.meshes.items[mesh].baked;
        var tall: f32 = 0;
        // shortcut: a mesh made of parts keeps its vertices in their own spaces; go by its clusters when one is to be limp.
        if (response.limp > 0) for (self.baked.items[at].vertices) |v| {
            tall = @max(tall, v.position[1]);
        };
        self.wind.items[at][material] = response.of(tall);
        self.stale = true;
    }

    /// Gives material `material` of baked mesh `mesh` the finish `f`, from the next frame on; cheap enough for every frame.
    pub fn setFinish(self: *Renderer, mesh: MeshId, material: u32, f: baked.Finish) void {
        const at = self.meshes.items[mesh].baked;
        // The renderer's own copy, which `addBakedMesh` made.
        const m: *align(1) baked.Material = @constCast(&self.baked.items[at].materials[material]);
        m.finish = f;
        // From its first light on, even while it is out: building the stream again takes longer than a lamp may flicker.
        if (f.glows() and self.detail.items[at].switch_px >= 0) self.setSwitch(mesh, -1);
        // The stream takes it when it is next built.
        if (self.stale) return;
        const stream = self.stream orelse return;
        var index: usize = material;
        for (self.baked.items[0..at]) |before| index += before.materials.len;
        var to: shared.Material = undefined;
        shared.writeFinish(m.*, &to, light_unit);
        const start = @offsetOf(shared.Material, "coat");
        self.device.writeBuffer(stream.materials, index * @sizeOf(shared.Material) + start, std.mem.asBytes(&to)[start..]);
    }

    /// Stop submitting fine detail below its apparent diameter in scene pixels.
    pub fn setMinimum(self: *Renderer, mesh: MeshId, px: f32) void {
        self.detail.items[self.meshes.items[mesh].baked].minimum_px = px;
        self.stale = true;
    }

    /// Match the whole-mesh admission rule used when packing the GPU stream.
    /// A mesh which does not fit keeps its cluster path at every distance.
    pub fn hasFarLevels(self: *const Renderer, i: usize) bool {
        var levels: usize = 0;
        for (self.baked.items[0..i], self.detail.items[0..i]) |m, d| {
            if (d.voxels and levels + m.voxel_levels.len <= max_far_levels) levels += m.voxel_levels.len;
        }
        const count = if (self.detail.items[i].voxels) self.baked.items[i].voxel_levels.len else 0;
        return count != 0 and levels + count <= max_far_levels;
    }

    /// The rule by which the stream draws baked mesh `i` (into `baked`) as voxels, for the CPU references.
    pub fn farOf(self: *const Renderer, i: usize) lod.Far {
        const own = self.detail.items[i].switch_px;
        const fits = self.hasFarLevels(i);
        const levels = self.baked.items[i].voxel_levels;
        const finer = if (levels.len > 0) @as(f32, @floatFromInt(levels[0].dims[0])) / usual_voxel_side else 1;
        return .{ .landmark = own < 0, .minimum_px = self.detail.items[i].minimum_px, .switch_px = if (!fits or !(self.far.switch_px > 0)) 0 else if (own > 0) own else self.far.switch_px * finer, .band = self.far.band, .voxel_limit_px = self.far.voxel_limit_px, .handover = self.far.handover, .handover_band = self.far.handover_band };
    }

    /// Copies `instances` to the GPU, to be drawn with `mesh` every frame from the next one on.
    pub fn addInstances(self: *Renderer, allocator: std.mem.Allocator, mesh: MeshId, instances: []const Instance) !void {
        if (instances.len == 0) return error.NoInstances;
        if (self.meshes.items[mesh] == .baked) {
            try self.instance_meshes.appendNTimes(allocator, self.meshes.items[mesh].baked, instances.len);
            errdefer self.instance_meshes.shrinkRetainingCapacity(self.instance_meshes.items.len - instances.len);
            try self.baked_instances.appendSlice(allocator, instances);
            self.stale = true;
            return;
        }
        const d = self.device;
        const camera = try d.createBuffer(.{ .size = @sizeOf(shared.Camera), .usage = .{ .uniform = true, .copy_dst = true } });
        const stored = try self.upload(std.mem.sliceAsBytes(instances), .{ .storage = true, .copy_dst = true });
        const list = try d.createBuffer(.{ .size = 4 * instances.len, .usage = .{ .storage = true } });
        const args = try d.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } });
        try self.sets.append(allocator, .{
            .mesh = mesh,
            .count = @intCast(instances.len),
            .camera = camera,
            .instances = stored,
            .list = list,
            .args = args,
            .cull_group = try d.createBindGroup(self.cull_pipeline, &.{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list }, .{ .buffer = args } }),
            .draw_group = try d.createBindGroup(self.forward_pipeline.light, &([_]gpu.Resource{ .{ .buffer = camera }, .{ .buffer = stored }, .{ .buffer = list } } ++ self.sky.resources())),
        });
    }

    /// Active prefix of the allocated instance buffers.
    pub fn activeCount(self: *const Renderer) u32 {
        // Keep a single empty entry for paths that clear indirect arguments.
        const capacity_now = self.stream.?.instance_count;
        const s = if (self.streamed) |*streaming| streaming else return capacity_now;
        return @max(1, capacity_now - s.capacity() + s.activeEnd());
    }

    /// Threads of selection's walk: enough to keep the GPU busy, and few enough that a frame with little to walk costs little.
    pub fn walkThreads(self: *const Renderer) u32 {
        const entries = self.activeCount() + self.stream.?.more_parts;
        return std.mem.alignForward(u32, @intCast(std.math.clamp(@as(u64, entries) * walk_lanes, workgroup_size, 1 << 21)), workgroup_size);
    }

    /// Culls, selects and draws the scene, building targets and buffers on demand.
    pub fn render(self: *Renderer, allocator: std.mem.Allocator, frame: *gpu.Frame, straight: View, wanted: Environment) !void {
        var environment = wanted;
        if (!self.lens_on) environment.lens = .{};
        if (!self.grade_on) environment.grade = .{ .white = environment.grade.white };
        if (@backingInt(self.show) >= @backingInt(shadow.Show.plain)) {
            environment.lens = .{ .wide = environment.lens.wide, .distortion = environment.lens.distortion };
            environment.grade = .{};
            environment.tone_curve = .plain;
            environment.follow_scene = 0;
            // What is not light comes out as it is.
            if (@backingInt(self.show) >= @backingInt(shadow.Show.colour) and @backingInt(self.show) <= @backingInt(shadow.Show.depth)) environment.exposure = @log2(light_unit * (1.0 / 1.2)) + environment.exposure_compensation;
        }
        const d = self.device;
        if (!self.taa.on) self.taa.cut();
        const size = self.taa.sceneSize(d.size());
        if (!@import("build_options").wide_lens and wanted.lens.wide != 0) return error.WideLensLeftOut;
        const unjittered = straight.through(wanted.lens.wide);
        const view = self.taa.frameView(unjittered, d.size());
        const dither, const salt = self.taa.noise();
        if (self.stale) {
            try self.buildStream(allocator);
            if (self.targets) |*t| {
                t.resolve_group = try self.resolveGroup(t.ids);
                if (self.skin) |s| t.skin = try s.target(self.device, t.skin.?.light, self.view_buffer, t.scene, &self.skinResources(t.depth, t.ids));
                t.select_groups = try self.selectGroups();
            }
        }
        // White water leaves more foam.
        var live_detail = self.live_detail;
        if (self.water) |w| if (w.sea) |s| if (s.settings.parcels > 0) {
            live_detail.flecks *= 4;
            live_detail.throws = true;
        };
        if (self.water) |*w| if (!std.meta.eql(w.live.detail, live_detail)) {
            const t = &self.terrain.?;
            var new: live.Live = try .init(d, w.ground, .{ .uniform = t.uniform_buffer, .heights = t.heights }, w.vertices, if (w.sea) |s| s.shore_map else null, live_detail);
            new.on = w.live.on;
            new.setPosts(w.live.posts[0..w.live.post_count]);
            w.live.deinit(d);
            w.live = new;
            self.stirWater();
            try self.buildTargets(size);
        };
        if (self.targets == null or !std.meta.eql(self.targets.?.size, size)) try self.buildTargets(size);
        const stream = self.stream.?;
        const targets = self.targets.?;
        self.pass_count = 0;
        try self.taa.guide(d, size, !self.reference);
        const guides = self.taa.guides != null;

        const v = view.lod;
        const blows = wind.of(environment, v.eye, v.proj_px);
        self.wind_went = wind.way(self.wind_now, blows);
        self.wind_now = blows;
        const windy = wind.on(self.wind_now) and stream.instance_count > 0;
        const wind_pipelines = if (windy) try self.windPipelines() else null;
        // Where shaders/windstand.slang leaves what this wind and the last do.
        if (windy) self.wind_now.field[3] = @floatFromInt(stream.instance_count);
        self.taa.last_wind.field[3] = self.wind_now.field[3];
        self.taa.last_wind.drift[3] = 1;
        const select_pipelines = if (wind_pipelines) |p| p.select else self.select_pipelines;
        d.writeBuffer(self.view_buffer, 0, std.mem.asBytes(&shared.View{
            .view_proj = @bitCast(view.view_proj),
            .planes = @bitCast(v.planes),
            .eye = .{ v.eye[0], v.eye[1], v.eye[2], self.far.voxel_limit_px },
            .ray_x = .{ view.ray[0][0], view.ray[0][1], view.ray[0][2], 1.0 / math.length(view.ray[0]) },
            .ray_y = .{ view.ray[1][0], view.ray[1][1], view.ray[1][2], 1.0 / math.length(view.ray[1]) },
            .ray_z = vec4(view.ray[2])[0..3].* ++ .{v.relax},
            .size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .proj_px = v.proj_px,
            .threshold_px = v.threshold_px,
            .near = v.near,
            .instance_total = self.activeCount(),
            .capacity = @min(self.capacity, pair_capacity),
            .stride = pair_capacity,
            .band = self.far.band,
            .switch_px = self.far.switch_px,
            .far_positions = stream.far_positions,
            .walk_threads = self.walkThreads(),
            .dither = dither,
            .frame = salt +% self.far.throw,
            .handover = self.far.handover,
            .handover_band = self.far.handover_band,
            .wind = self.wind_now,
        }));
        d.writeBuffer(self.tone_buffer, 0, std.mem.asBytes(&shared.Tone{
            .exposure = environment.exposureScale() * light_unit,
            .curve = @backingInt(environment.tone_curve),
            .follow = if (self.meter.on) environment.follow_scene else 0,
            // A new history, as after a cut, takes the scene's reading whole, so a still frame needs no settling.
            .rate = if (self.taa.on and self.taa.last != null) Meter.rate(self.frame_seconds) else 1,
            .most = environment.follow_most,
        }));
        if (self.terrain) |*t| {
            t.prepare(d, view.view_proj, v, view.ray, size, self.wind_now);
            if (self.marks) |*m| if (m.follow(d, frame, v.eye)) |squares| {
                t.ground.marks = squares;
                d.writeBuffer(t.ground_buffer, 0, std.mem.asBytes(&t.ground));
            };
        }
        if (self.canopy) |*c| c.prepare(d, &self.terrain.?.selection, v, self.far.handover);
        if (self.grass) |*g| {
            try g.prepare(d, &self.terrain.?, v, environment.sunDirection(), self.wind_now, if (self.water) |*w| &w.levels else null, sky_bindings);
            if (!g.drawn() and self.terrain.?.ground.contact != 0) try self.terrain.?.setContact(d, null, sky_bindings, self.sky.resources());
        }
        const grass = if (self.grass) |*g| if (g.drawn()) g else null else null;
        for (self.sets.items, 0..) |set, i| {
            const plain = self.meshes.items[set.mesh].plain;
            d.writeBuffer(set.camera, 0, std.mem.asBytes(&shared.Camera{
                .view_proj = @bitCast(view.view_proj),
                .planes = @bitCast(v.planes),
                .bounds = plain.bounds,
                // shortcut: half alpha identifies 2048 plain sets exactly, use a dedicated ID attachment above that.
                .color = plain.color ++ [1]f32{if (i < 2048) -@as(f32, @floatFromInt(i + 1)) else 0},
                .eye = vec4(v.eye),
                .instance_total = set.count,
            }));
            d.writeBuffer(set.args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = plain.index_count, .instance_count = 0 }));
        }
        const select = !self.freeze and stream.instance_count > 0;
        const occluding = select and self.culling.occludes();
        const levels = targets.levels[0..targets.level_count];
        var current = self.occlusionOf(view, size, levels);
        var last = self.history orelse current;
        last.valid = @intFromBool(self.history != null);
        last.flags = self.culling;
        if (view.wide() != 0) for ([_]*shared.Occlusion{ &last, &current }) |o| {
            o.flags.instances = false;
            o.flags.clusters = false;
        };
        d.writeBuffer(self.occlusion_buffers[0], 0, std.mem.asBytes(&last));
        d.writeBuffer(self.occlusion_buffers[1], 0, std.mem.asBytes(&current));
        if (select) {
            var args: shared.Counts = .{ .lists = @splat(.{ .draw = .{ .index_count = cluster_indices.len, .instance_count = 0 } }), .far = undefined };
            for (&args.far, 0..) |*a, slot| a.* = .{ .draw = .{
                .index_count = 3 * stream.far_records[slot % shared.far_slots / 2],
                .instance_count = 0,
                .first_index = stream.far_first[slot],
            } };
            d.writeBuffer(stream.args, 0, std.mem.asBytes(&args));
        }

        if (self.grains) |*g| if (self.pack) |*p| if (p.throws(environment.weather.wind_speed)) g.keepUp();
        if (self.grains) |*g| g.detail = self.loose.grains;
        const grainy = if (self.grains) |*g| g.about() else false;
        if (self.grains) |*g| if (!grainy) g.forget();
        const plumy = if (self.plume) |*p| p.about() else false;
        if (plumy) try self.plume.?.step(d, frame, self, unjittered.lod.eye, environment);
        if (grainy) try self.grains.?.move(d, frame, self, unjittered, environment, @import("lens.zig").smeared(environment.lens.shutter, self.frame_seconds));

        if (self.pack) |*p| try p.move(d, allocator, frame, self, v, self.frame_seconds, grainy);

        // First of all: its passes wait for each other, and here they do so beside the last frame's end.
        const cascade = if (self.water) |*w| if (w.on and w.sea != null and w.sea.?.on) w.sea.?.settings.cascade else null else null;
        if (cascade) |c| {
            if (self.cascade == null) self.cascade = try .init(d);
            self.water.?.live.drawn = false;
            try self.cascade.?.advance(self, frame, c, v.eye, view.ray[2], self.water.?.sea.?.settings.level, self.water.?.sea.?.settings.wind(), environment.seconds, environment.sunDirection(), targets.size, targets.scene, targets.depth, targets.water.?.sea.?);
        } else if (self.cascade) |*c| c.fresh = true;
        if (cascade == null) if (self.water) |*w| if (w.sea) |*s| if (s.settings.plunge) |wave| {
            if (self.plunge == null) self.plunge = try .init(d);
            s.plunge = self.plunge.?.place(wave, s.settings.level, environment.seconds);
        };
        const wet = if (cascade != null) true else if (self.water) |*w| w.prepare(d, view, environment.seconds) else false;
        if (wet and cascade == null) self.water.?.live.draw(self, frame, self.water.?.indices, self.water.?.args, self.water.?.chunks.len);
        const throws = wet and cascade == null and self.water.?.live.drawn and self.water.?.live.lively and self.water.?.sea != null and self.water.?.sea.?.settings.parcels > 0;
        if (throws) {
            const w = &self.water.?;
            if (self.surf) |*s| if (s.count != w.sea.?.settings.parcels) {
                s.deinit(d);
                self.surf = null;
            };
            if (self.surf == null) self.surf = try .init(d, &w.sea.?, &w.live, w.sea.?.settings.parcels);
            self.surf.?.advance(self, frame, &w.sea.?, &w.live, v.eye, environment.seconds);
        }

        if (self.bender) |*b| b.draw(d, frame);

        // Unjittered: the haze volume is rebuilt whenever the view changes.
        self.sky.update(frame, environment, unjittered, salt);
        if (wind_pipelines) |p| {
            d.writeBuffer(p.last, 0, std.mem.asBytes(&self.taa.last_wind));
            var stand = frame.beginComputePass();
            self.label("wind");
            stand.setPipeline(p.stand);
            stand.setBindGroup(stream.stand_group);
            stand.dispatch(std.math.divCeil(u32, @max(self.activeCount(), shared.beat_kinds * shared.beats), 64) catch unreachable);
            stand.end();
        }
        var compute = frame.beginComputePass();
        self.label("select 1");
        for (self.sets.items) |set| {
            compute.setPipeline(self.cull_pipeline);
            compute.setBindGroup(set.cull_group);
            compute.dispatch(std.math.divCeil(u32, set.count, workgroup_size) catch unreachable);
        }
        if (select) {
            compute.setPipeline(select_pipelines[0]);
            compute.setBindGroup(targets.select_groups[0]);
            compute.dispatch(std.math.divCeil(u32, self.activeCount(), workgroup_size) catch unreachable);
        }
        compute.end();
        if (select) {
            compute = frame.beginComputePass();
            self.label("walk");
            compute.setPipeline(select_pipelines[1]);
            compute.setBindGroup(targets.select_groups[1]);
            compute.dispatch(self.walkThreads() / workgroup_size);
            compute.end();
            self.sortFar(frame, 0);
            // Pass two's voxel draws start after pass one's, which the resolve needs whether or not it runs.
            if (!occluding) self.sortFar(frame, 1);
        }

        if (grass) |g| {
            self.label("grass");
            self.label("grass counts");
            g.generate(frame);
        }
        var pass = frame.beginRenderPass(.{
            .color = .{ .texture = targets.ids, .clear = @splat(no_id) },
            .depth = .{ .texture = targets.depth },
        });
        self.label("visibility 1");
        if (self.terrain) |*t| t.draw(&pass, t.id_pipeline, t.id_group);
        if (self.pack) |*p| p.draw(&pass, null, false);
        if (self.canopy) |*c| c.draw(&pass, c.id_pipeline, c.id_group);
        if (grass) |g| g.draw(&pass, g.pipelines().id, g.id_group);
        // Without pass two its lists are empty, or frozen; either way they draw here.
        self.drawLists(&pass, 0, if (occluding) list_count else 2 * list_count);
        self.drawFar(&pass, 0, if (occluding) 1 else 2);
        pass.end();

        if (occluding) {
            for (0..targets.pyramid_pass_count) |k| {
                compute = frame.beginComputePass();
                self.label("pyramid");
                compute.setPipeline(self.pyramid_pipelines[@intFromBool(k > 0)]);
                compute.setBindGroup(targets.pyramid_groups[k]);
                compute.dispatch(targets.pyramid_passes[k]);
                compute.end();
            }
            compute = frame.beginComputePass();
            self.label("select 2");
            compute.setPipeline(select_pipelines[2]);
            compute.setBindGroup(targets.select_groups[2]);
            compute.dispatch(retest_threads / workgroup_size);
            compute.end();
            self.sortFar(frame, 1);
            pass = frame.beginRenderPass(.{
                .color = .{ .texture = targets.ids, .load = .load },
                .depth = .{ .texture = targets.depth, .load = .load },
            });
            self.label("visibility 2");
            self.drawLists(&pass, list_count, 2 * list_count);
            self.drawFar(&pass, 1, 2);
            pass.end();
            self.history = current;
        }

        if (grass) |g| {
            self.label("contact");
            try g.drawContact(d, frame, &self.terrain.?, targets.depth, targets.ids, size, sky_bindings, self.sky.resources());
        }
        // Unjittered: a cascade is kept for the region the view sees, which must not shake.
        self.clipmap.weigh(self, environment);
        try self.cascades.draw(self, frame, unjittered, environment);
        try self.clipmap.draw(allocator, self, frame, view, unjittered, environment);
        if (grass) |g| {
            self.label("grass light");
            g.lightBlades(frame, self.sky.weather);
        }
        const panes = if (self.panes) |*g| g.prepare(d, v) else false;
        if (panes) {
            const near = if (self.gi.enabled and self.gi.rooms) &self.clipmap.rooms.?.near else null;
            if (self.pane_group == null or self.pane_group.?.rooms != (near != null)) {
                self.dropPaneGroup();
                self.pane_group = try self.panes.?.bind(d, self.view_buffer, near, targets.scene, targets.depth, targets.size, self.sky.resources());
            }
            self.label("panes mirror");
            if (!self.clipmap.mirrorPanes(self, frame, self.pane_group.?.mirrored, self.panes.?.count)) self.panes.?.look(frame, self.pane_group.?);
        }
        const beside: [3]gpu.ColorTarget = if (self.taa.guides) |g| g.targets() else undefined;
        pass = frame.beginRenderPass(.{
            .color = .{ .texture = targets.scene },
            .also = if (guides) &beside else &.{},
            .depth = .{ .texture = targets.depth, .load = .load },
        });
        self.label("resolve and forward");
        const weather = self.sky.weather;
        pass.setPipeline((if (wind_pipelines) |p| p.resolve[@intFromBool(weather)] else if (weather) self.weather_pipelines.resolve else self.resolve_pipeline).of(guides));
        pass.setBindGroup(targets.resolve_group);
        pass.draw(3, 1);
        if (self.reference and stream.instance_count > 0) {
            pass.setIndexBuffer(self.cluster_indices);
            for (stream.reference_groups, 0..) |group, i| {
                pass.setPipeline(self.reference_pipelines[i & 1]);
                pass.setBindGroup(group);
                pass.drawIndexedIndirect(stream.args, i * @sizeOf(shared.ClusterArgs));
            }
        }
        for (self.sets.items) |set| {
            const plain = self.meshes.items[set.mesh].plain;
            if (plain.index_count == 0) continue;
            pass.setPipeline((if (weather) self.weather_pipelines.forward else self.forward_pipeline).of(guides));
            pass.setBindGroup(set.draw_group);
            pass.setVertexBuffer(plain.vertices);
            pass.setIndexBuffer(plain.indices);
            pass.drawIndexedIndirect(set.args, 0);
        }
        if (self.terrain) |*t| t.draw(&pass, (if (weather) t.weather_pipeline else t.pipeline).of(guides), t.group);
        if (self.pack) |*p| p.draw(&pass, weather, guides);
        if (self.canopy) |*c| c.draw(&pass, (if (weather) c.weather_pipeline else c.pipeline).of(guides), c.group);
        if (grass) |g| g.draw(&pass, (if (weather) g.pipelines().weather_draw else g.pipelines().draw).of(guides), g.group);
        pass.end();

        if (self.skin) |s| if (self.hasSkin()) {
            for (0..2) |_| self.label("skin");
            s.draw(frame, targets.scene, targets.skin.?);
        };
        if (self.falls) |*f| if (f.prepare(d, v, environment.seconds)) {
            self.label("falls");
            f.draw(frame, targets.scene, targets.falls.?, weather);
        };
        if (panes) if (self.panes) |*g| {
            self.label("panes");
            g.draw(frame, targets.scene, targets.depth, self.pane_group.?);
        };

        var scene = targets.scene;
        var tone_group = targets.tone_group;
        var meter_group = targets.meter_group;
        var depth = targets.depth;
        if (wet) {
            const w = &self.water.?;
            const t = targets.water.?;
            if (cascade != null) {
                self.cascade.?.draw(self, frame, t.texture, t.sea.?);
                depth = t.sea.?.depth;
            } else {
                if (w.sea) |*s| {
                    if (s.visible) for (0..2) |_| self.label("sea waves");
                    self.label("sea grid");
                    s.drawWaves(frame, t.sea.?);
                    depth = t.sea.?.depth;
                }
                self.label("water");
                w.draw(frame, t, weather);
                if (w.sea) |*s| if (s.on and s.settings.plunge != null) try self.plunge.?.draw(self, frame, t.texture, t.sea.?.depth, targets.depth, weather);
                if (w.sea) |*s| if (s.visible and w.live.drawn and w.live.lively) {
                    self.label("spray");
                    s.drawSpray(frame, t.texture, t.sea.?, weather, w.live.detail.clumps);
                    if (throws) try self.surf.?.draw(self, frame, t.texture, t.sea.?.depth, weather);
                };
            }
            scene = t.texture;
            tone_group = t.tone_group;
            meter_group = t.meter_group;
        }
        if (self.glass) |*g| if (g.prepare(v, math.normalize(view.ray[0]), math.normalize(view.ray[1]), view.ray[2])) {
            for (0..g.passes()) |_| self.label("glass");
            const t = targets.glass.?;
            const drawn = g.draw(frame, t, wet, weather);
            scene = t.colour[drawn];
            tone_group = t.tone[drawn];
            meter_group = t.meter[drawn];
        };
        self.label("meter");
        self.meter.draw(frame, meter_group);
        const lens = if (Lens.wanted(environment)) lens: {
            if (self.lens == null) self.lens = try .init(d);
            const l = &self.lens.?;
            try l.prepare(d, unjittered, view.lod.proj_px, environment, size, self.frame_seconds, !self.taa.on or (self.taa.last == null and self.taa.came == null));
            if (environment.lens.aperture > 0) {
                scene = try l.blur(d, frame, scene, depth, size);
                for (0..4) |_| self.label("depth of field");
            }
            if (environment.eyes != null) for (0..try l.eyes.draw(d, frame, self, scene, size)) |_| self.label("eyes");
            break :lens l;
        } else null;
        const blurs = lens != null and environment.lens.shutter > 0;
        if (self.taa.on) {
            self.taa.wants_motion = blurs or self.between.wanted();
            const rolling: ?gpu.Texture = if (cascade == null) if (self.water) |*w| if (w.sea) |*s| if (s.on and s.settings.plunge != null) self.plunge.?.moves else null else null else null else null;
            const lively: ?*const live.Live = if (rolling != null) null else if (self.water) |*w| if (w.live.drawn) &w.live else null else null;
            const moving: ?Taa.Wind = if (lively != null or cascade != null or rolling != null or self.taa.packaged() or self.taa.wants_motion or self.taa.transform_count != 0 or wind.on(self.taa.last_wind) or windy or (grass != null and wind.on(self.wind_now))) .{ .wind = self.wind_now, .water = if (lively) |l| l.window(self.frame_seconds) else .{ 0, 0, 0, if (cascade != null or rolling != null) -1 else 0 }, .opaque_scene = targets.scene, .resources = .{
                .{ .texture = targets.ids },                                  .{ .buffer = stream.draws },    .{ .buffer = stream.clusters }, .{ .buffer = stream.instances },                        .{ .buffer = stream.materials },
                .{ .buffer = if (grass) |g| g.blades else stream.instances }, .{ .buffer = stream.vertices }, .{ .buffer = stream.indices },  .{ .buffer = self.taa.transforms orelse stream.draws }, .{ .texture = if (lively) |l| if (throws) self.surf.?.moves else l.flow else if (cascade != null) self.cascade.?.bodies.?[1] else rolling orelse targets.scene },
            }, .far = if (stream.far_level_count > 0) .{ .resources = .{ .{ .texture = targets.ids }, .{ .buffer = stream.instances }, .{ .buffer = stream.far_list }, .{ .buffer = stream.voxels } }, .positions = stream.far_positions } else null } else null;
            if (self.sky.planet) |p| self.taa.ball = p.motion;
            tone_group = try self.taa.draw(d, frame, unjittered, scene, depth, environment.exposureScale() * light_unit, self.tone_pipeline, self.tone_buffer, self.meter.adapted, moving, self.frame_seconds);
            if (self.taa.followed) self.label("sway");
            if (self.taa.wants_motion or self.taa.packaged()) self.label("motion");
            if (self.taa.packaged()) self.label("exposure");
            self.label(if (self.taa.open) |o| o.package.step.name else "taa");
        }
        var from = if (self.taa.on) self.taa.resolved() else scene;
        if (lens) |l| {
            if (self.taa.on and blurs) {
                from = try l.smear(d, frame, from, self.taa.motion.?.texture, depth, size);
                for (0..2) |_| self.label("motion blur");
            }
            if (plumy) from = try self.plume.?.draw(d, frame, self, unjittered, from, targets.depth, weather);
            if (grainy) from = try self.grains.?.draw(d, frame, self, unjittered, from, targets.depth, if (plumy) self.plume.?.seen(size) else null, size, weather);
            if (environment.lens.glare > 0 or environment.lens.droplets > 0 and environment.lens.droplet_blur > 0) for (0..try l.spread(d, frame, if (plumy) from else scene, depth, from)) |_| self.label("glare");
            tone_group = try l.toneGroup(d, self.tone_buffer, from, self.meter.adapted);
        } else if (grainy or plumy) {
            if (plumy) from = try self.plume.?.draw(d, frame, self, unjittered, from, targets.depth, weather);
            if (grainy) from = try self.grains.?.draw(d, frame, self, unjittered, from, targets.depth, if (plumy) self.plume.?.seen(size) else null, size, weather);
            if (self.grain_tone == null or !std.meta.eql(self.grain_tone.?.picture, from)) self.grain_tone = .{ .picture = from, .group = try d.createBindGroup(self.tone_pipeline, &.{ .{ .buffer = self.tone_buffer }, .{ .texture = from }, .{ .buffer = self.meter.adapted } }) };
            tone_group = self.grain_tone.?.group;
        }
        // An open shutter turns it off. Dust and smoke, drawn over the picture, do not, or it would soften as they come.
        if (self.taa.on and self.taa.open == null and !blurs)
            d.writeBuffer(self.tone_buffer, @offsetOf(shared.Tone, "regain"), std.mem.asBytes(&self.taa.worn));
        const drawn = try self.between.target(d, frame, if (self.taa.on and self.taa.fixed == null) &self.taa.picture else null);
        pass = frame.beginRenderPass(.{ .color = .{ .texture = drawn } });
        self.label("tone");
        pass.setPipeline(if (lens) |l| l.tone else self.tone_pipeline);
        pass.setBindGroup(tone_group);
        pass.draw(3, 1);
        pass.end();
        if (drawn != null) {
            const curved = lens != null and environment.lens.distortion != 0;
            try self.between.draw(d, frame, &self.taa.picture, if (curved) lens.?.uniform else null);
            if (curved) self.label("bent");
            self.label(self.between.open.?.package.step.name);
            self.label("show");
        }
    }

    /// Pass labels of the last `render`, one per pass it began after the sky's, for `Device.passTimes`.
    pub fn passLabels(self: *const Renderer) []const []const u8 {
        return self.pass_labels[0..self.pass_count];
    }

    pub fn label(self: *Renderer, name: []const u8) void {
        if (self.pass_count == self.pass_labels.len) return;
        self.pass_labels[self.pass_count] = name;
        self.pass_count += 1;
    }

    /// Visibility draws of lists `from` to `to`, pass one's then pass two's. The reference path leaves the ids
    /// empty, so the resolve gives those pixels the sky and the reference draws them forward instead.
    fn drawLists(self: *Renderer, pass: *gpu.RenderPass, from: usize, to: usize) void {
        const stream = self.stream.?;
        if (self.reference or stream.instance_count == 0) return;
        const windy = wind.on(self.wind_now);
        if (self.mesh_visibility) |mv| if (!windy or wind_meshes) if (stream.mesh_vis_groups) |mg| {
            const pipelines = if (windy) self.wind_pipelines.?.mesh_visibility.? else mv;
            const groups = if (windy) stream.mesh_wind_groups.? else mg;
            for (from..to) |i| {
                pass.setPipeline(pipelines[i % list_count]);
                pass.setBindGroup(groups[i]);
                pass.drawMeshTasksIndirect(stream.args, @offsetOf(shared.Counts, "mesh") + i * 16);
            }
            return;
        };
        pass.setIndexBuffer(self.cluster_indices);
        for (from..to) |i| {
            pass.setPipeline(if (windy) self.wind_pipelines.?.visibility[i % list_count] else self.visibility_pipelines[i % list_count]);
            pass.setBindGroup(if (windy) stream.wind_groups.?[i] else stream.visibility_groups[i]);
            pass.drawIndexedIndirect(stream.args, i * @sizeOf(shared.ClusterArgs));
        }
    }

    /// The far list's sort for selection's pass `p`, in a pass of its own after it.
    fn sortFar(self: *Renderer, frame: *gpu.Frame, p: usize) void {
        const stream = self.stream.?;
        if (stream.far_level_count == 0 and self.mesh_visibility == null) return;
        var compute = frame.beginComputePass();
        self.label(if (p == 0) "far sort 1" else "far sort 2");
        compute.setPipeline(self.far_pipeline);
        compute.setBindGroup(stream.far_groups[p]);
        compute.dispatch(if (stream.far_level_count == 0) 1 else retest_threads / workgroup_size);
        compute.end();
    }

    /// Voxel draws of selection's passes `from` to `to`: those outside the band, then those in it.
    fn drawFar(self: *Renderer, pass: *gpu.RenderPass, from: usize, to: usize) void {
        const stream = self.stream.?;
        if (stream.instance_count == 0 or stream.far_level_count == 0) return;
        if (self.mesh_voxel) |mv| if (stream.mesh_voxel_groups) |mg| {
            for (0..2) |band| {
                pass.setPipeline(mv[band]);
                for (from..to) |p| for (0..stream.far_level_count) |level| {
                    const slot = p * shared.far_slots + 2 * level + band;
                    pass.setBindGroup(mg[slot]);
                    pass.drawMeshTasksIndirect(stream.args, @offsetOf(shared.Counts, "far_mesh") + slot * 16);
                };
            }
            return;
        };
        pass.setIndexBuffer(stream.splat_indices);
        for (0..2) |band| {
            pass.setPipeline(self.voxel_pipelines[band]);
            pass.setBindGroup(stream.voxel_groups[band]);
            for (from..to) |p| for (0..stream.far_level_count) |level|
                pass.drawIndexedIndirect(stream.args, @offsetOf(shared.Counts, "far") + (p * shared.far_slots + 2 * level + band) * @sizeOf(shared.FarArgs));
        }
    }

    /// What selection's occlusion tests need of `view`, with this frame's pyramid.
    fn occlusionOf(self: *const Renderer, view: View, size: [2]u32, levels: []const shared.PyramidLevel) shared.Occlusion {
        const m = view.view_proj;
        var o: shared.Occlusion = .{
            .view_proj = @bitCast(m),
            .size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .scale = .{ math.length(.{ m[0][0], m[1][0], m[2][0] }), math.length(.{ m[0][1], m[1][1], m[2][1] }) },
            .near = view.lod.near,
            .valid = 1,
            .flags = self.culling,
            .levels = @intCast(levels.len),
            .level = @splat(@splat(0)),
        };
        for (levels, o.level[0..levels.len]) |l, *to| to.* = .{ l.dst_size[0], l.dst_size[1], l.dst_offset, 0 };
        return o;
    }

    fn dropPaneGroup(self: *Renderer) void {
        if (self.pane_group) |g| self.device.destroyTexture(g.mirrored);
        self.pane_group = null;
    }

    fn buildTargets(self: *Renderer, size: [2]u32) !void {
        self.dropPaneGroup();
        const d = self.device;
        if (self.cascade) |*c| c.forget(d);
        // It reads the live water, which may be another now.
        if (self.surf) |*s| s.deinit(self.device);
        self.surf = null;
        if (self.plunge) |*p| p.forget(d);
        if (self.targets) |t| {
            for ([_]gpu.Texture{ t.depth, t.ids, t.scene }) |texture| d.destroyTexture(texture);
            if (t.water) |w| {
                d.destroyTexture(w.texture);
                if (w.sea) |s| for ([_]gpu.Texture{ s.grid, s.moved, s.depth }) |texture| d.destroyTexture(texture);
            }
            if (t.skin) |s| d.destroyTexture(s.light);
            if (t.glass) |g| for ([_]gpu.Texture{ g.colour[0], g.colour[1], g.depth }) |texture| d.destroyTexture(texture);
        }
        self.targets = null;
        self.history = null;
        if (self.lens) |*l| l.forget(d);
        // Level k is ceil(size / 2^(k+1)), down to one texel.
        var levels: [max_levels]shared.PyramidLevel = undefined;
        var count: usize = 0;
        var src = size;
        var texels: u32 = 0;
        while (true) {
            if (count == max_levels) return error.SurfaceTooLarge;
            const dst: [2]u32 = .{ (src[0] + 1) / 2, (src[1] + 1) / 2 };
            levels[count] = .{ .src_size = src, .dst_size = dst, .src_offset = if (count > 0) levels[count - 1].dst_offset else 0, .dst_offset = texels };
            texels += dst[0] * dst[1];
            count += 1;
            if (dst[0] == 1 and dst[1] == 1) break;
            src = dst;
        }
        // shortcut: the pyramid only grows, and a larger one leaves the old buffer to the device, as the stream does.
        if (texels > self.pyramid_texels) {
            self.pyramid = try d.createBuffer(.{ .size = @as(u64, texels) * 4, .usage = .{ .storage = true } });
            self.pyramid_texels = texels;
        }
        const depth = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .depth32_float, .usage = .{ .render_target = true, .sampled = true } });
        const ids = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .r32_uint, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
        const scene = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
        var t: Targets = .{
            .size = size,
            .depth = depth,
            .ids = ids,
            .scene = scene,
            .resolve_group = try self.resolveGroup(ids),
            .tone_group = try d.createBindGroup(self.tone_pipeline, &.{ .{ .buffer = self.tone_buffer }, .{ .texture = scene }, .{ .buffer = self.meter.adapted } }),
            .meter_group = try d.createBindGroup(self.meter.pipeline, &.{ .{ .buffer = self.tone_buffer }, .{ .texture = scene }, .{ .buffer = self.meter.adapted } }),
            .water = if (self.water) |*w| try w.target(d, size, scene, depth, self.view_buffer, self.canopy, self.sky.resources(), .{ .tone = self.tone_pipeline, .meter = self.meter.pipeline, .tone_uniform = self.tone_buffer, .adapted = self.meter.adapted }) else null,
            .glass = null,
            .skin = if (self.skin) |s| try s.target(d, try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }), self.view_buffer, scene, &self.skinResources(depth, ids)) else null,
            .falls = if (self.falls) |*f| try f.groups(d, self.view_buffer, depth, self.sky.resources()) else null,
            .select_groups = try self.selectGroups(),
            .levels = levels,
            .level_count = count,
            .pyramid_passes = @splat(0),
            .pyramid_pass_count = 0,
            .pyramid_groups = undefined,
        };
        if (self.glass) |*g| {
            const bare: glass_layer.Layer.Under = .{ .colour = scene, .depth = depth };
            t.glass = try g.target(d, size, self.view_buffer, .{ bare, if (t.water) |w| .{ .colour = w.texture, .depth = if (w.sea) |s| s.depth else depth } else bare }, self.sky.resources(), water.Water.Readers{ .tone = self.tone_pipeline, .meter = self.meter.pipeline, .tone_uniform = self.tone_buffer, .adapted = self.meter.adapted });
        }
        var base: usize = 0;
        var pass_i: usize = 0;
        while (base < count) : (pass_i += 1) {
            const batch = @min(4, count - base);
            const first = levels[base];
            const tiles_x = (first.dst_size[0] + 7) / 8;
            const tiles_y = (first.dst_size[1] + 7) / 8;
            var p = first;
            p.count = @intCast(batch);
            p.tiles_x = tiles_x;
            for (0..batch) |j| {
                const lv = levels[base + j];
                p.levels[j] = .{ lv.dst_size[0], lv.dst_size[1], lv.dst_offset, 0 };
            }
            d.writeBuffer(self.level_buffers[pass_i], 0, std.mem.asBytes(&p));
            const own = [_]gpu.Resource{ .{ .buffer = self.level_buffers[pass_i] }, .{ .buffer = self.pyramid.? }, .{ .texture = depth } };
            t.pyramid_groups[pass_i] = try d.createBindGroup(self.pyramid_pipelines[@intFromBool(pass_i > 0)], if (pass_i == 0) &own else own[0..2]);
            t.pyramid_passes[pass_i] = tiles_x * tiles_y;
            base += batch;
        }
        t.pyramid_pass_count = pass_i;
        self.targets = t;
    }

    /// Selection's pass one, its walk and pass two, which differ in the pyramid they test against. Needs the pyramid.
    fn selectGroups(self: *Renderer) ![3]gpu.BindGroup {
        const s = self.stream.?;
        var groups: [3]gpu.BindGroup = undefined;
        const pyramid = self.pyramid.?;
        for (&groups, self.select_pipelines, [_]gpu.Buffer{ self.occlusion_buffers[0], self.occlusion_buffers[0], self.occlusion_buffers[1] }, 0..) |*g, pipeline, occlusion, i| {
            const all = [_]gpu.Resource{
                .{ .buffer = self.view_buffer }, .{ .buffer = occlusion }, .{ .buffer = s.instances }, .{ .buffer = s.instance_meshes }, .{ .buffer = s.meshes },
                .{ .buffer = s.args },           .{ .buffer = pyramid },   .{ .buffer = s.retest },    .{ .buffer = s.selectables },     .{ .buffer = s.draws },
            };
            g.* = try self.device.createBindGroup(pipeline, if (i == 0) all[0..8] else &all);
        }
        return groups;
    }

    fn resolveGroup(self: *Renderer, ids: gpu.Texture) !gpu.BindGroup {
        const s = self.stream.?;
        return self.device.createBindGroup(self.resolve_pipeline.light, &([_]gpu.Resource{
            .{ .buffer = self.view_buffer }, .{ .texture = ids },      .{ .buffer = s.instances }, .{ .buffer = s.clusters },
            .{ .buffer = s.draws },          .{ .buffer = s.indices }, .{ .buffer = s.vertices },  .{ .buffer = s.materials },
            .{ .buffer = s.far_list },       .{ .buffer = s.voxels },
        } ++ self.materialResources(s) ++ self.sky.resources()));
    }

    fn hasSkin(self: *const Renderer) bool {
        for (self.baked.items) |mesh| for (mesh.materials) |m| if (@reduce(.Max, @as(@Vector(3, f32), m.finish.skin)) > 0) return true;
        return false;
    }

    /// What shaders/skin.slang reads after the picture.
    fn skinResources(self: *const Renderer, depth: gpu.Texture, ids: gpu.Texture) [13]gpu.Resource {
        const s = self.stream.?;
        const all = self.materialResources(s);
        return .{
            .{ .texture = depth },    .{ .texture = ids },       .{ .buffer = s.instances }, .{ .buffer = s.clusters }, .{ .buffer = s.draws },
            .{ .buffer = s.indices }, .{ .buffer = s.vertices }, .{ .buffer = s.materials }, all[0],                    all[1],
            all[2],                   all[3],                    all[all.len - 1],
        };
    }

    /// Every material texture array, kind by kind, and the sampler: `material_bindings`.
    fn materialResources(self: *const Renderer, s: *const Stream) [kinds.len * size_classes + 1]gpu.Resource {
        var r: [kinds.len * size_classes + 1]gpu.Resource = undefined;
        for (0..kinds.len * size_classes) |i| r[i] = .{ .texture = s.arrays[i / size_classes][i % size_classes] };
        r[r.len - 1] = .{ .sampler = self.sampler };
        return r;
    }

    /// Builds the geometry stream, its pair lists and their bind groups from every baked mesh and instance,
    /// replacing the old ones. Empty buffers get one unused element, as the GPU interface needs.
    fn buildStream(self: *Renderer, allocator: std.mem.Allocator) !void {
        const d = self.device;
        var totals: @Vector(3, usize) = @splat(0);
        for (self.baked.items) |m| totals += @Vector(3, usize){ m.vertices.len, m.indices.len, m.clusters.len };
        const storage: gpu.BufferUsage = .{ .storage = true, .copy_dst = true };
        const vertices = try d.createBuffer(.{ .size = @max(1, totals[0]) * @sizeOf(shared.FoliageVertex), .usage = .{ .storage = true, .copy_dst = true, .rays = true } });
        const indices = try d.createBuffer(.{ .size = @max(1, totals[1]) * 4, .usage = storage });
        const clusters = try d.createBuffer(.{ .size = @max(1, totals[2]) * @sizeOf(shared.Cluster), .usage = storage });
        const selectables = try d.createBuffer(.{ .size = @max(1, totals[2]) * @sizeOf(shared.Selectable), .usage = storage });
        // One more, with no clusters, for the world's entries that draw nothing (see `worldTarget`).
        const meshes = try allocator.alloc(shared.BakedMesh, self.baked.items.len + 1);
        defer allocator.free(meshes);
        meshes[self.baked.items.len] = .{ .bounds = @splat(0), .cluster_base = 0, .cluster_count = 0 };
        // Where each mesh starts in the vertices, indices, clusters and materials.
        var base: @Vector(4, u32) = @splat(0);
        for (self.baked.items, self.bounds.items, self.places.items, self.wind.items, meshes[0..self.baked.items.len], 0..) |m, bounds, places, responses, *gpu_mesh, number| {
            const mesh_wind = wind.meshWind(responses);
            const shares = try allocator.alloc(u16, m.clusters.len);
            defer allocator.free(shares);
            @memset(shares, std.math.maxInt(u16));
            if (m.vertices.len > 0) {
                const uploaded = try wind.attachments(allocator, m, responses);
                defer allocator.free(uploaded);
                try hairs.shade(allocator, m, uploaded);
                if (mesh_wind[2] > 0 and m.follows.len == 0) for (shares, m.clusters, 0..) |*to, c, k| {
                    to.* = wind.branchShare(m, uploaded, c, if (places.len > 0) places[k] else null);
                };
                d.writeBuffer(vertices, base[0] * @sizeOf(shared.FoliageVertex), std.mem.sliceAsBytes(uploaded));
                if (self.bender) |*b| try b.lay(d, number, m, uploaded, vertices, base[0]);
            }
            const moved_indices = try allocator.alloc(u32, m.indices.len);
            defer allocator.free(moved_indices);
            for (moved_indices, m.indices) |*to, from| to.* = from + base[0];
            if (m.indices.len > 0) d.writeBuffer(indices, base[1] * 4, std.mem.sliceAsBytes(moved_indices));
            const moved_clusters = try allocator.alloc(shared.Cluster, m.clusters.len);
            defer allocator.free(moved_clusters);
            for (moved_clusters, m.clusters, 0..) |*to, from, k| {
                to.* = .{ .index_offset = from.index_offset + base[1], .triangle_count_material = baked.Cluster.pack(from.triangleCount(), from.material() + base[3]) };
                if (places.len == 0) continue;
                to.position = places[k].position;
                to.scale = places[k].scale;
                to.rotation = places[k].rotation;
            }
            if (m.clusters.len > 0) d.writeBuffer(clusters, base[2] * @sizeOf(shared.Cluster), std.mem.sliceAsBytes(moved_clusters));
            const select = try allocator.alloc(shared.Selectable, m.clusters.len);
            defer allocator.free(select);
            for (select, m.clusters, bounds, shares) |*to, c, b, share| {
                const material = m.materials[c.material()];
                to.* = .{
                    .self_sphere = c.self_sphere,
                    .parent_sphere = c.parent_sphere,
                    .self_error = c.self_error,
                    .parent_error = c.parent_error,
                    .triangles = c.triangleCount() | @as(u32, share) << 16,
                    // shaders/shared.slang's `listOf`.
                    // A negative cutoff still denotes leaves for wind and motion vectors.
                    .list = @as(u32, if (material.alpha_cutoff != 0) 2 else 0) + @intFromBool(material.two_sided != 0),
                    .sphere = b.sphere,
                    .cone = b.cone,
                };
            }
            if (m.clusters.len > 0) d.writeBuffer(selectables, base[2] * @sizeOf(shared.Selectable), std.mem.sliceAsBytes(select));
            gpu_mesh.* = .{ .bounds = m.bounds, .cluster_base = base[2], .cluster_count = @intCast(m.clusters.len), .wind = mesh_wind };
            base += @Vector(4, u32){ @intCast(m.vertices.len), @intCast(m.indices.len), @intCast(m.clusters.len), @intCast(m.materials.len) };
        }
        // Every voxel level of the meshes drawn as voxels, their records, and each record's voxel.
        var far_levels: std.ArrayList(shared.FarLevel) = .empty;
        defer far_levels.deinit(allocator);
        var records: std.ArrayList(baked.Voxel) = .empty;
        defer records.deinit(allocator);
        var positions: std.ArrayList(u32) = .empty;
        defer positions.deinit(allocator);
        var far_records: [max_far_levels]u32 = @splat(0);
        for (self.baked.items, self.detail.items, meshes[0..self.baked.items.len]) |m, *detail, *gpu_mesh| {
            gpu_mesh.minimum_px = detail.minimum_px;
            const px = detail.switch_px;
            gpu_mesh.switch_px = px;
            const levels = m.voxel_levels;
            if (levels.len == 0 or !detail.voxels) continue;
            // shortcut: meshes past `max_far_levels` levels keep clusters at every distance and block no indirect light; raise FAR_SLOTS, and with it the slot's bits above INSTANCE_MASK, when games need more.
            if (far_levels.items.len + levels.len > max_far_levels) {
                std.log.warn("mesh '{s}' has no voxel form: its {d} levels do not fit in the {d} the renderer holds ({d} used)", .{ detail.name, levels.len, max_far_levels, far_levels.items.len });
                continue;
            }
            const l0 = levels[0];
            gpu_mesh.far_base = @intCast(far_levels.items.len);
            gpu_mesh.far_levels = @intCast(levels.len);
            gpu_mesh.voxel = l0.voxel_size;
            // A mesh without a switch of its own turns where its finest voxel is as wide as others' are at `far.switch_px`.
            gpu_mesh.size = l0.voxel_size * @as(f32, if (px > 0) @floatFromInt(l0.dims[0]) else usual_voxel_side);
            const first: u32 = @intCast(records.items.len);
            for (levels, 0..) |l, k| {
                const end = if (k + 1 < levels.len) levels[k + 1].first_voxel else m.voxels.len;
                const count: u32 = @intCast(end - l.first_voxel);
                if (count > max_level_records) return error.TooManyVoxels;
                far_records[far_levels.items.len] = count;
                try far_levels.append(allocator, .{
                    .origin = .{ l.origin[0], l.origin[1], l.origin[2], l.voxel_size },
                    .bounds = m.bounds,
                    .first = first + l.first_voxel,
                    .count = count,
                    .size = gpu_mesh.size,
                    .switch_px = px,
                    .wind = gpu_mesh.wind,
                });
                // Records follow their bricks, and each brick's its mask's bits, in order.
                const b = l.brickDims();
                for (m.bricks[l.first_brick..][0 .. b[0] * b[1] * b[2]], 0..) |brick, i| {
                    var bits = brick.bits();
                    while (bits != 0) : (bits &= bits - 1) {
                        const bit: u32 = @ctz(bits);
                        const at: u32 = @intCast(i);
                        try positions.append(allocator, (at % b[0] * 4 + bit % 4) | (at / b[0] % b[1] * 4 + bit / 4 % 4) << 10 | (at / (b[0] * b[1]) * 4 + bit / 16) << 20);
                    }
                }
                if (k == 0) detail.slices = slicesOf(l, positions.items[positions.items.len - count ..]);
            }
            gpu_mesh.slices = detail.slices;
            try records.appendSlice(allocator, @as([]const baked.Voxel, @alignCast(m.voxels)));
            std.debug.assert(positions.items.len == records.items.len);
        }
        const most_records = std.mem.max(u32, &far_records);
        // Each voxel draw's own indices carry its slot (slot << 20), since a shader cannot read the base vertex the
        // same way on every backend, nor the first instance in core WebGPU.
        // shortcut: 48 bytes of indices a voxel record; one draw's would do with the slot in a uniform, if records grow large.
        var splat_indices: std.ArrayList(u32) = .empty;
        defer splat_indices.deinit(allocator);
        var far_first: [2 * shared.far_slots]u32 = @splat(0);
        for (&far_first, 0..) |*first, slot| {
            first.* = @intCast(splat_indices.items.len);
            for (0..far_records[slot % shared.far_slots / 2]) |r|
                try splat_indices.appendSlice(allocator, &@as([3]u32, @as(@Vector(3, u32), .{ 0, 1, 2 }) + @as(@Vector(3, u32), @splat(@intCast(slot << 20 | 4 * r)))));
        }
        if (splat_indices.items.len == 0) try splat_indices.append(allocator, 0);
        // The voxel buffer: far levels, records, then positions four to a record's 16 bytes.
        const voxel_bytes = try allocator.alloc(u8, (shared.far_records + records.items.len + (positions.items.len + 3) / 4) * 16);
        defer allocator.free(voxel_bytes);
        @memset(voxel_bytes, 0);
        @memcpy(voxel_bytes[0 .. far_levels.items.len * @sizeOf(shared.FarLevel)], std.mem.sliceAsBytes(far_levels.items));
        @memcpy(voxel_bytes[shared.far_records * 16 ..][0 .. records.items.len * 16], std.mem.sliceAsBytes(records.items));
        const far_positions: u32 = @intCast(shared.far_records + records.items.len);
        @memcpy(voxel_bytes[far_positions * 16 ..][0 .. positions.items.len * 4], std.mem.sliceAsBytes(positions.items));

        const materials = try self.buildMaterials(allocator);
        const own: u32 = @intCast(self.baked_instances.items.len);
        // The world's slots follow the renderer's own instances.
        const count = own + if (self.streamed) |w| w.capacity() else 0;
        if (count > max_instances) return error.TooManyInstances;
        // The walk list's entries past one an instance; the world's slots may come to hold any mesh.
        var more_parts: u32 = 0;
        for (self.instance_meshes.items) |entry| more_parts += moreParts(self.baked.items[entry & ~shared.moves].clusters.len);
        if (count > own) {
            var most: u32 = 0;
            for (self.baked.items) |m| most = @max(most, moreParts(m.clusters.len));
            more_parts += (count - own) * most;
        }
        // Twice, for what the wind does to each, and its beats: shaders/windstand.slang.
        const instances = try d.createBuffer(.{ .size = (2 * @max(1, count) + shared.beat_kinds * shared.beats) * @sizeOf(Instance), .usage = storage });
        const instance_meshes = try d.createBuffer(.{ .size = @max(1, count) * 4, .usage = storage });
        if (own > 0) {
            d.writeBuffer(instances, 0, std.mem.sliceAsBytes(self.baked_instances.items));
            d.writeBuffer(instance_meshes, 0, std.mem.sliceAsBytes(self.instance_meshes.items));
        }
        const draws = try d.createBuffer(.{ .size = list_count * pair_capacity * @sizeOf(shared.Pair), .usage = .{ .storage = true, .copy_src = true } });
        const args = try d.createBuffer(.{ .size = @sizeOf(shared.Counts), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } });
        if (self.stream) |old| for (old.arrays) |kind| for (kind) |a| d.destroyTexture(a);
        var s: Stream = .{
            .vertices = vertices,
            .indices = indices,
            .clusters = clusters,
            .selectables = selectables,
            .meshes = try self.upload(std.mem.sliceAsBytes(meshes), storage),
            .instances = instances,
            .instance_meshes = instance_meshes,
            .instance_count = count,
            .more_parts = more_parts,
            .materials = materials.buffer,
            .arrays = materials.arrays,
            .draws = draws,
            .args = args,
            .retest = try d.createBuffer(.{ .size = (3 * @as(u64, count) + more_parts + 2 * list_count * pair_capacity) * 4, .usage = .{ .storage = true } }),
            .voxels = try self.upload(voxel_bytes, .{ .storage = true, .copy_src = true, .copy_dst = true }),
            .far_positions = far_positions,
            .far_list = try d.createBuffer(.{ .size = (shared.far_header + @as(u64, count)) * 4, .usage = .{ .storage = true, .copy_src = true } }),
            .splat_indices = try self.upload(std.mem.sliceAsBytes(splat_indices.items), .{ .index = true, .copy_dst = true }),
            .far_records = far_records,
            .far_first = far_first,
            .far_level_count = if (most_records > 0) @intCast(far_levels.items.len) else 0,
            .visibility_groups = undefined,
            .reference_groups = undefined,
            .far_groups = undefined,
            .voxel_groups = undefined,
        };
        const material = self.materialResources(&s);
        for ([_]gpu.Buffer{ self.list_buffers[0], self.list_buffers[list_count] }) |list| d.writeBuffer(list, @offsetOf(shared.List, "far_slots"), std.mem.asBytes(&(2 * s.far_level_count)));
        for (&s.far_groups, [_]gpu.Buffer{ self.list_buffers[0], self.list_buffers[list_count] }) |*g, p| g.* = try d.createBindGroup(self.far_pipeline, &.{
            .{ .buffer = self.view_buffer }, .{ .buffer = p }, .{ .buffer = args }, .{ .buffer = s.retest }, .{ .buffer = s.far_list },
        });
        for (&s.voxel_groups, self.voxel_pipelines) |*g, pipeline|
            g.* = try d.createBindGroup(pipeline, &.{ .{ .buffer = self.view_buffer }, .{ .buffer = instances }, .{ .buffer = s.far_list }, .{ .buffer = s.voxels } });
        for (&s.visibility_groups, &s.reference_groups, self.list_buffers, 0..) |*visibility, *reference, list, i| {
            const all = [_]gpu.Resource{
                .{ .buffer = self.view_buffer }, .{ .buffer = list },    .{ .buffer = instances }, .{ .buffer = clusters },
                .{ .buffer = draws },            .{ .buffer = indices }, .{ .buffer = vertices },  .{ .buffer = s.materials },
            } ++ material ++ self.sky.resources();
            // The base colour arrays and the sampler.
            const alpha = material[0..size_classes].* ++ [_]gpu.Resource{.{ .sampler = self.sampler }};
            visibility.* = try d.createBindGroup(self.visibility_pipelines[i % list_count], if (i & 2 != 0) &(all[0..8].* ++ alpha) else all[0..visibility_opaque_bindings]);
            reference.* = try d.createBindGroup(self.reference_pipelines[i & 1], &all);
        }
        if (self.mesh_visibility) |mv| {
            var meshlets_cpu: std.ArrayList(shared.Meshlet) = .empty;
            defer meshlets_cpu.deinit(allocator);
            var mverts_cpu: std.ArrayList(u32) = .empty;
            defer mverts_cpu.deinit(allocator);
            var mtris_cpu: std.ArrayList(u32) = .empty;
            defer mtris_cpu.deinit(allocator);
            // The meshlet each vertex was last put into, and where in it.
            const found = try allocator.alloc(struct { meshlet: usize, at: u8 }, totals[0]);
            defer allocator.free(found);
            @memset(found, .{ .meshlet = std.math.maxInt(usize), .at = 0 });
            var all_fit = true;
            var vbase: u32 = 0;
            // By their first index: a part's are the same at each of its places.
            var known: std.AutoHashMapUnmanaged(u32, shared.Meshlet) = .empty;
            defer known.deinit(allocator);
            outer: for (self.baked.items) |m| {
                known.clearRetainingCapacity();
                for (m.clusters) |cl| {
                    if (m.places.len > 0) if (known.get(cl.index_offset)) |same| {
                        try meshlets_cpu.append(allocator, same);
                        continue;
                    };
                    const tris = cl.triangleCount();
                    const v_off: u32 = @intCast(mverts_cpu.items.len);
                    const t_off: u32 = @intCast(mtris_cpu.items.len);
                    var local_verts: [256]u32 = undefined;
                    var v_count: u32 = 0;
                    for (0..tris) |t| {
                        var local_tri: [3]u32 = undefined;
                        for (0..3) |k| {
                            const gv = m.indices[cl.index_offset + t * 3 + k] + vbase;
                            if (found[gv].meshlet != meshlets_cpu.items.len) {
                                if (v_count == 256) {
                                    all_fit = false;
                                    break :outer;
                                }
                                found[gv] = .{ .meshlet = meshlets_cpu.items.len, .at = @intCast(v_count) };
                                local_verts[v_count] = gv;
                                v_count += 1;
                            }
                            local_tri[k] = found[gv].at;
                        }
                        try mtris_cpu.append(allocator, local_tri[0] | (local_tri[1] << 8) | (local_tri[2] << 16));
                    }
                    try mverts_cpu.appendSlice(allocator, local_verts[0..v_count]);
                    try meshlets_cpu.append(allocator, .{ .vert_offset = v_off, .tri_offset = t_off, .vert_count = v_count, .tri_count = tris });
                    if (m.places.len > 0) try known.put(allocator, cl.index_offset, meshlets_cpu.getLast());
                }
                vbase += @intCast(m.vertices.len);
            }
            if (all_fit) {
                if (meshlets_cpu.items.len == 0) try meshlets_cpu.append(allocator, .{ .vert_offset = 0, .tri_offset = 0, .vert_count = 0, .tri_count = 0 });
                if (mverts_cpu.items.len == 0) try mverts_cpu.append(allocator, 0);
                if (mtris_cpu.items.len == 0) try mtris_cpu.append(allocator, 0);
                const ml_buf = try self.upload(std.mem.sliceAsBytes(meshlets_cpu.items), storage);
                const mv_buf = try self.upload(std.mem.sliceAsBytes(mverts_cpu.items), storage);
                const mt_buf = try self.upload(std.mem.sliceAsBytes(mtris_cpu.items), storage);
                s.meshlets = ml_buf;
                s.meshlet_verts = mv_buf;
                s.meshlet_tris = mt_buf;
                var mg: [2 * list_count]gpu.BindGroup = undefined;
                const alpha = material[0..size_classes].* ++ [_]gpu.Resource{.{ .sampler = self.sampler }};
                for (&mg, self.list_buffers, 0..) |*g, list, i| {
                    const base_res = [_]gpu.Resource{
                        .{ .buffer = self.view_buffer }, .{ .buffer = list },   .{ .buffer = instances },   .{ .buffer = clusters },
                        .{ .buffer = draws },            .{ .buffer = ml_buf }, .{ .buffer = mv_buf },      .{ .buffer = mt_buf },
                        .{ .buffer = vertices },         .{ .buffer = args },   .{ .buffer = s.materials },
                    };
                    g.* = try d.createBindGroup(mv[i % list_count], if (i & 2 != 0) &(base_res ++ alpha) else base_res[0..mesh_visibility_opaque_bindings]);
                }
                s.mesh_vis_groups = mg;
            }
            if (self.mesh_voxel) |mvox| if (self.far_slot_buffers) |slot_bufs| {
                var vox_g: [2 * shared.far_slots]gpu.BindGroup = undefined;
                for (&vox_g, slot_bufs, 0..) |*g, sb, slot| {
                    g.* = try d.createBindGroup(mvox[slot & 1], &.{
                        .{ .buffer = self.view_buffer }, .{ .buffer = sb },       .{ .buffer = instances },
                        .{ .buffer = s.far_list },       .{ .buffer = s.voxels }, .{ .buffer = args },
                    });
                }
                s.mesh_voxel_groups = vox_g;
            };
        }
        if (self.stream) |old| {
            inline for (@typeInfo(Stream).@"struct".field_names) |name| switch (@TypeOf(@field(old, name))) {
                gpu.Buffer => self.device.destroyBuffer(@field(old, name)),
                ?gpu.Buffer => if (@field(old, name)) |b| self.device.destroyBuffer(b),
                else => {},
            };
        } else self.stream = try allocator.create(Stream);
        self.stream.?.* = s;
        self.stale = false;
        if (self.streamed) |*w| w.uploadAll(d, self.worldTarget());
    }

    /// The material buffer and the texture arrays of every baked mesh, materials in mesh order. Each kind's
    /// textures go into size classes by their side, at most `texture_size`; a material names its texture as
    /// ((layer << 2) | class) + 1, or 0 for none, as shaders/shared.slang's `materialTexel` reads it.
    fn buildMaterials(self: *Renderer, allocator: std.mem.Allocator) !struct { buffer: gpu.Buffer, arrays: [kinds.len][size_classes]gpu.Texture } {
        const d = self.device;
        const cap = self.texture_size;
        if (!std.math.isPowerOfTwo(cap)) return error.InvalidTextureSize;
        var materials: std.ArrayList(shared.Material) = .empty;
        defer materials.deinit(allocator);
        for (self.baked.items, self.wind.items, self.detail.items) |m, responses, detail| {
            for (m.materials, responses) |source, r| {
                var mat = gpuMaterial(source, r);
                if (detail.mineral) mat.wind[3] = -1;
                try materials.append(allocator, mat);
            }
        }
        if (materials.items.len == 0) try materials.append(allocator, gpuMaterial(.{}, .still)); // no empty buffers

        var arrays: [kinds.len][size_classes]gpu.Texture = undefined;
        inline for (kinds, &arrays) |kind, *class_arrays| {
            const field = kind[0];
            // Each power-of-two side a texture of this kind is drawn at, as a bit.
            var sides: u32 = 0;
            for (self.baked.items) |m| for (m.textures, 0..) |t, i| if (usedAs(m, field, i)) {
                sides |= @min(t.width, cap);
            };
            // Largest first, 0 for none. shortcut: past four sides, the classes are the largest three and the
            // smallest, and a texture between loses its finest levels to the class below; add classes if a game
            // mixes more sizes.
            var class_sides: [size_classes]u32 = @splat(0);
            for (&class_sides, 0..) |*side, c| {
                if (sides == 0) break;
                side.* = if (c + 1 < size_classes) std.math.floorPowerOfTwo(u32, sides) else sides & (~sides + 1);
                sides &= side.* - 1;
            }
            // Each class's layers, and whether every texture in it is baked compressed for the device to sample. Meshes that
            // wear the same material share its layers.
            var layers: [size_classes]u32 = @splat(0);
            var compressed: [size_classes]bool = @splat(d.supports(kind[2]));
            var material_base: usize = 0;
            var known: std.AutoHashMapUnmanaged(u64, u32) = .empty;
            defer known.deinit(allocator);
            const Upload = struct { mesh: baked.Mesh, texture: u32, class: u32, layer: u32 };
            var uploads: std.ArrayList(Upload) = .empty;
            defer uploads.deinit(allocator);
            for (self.baked.items) |m| {
                for (m.textures, 0..) |t, i| if (usedAs(m, field, i)) {
                    const c = classOf(class_sides, @min(t.width, cap));
                    var hash: std.hash.Wyhash = .init(@backingInt(t.format));
                    hash.update(std.mem.asBytes(&t.width));
                    hash.update(m.textureLevel(@intCast(i), std.math.log2_int(u32, t.width / class_sides[c])));
                    const place = try known.getOrPut(allocator, hash.final());
                    if (!place.found_existing) {
                        place.value_ptr.* = (layers[c] << 2 | c) + 1;
                        try uploads.append(allocator, .{ .mesh = m, .texture = @intCast(i), .class = c, .layer = layers[c] });
                        layers[c] += 1;
                    }
                    for (m.materials, materials.items[material_base..][0..m.materials.len]) |source, *gpu_material| {
                        if (@field(source, field) == i) @field(gpu_material, field) = place.value_ptr.*;
                    }
                    if (t.format != kind[3] or class_sides[c] < 4) compressed[c] = false;
                };
                material_base += m.materials.len;
            }
            for (materials.items) |*m| if (@field(m, field) == baked.no_texture) {
                @field(m, field) = 0;
            };
            var largest_decoded: u32 = 0;
            for (class_arrays, class_sides, layers, compressed) |*array, side, n, bc| {
                if (n > 0 and !bc) largest_decoded = @max(largest_decoded, side);
                array.* = try d.createTexture(if (n == 0)
                    .{ .width = 1, .height = 1, .dimension = .@"2d_array", .format = kind[1], .usage = .{ .sampled = true } }
                else
                    .{ .width = side, .height = side, .dimension = .@"2d_array", .layers = n, .mip_levels = baked.mipCount(side, side), .format = if (bc) kind[2] else kind[1], .usage = .{ .sampled = true, .copy_dst = true } });
            }
            // For compressed textures in uncompressed arrays: where the device has no BC, as WebGPU may not.
            const scratch = try allocator.alloc(u8, @as(usize, largest_decoded) * largest_decoded * 4);
            defer allocator.free(scratch);
            for (uploads.items) |u| {
                const t = u.mesh.textures[u.texture];
                const side = class_sides[u.class];
                const skipped = std.math.log2_int(u32, t.width / side);
                for (0..baked.mipCount(side, side)) |level| {
                    const data = u.mesh.textureLevel(u.texture, @intCast(level + skipped));
                    const s = side >> @intCast(level);
                    if (t.format.compressed() and !compressed[u.class]) {
                        baked.decodeLevel(t.format, data, s, s, scratch[0 .. s * s * 4]);
                        d.writeTexture(class_arrays[u.class], @intCast(level), u.layer, scratch[0 .. s * s * 4]);
                    } else d.writeTexture(class_arrays[u.class], @intCast(level), u.layer, data);
                }
            }
        }
        return .{ .buffer = try self.upload(std.mem.sliceAsBytes(materials.items), .{ .storage = true, .copy_dst = true }), .arrays = arrays };
    }

    fn gpuMaterial(m: baked.Material, r: wind.Response) shared.Material {
        var to: shared.Material = undefined;
        shared.writeFinish(m, &to, light_unit);
        inline for (@typeInfo(baked.Material).@"struct".field_names) |f| if (@hasField(shared.Material, f)) {
            @field(to, f) = @field(m, f);
        };
        to.wind = r.vector();
        return to;
    }

    /// Whether a material of `m` reads texture `i` as `field`.
    fn usedAs(m: baked.Mesh, comptime field: []const u8, i: usize) bool {
        for (m.materials) |source| if (@field(source, field) == i) return true;
        return false;
    }

    /// The class of a texture drawn at `side`: the largest no larger.
    fn classOf(class_sides: [size_classes]u32, side: u32) u32 {
        for (class_sides, 0..) |s, c| if (s <= side) return @intCast(c);
        unreachable; // the smallest side is a class
    }

    /// `allocator.dupe` for the unaligned views of a baked blob.
    fn dupe(allocator: std.mem.Allocator, comptime T: type, items: []align(1) const T) ![]T {
        return joined(allocator, T, items, &.{});
    }

    fn joined(allocator: std.mem.Allocator, comptime T: type, items: []align(1) const T, more: []align(1) const T) ![]T {
        const copy = try allocator.alloc(T, items.len + more.len);
        @memcpy(copy[0..items.len], items);
        @memcpy(copy[items.len..], more);
        return copy;
    }

    /// Frees a copy made by `addBakedMesh`, whose slices `dupe` allocated aligned.
    fn freeMesh(allocator: std.mem.Allocator, m: baked.Mesh) void {
        allocator.free(@as([]const baked.Vertex, @alignCast(m.vertices)));
        allocator.free(@as([]const u32, @alignCast(m.indices)));
        allocator.free(@as([]const baked.Cluster, @alignCast(m.clusters)));
        allocator.free(@as([]const baked.Material, @alignCast(m.materials)));
        allocator.free(@as([]const baked.Texture, @alignCast(m.textures)));
        allocator.free(m.texture_data);
        allocator.free(@as([]const baked.VoxelLevel, @alignCast(m.voxel_levels)));
        allocator.free(@as([]const baked.Brick, @alignCast(m.bricks)));
        allocator.free(@as([]const baked.Voxel, @alignCast(m.voxels)));
        allocator.free(@as([]const baked.Cluster, @alignCast(m.part_clusters)));
        allocator.free(@as([]const baked.Part, @alignCast(m.parts)));
        allocator.free(@as([]const baked.Place, @alignCast(m.places)));
        allocator.free(@as([]const baked.Joints, @alignCast(m.joints)));
        allocator.free(@as([]const baked.Follow, @alignCast(m.follows)));
    }

    fn upload(self: *Renderer, bytes: []const u8, usage: gpu.BufferUsage) !gpu.Buffer {
        const buffer = try self.device.createBuffer(.{ .size = bytes.len, .usage = usage });
        self.device.writeBuffer(buffer, 0, bytes);
        return buffer;
    }
};

/// shaders/shared.slang's `walkParts`, less the first.
fn moreParts(clusters: usize) u32 {
    return @intCast(@min(clusters -| 1, 32 * part_clusters - 1) / part_clusters);
}

test "a mesh takes a part for every 8192 clusters, up to 32" {
    for ([_]usize{ 0, 1, 8192, 8193, 202_178, 262_144, 1 << 24 }, [_]u32{ 0, 0, 0, 1, 24, 31, 31 }) |clusters, more| try std.testing.expectEqual(more, moreParts(clusters));
}

/// `shared.BakedMesh.slices` of the voxels at `positions` (packed as the voxel buffer has them) of level `l`.
fn slicesOf(l: baked.VoxelLevel, positions: []const u32) [2 * shared.mesh_slices][4]f32 {
    var lo: [shared.mesh_slices]@Vector(3, u32) = @splat(@splat(1024));
    var hi: [shared.mesh_slices]@Vector(3, u32) = @splat(@splat(0));
    var least: u32 = 1023;
    var most: u32 = 0;
    for (positions) |p| {
        least = @min(least, p >> 10 & 1023);
        most = @max(most, p >> 10 & 1023);
    }
    for (positions) |p| {
        const at: @Vector(3, u32) = .{ p & 1023, p >> 10 & 1023, p >> 20 };
        const s = (at[1] - least) * shared.mesh_slices / (most - least + 1);
        lo[s] = @min(lo[s], at);
        hi[s] = @max(hi[s], at + @as(@Vector(3, u32), @splat(1)));
    }
    var out: [2 * shared.mesh_slices][4]f32 = undefined;
    for (lo, hi, 0..) |a, b, s| for ([_]@Vector(3, u32){ a, b }, 0..) |corner, k| {
        const c = @as(math.Vec3, l.origin) + @as(math.Vec3, @floatFromInt(corner)) * splat(l.voxel_size);
        out[2 * s + k] = .{ c[0], c[1], c[2], 0 };
    };
    return out;
}

test "the slices of a voxel form hold each its share of the height, and one with nothing is inside out" {
    const l: baked.VoxelLevel = .{ .origin = .{ -4, 0, -4 }, .voxel_size = 0.5, .dims = .{ 16, 16, 16 }, .first_brick = 0, .first_voxel = 0 };
    // A trunk of two voxels, then nothing, then a crown at the top.
    const s = slicesOf(l, &.{ 8 | 2 << 10 | 8 << 20, 8 | 3 << 10 | 8 << 20, 3 | 12 << 10 | 5 << 20, 14 | 13 << 10 | 9 << 20 });
    try std.testing.expectEqual([4]f32{ 0, 1, 0, 0 }, s[0]);
    try std.testing.expectEqual([4]f32{ 0.5, 2, 0.5, 0 }, s[1]);
    for ([_]usize{ 1, 2 }) |k| try std.testing.expect(s[2 * k][0] > s[2 * k + 1][0]);
    try std.testing.expectEqual([4]f32{ -2.5, 6, -1.5, 0 }, s[6]);
    try std.testing.expectEqual([4]f32{ 3.5, 7, 1, 0 }, s[7]);
}

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}

test "shaders repeat these constants" {
    try shared.expectMirrored("shared.slang", .{ .{ "RETEST_THREADS", retest_threads }, .{ "MESH_SLICES", shared.mesh_slices }, .{ "WALK_LANES", walk_lanes }, .{ "PART_CLUSTERS", part_clusters }, .{ "NO_ID", no_id }, .{ "VOXEL_BASE", voxel_base }, .{ "TERRAIN_ID", terrain_id }, .{ "CANOPY_ID", canopy_id }, .{ "GRASS_ID", grass_id }, .{ "SLOT_BIT", @ctz(@as(u32, max_instances)) } });
}
