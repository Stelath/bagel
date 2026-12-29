//! Structs the GPU reads, mirroring shaders/shared.slang. The test below checks every field's
//! offset and size against slangc's reflection for each shader format.

const std = @import("std");
const baked = @import("baked");

pub const Instance = extern struct {
    position: [3]f32,
    scale: f32,
    /// Unit quaternion, xyz then w.
    rotation: [4]f32,
};

/// Only objects changed since the last presented frame. High bit selects a plain draw set.
pub const Motion = extern struct {
    key: u32,
    /// 1 for a mesh that is bent (bend.zig): how its vertices went lies beside them.
    bent: u32 = 0,
    padding: [2]u32 = @splat(0),
    current: Instance,
    previous: Instance,

    pub fn lessThan(_: void, a: Motion, b: Motion) bool {
        return a.key < b.key;
    }
};

/// A vertex of the geometry stream: the baked one and what it turns about in the wind. Of a mesh with hairs,
/// which wind does not move, `joints` says how many hairs lie about it (hairs.zig), and of a bent one the way back too (bend.zig).
pub const FoliageVertex = extern struct {
    position: [3]f32,
    u: f32,
    normal: [3]f32,
    v: f32,
    joints: baked.Joints,
};

/// Per instance set of a plain mesh.
pub const Camera = extern struct {
    /// Column-major, as `math.Mat4`.
    view_proj: [4][4]f32,
    planes: [6][4]f32,
    /// The mesh's bounding sphere in its own space: xyz centre, w radius.
    bounds: [4]f32,
    /// xyz, w unused.
    eye: [4]f32,
    color: [4]f32 = @splat(0.5),
    instance_total: u32,
    _pad: [3]u32 = @splat(0),
};

/// The frame's view, for the geometry stream of baked meshes and the resolve.
pub const View = extern struct {
    view_proj: [4][4]f32,
    planes: [6][4]f32,
    eye: [4]f32,
    /// The view ray through normalised device coordinates (x, y) is ray_z + x ray_x + y ray_y.
    ray_x: [4]f32,
    ray_y: [4]f32,
    ray_z: [4]f32,
    /// The surface in pixels.
    size: [2]f32,
    /// Screen height in pixels / (2 tan(fov_y / 2)).
    proj_px: f32,
    /// Most error a drawn cluster may show, in pixels.
    threshold_px: f32,
    near: f32,
    instance_total: u32,
    /// Pairs each list keeps.
    capacity: u32,
    /// List l's pairs start at l * stride in the pair list.
    stride: u32,
    /// Metres past the switch over which clusters and voxels share pixels.
    band: f32 = 0,
    /// Threads of selection's walk.
    walk_threads: u32 = 0,
    /// The switch of meshes without their own; 0 for clusters at every distance.
    switch_px: f32 = 0,
    /// Where the voxel records' positions start in the voxel buffer.
    far_positions: u32 = 0,
    /// From `Taa`: xored into the band's dither value, and the salt of the alpha test's and splats' hashes; 0 without it. `lod.Far.throw` adds to the salt.
    dither: u32 = 0,
    frame: u32 = 0,
    /// Past this distance instances give way to the canopy over `handover_band` metres (`lod.Far`); 0 for none.
    handover: f32 = 0,
    handover_band: f32 = 0,
    /// Read by the wind variants and the ground. No default: a view that forgets it draws a dead calm.
    wind: Wind,
};

/// The wind as shaders/shared.slang's `windAt` and `windOffset` take it (src/render/wind.zig): all zero for none.
pub const Wind = extern struct {
    /// xz the unit direction it blows towards, y the strength (1 at 10 m/s), w where in the instances' buffer
    /// shaders/windstand.slang writes, 0 for nowhere.
    field: [4]f32 = @splat(0),
    /// xy the gust field's scroll in metres, wrapped by its tile; z how far into its clock's round, 0 to 1; w 1 for last frame's wind.
    drift: [4]f32 = @splat(0),
    /// xyz the eye, w how many pixels a metre spans a metre from it.
    eye: [4]f32 = @splat(0),
};

/// What shaders/taa.slang gets.
pub const Taa = extern struct {
    /// Column-major: an output pixel's (ndc x, ndc y, reversed depth, 1) this frame to its clip position last frame, times its depth.
    reproject: [4][4]f32,
    /// Of each scene sample from its pixel's centre, scene pixels, x right and y down.
    jitter: [2]f32,
    scene_size: [2]f32,
    size: [2]f32,
    near: f32,
    exposure: f32,
    /// The current frame's weight, falling with its sample's distance from the pixel's centre by `sharpness`, but at
    /// least `accumulate`.
    blend: f32,
    accumulate: f32,
    sharpness: f32,
    /// 0 for no history, 1 for history from another view, n + 1 in the nth frame of the same view (the camera stands still).
    valid: u32,
    /// For the variant with wind, column-major: an output pixel's (ndc x, ndc y, reversed depth, 1) to its world
    /// position times its depth; last frame's view without jitter; the wind of this frame and of the last.
    from_screen: [4][4]f32 = @splat(@splat(0)),
    last_view_proj: [4][4]f32 = @splat(@splat(0)),
    wind: Wind = .{},
    last_wind: Wind = .{},
    /// How many transforms moved, 1 where there is motion though no history, `View.far_positions`.
    motion_count: [4]u32 = @splat(0),
    /// The live water's window: its corner, 1 / its side in metres, seconds since last frame; all 0 for none.
    water: [4]f32 = @splat(0),
    /// The eye's way since last frame.
    went: [4]f32 = @splat(0),
    /// How a planet behind the scene has turned since last frame, and km from its middle; all 0 for none.
    ball_turn: [4]f32 = @splat(0),
    ball: [4]f32 = @splat(0),
};

pub const mesh_slices = 4;

/// A baked mesh in the geometry stream.
pub const BakedMesh = extern struct {
    bounds: [4]f32,
    cluster_base: u32,
    cluster_count: u32,
    /// Its voxel levels in the far levels, finest first; none without a voxel form or with the switch off.
    far_base: u32 = 0,
    far_levels: u32 = 0,
    /// Side of its voxel form's cube, or without a switch of its own of 16 of its finest voxels; and of its finest voxel, mesh units.
    size: f32 = 0,
    voxel: f32 = 0,
    /// Its own switch, or 0 for the view's.
    switch_px: f32 = 0,
    minimum_px: f32 = 0,
    /// Over its materials' `Material.wind`: the bend's middle and half its range, the most branch and flutter.
    wind: [4]f32 = @splat(0),
    /// The least and the most corner of its voxel form in each `mesh_slices`th of its height, the least above the most where nothing is.
    slices: [2 * mesh_slices][4]f32 = @splat(@splat(0)),
};

/// `baked.Material` as the renderer uploads it, with its wind response.
pub const Material = extern struct {
    base_color_factor: [4]f32,
    base_color_texture: u32,
    normal_texture: u32,
    metallic_roughness_texture: u32,
    normal_scale: f32,
    metallic_factor: f32,
    roughness_factor: f32,
    alpha_cutoff: f32,
    two_sided: u32,
    through: [3]f32,
    /// `Finish.under`, a byte each, 64 for 1.
    under: u32 = 0x40404040,
    /// x the bend, y the branches, z the flutter (`wind.Response`), w negative for mineral surfaces.
    wind: [4]f32 = @splat(0),
    /// The first of what `writeFinish` writes; the rest follows it.
    coat: [4]f32 = .{ 1, 1, 1, 0 },
    cloth: [4]f32 = .{ 0, 0, 0, 1 },
    skin: [4]f32 = .{ 0, 0, 0, 1 },
    glow: [4]f32 = @splat(0),
    vary: [4]f32 = @splat(0),
    brushed: f32 = 0,
    _pad: [3]u32 = @splat(0),
};

/// `m`'s finish as `to` holds it. `unit` is the renderer's `light_unit`.
pub fn writeFinish(m: baked.Material, to: *Material, unit: f32) void {
    const f = m.finish;
    to.brushed = f.brushed;
    to.coat = f.coat_tint ++ .{f.coat};
    to.cloth = f.cloth ++ .{f.cloth_roughness};
    // A thing is a body or a sheet: one place serves both.
    const sheet = @reduce(.Max, @as(@Vector(3, f32), f.through)) > 0;
    to.skin = (if (sheet) f.through else f.skin) ++ .{f.coat_roughness};
    for (to.glow[0..3], f.glow) |*g, v| g.* = v / unit;
    to.glow[3] = @floatFromInt(m.finish_masked);
    to.under = 0;
    for (f.under, 0..) |v, i| to.under |= @as(u32, @intFromFloat(@min(@round(64 * v), 255))) << @intCast(8 * i);
    to.vary = .{ f.vary, f.skin_depth, if (f.hair > 0) 2 else @floatFromInt(@intFromBool(sheet)), 1 - f.specular };
}

/// One voxel level of one baked mesh, with what its splats need of the mesh: four words of the voxel buffer.
pub const FarLevel = extern struct {
    /// xyz the mesh-space corner of voxel (0, 0, 0), w the voxel's side.
    origin: [4]f32,
    bounds: [4]f32,
    /// Its records in the voxel and position buffers.
    first: u32,
    count: u32,
    size: f32,
    switch_px: f32,
    wind: [4]f32,
};

/// shaders/shared.slang's FAR_SLOTS: voxel draws per pass, two per far level.
pub const far_slots = 512;
/// shaders/shared.slang's FAR_HEADER and FAR_RECORDS.
pub const far_header = 4 * far_slots;
pub const far_records = 4 * (far_slots / 2);
/// shaders/shared.slang's BEATS and BEAT_KINDS: the beats that shaders/windstand.slang works out, of each kind.
pub const beats = 512;
pub const beat_kinds = 8;
/// shaders/shared.slang's CLUSTER_MASK: `Pair.cluster` holds its instance's dither above it.
pub const cluster_mask = (1 << 28) - 1;

/// Which pair list a draw reads, and from which end: pass one fills a list from its start, pass two (`top` 1)
/// from its end down.
pub const List = extern struct {
    index: u32,
    top: u32,
    /// Of `far_slots`, those the scene has levels for.
    far_slots: u32 = 0,
    _pad: u32 = 0,
};

/// What drawing reads of one cluster: its triangles, and where the part it is of stands in the mesh, of scale 0 for the mesh's own.
pub const Cluster = extern struct {
    position: [3]f32 = @splat(0),
    scale: f32 = 0,
    rotation: [4]f32 = @splat(0),
    index_offset: u32,
    /// As in `baked.Cluster`, with the material's place among every mesh's.
    triangle_count_material: u32,
    _pad: [2]u32 = @splat(0),
};

/// What selection reads of one cluster: the baked cluster's level-of-detail fields, then `lod.Bounds` and its list.
pub const Selectable = extern struct {
    self_sphere: [4]f32,
    parent_sphere: [4]f32,
    self_error: f32,
    parent_error: f32,
    /// How many, and from bit 16 the share of the wind's bound on branches that its own can go, as `wind.branchShare` packs it.
    triangles: u32,
    /// The pair list its material draws in.
    list: u32,
    sphere: [4]f32,
    cone: [4]f32,
};

/// Marks, in the list of the instances' meshes, one that has been moved: the sun's cascades draw it apart.
pub const moves: u32 = 1 << 31;

/// The parts of culling, in `Occlusion.flags`.
pub const Culling = packed struct(u32) {
    /// Instance spheres against the depth pyramid.
    instances: bool = true,
    /// Cluster spheres against the depth pyramid.
    clusters: bool = true,
    /// Cluster spheres against the frustum.
    frustum: bool = true,
    /// Clusters of one-sided materials that face away as a whole.
    cones: bool = true,
    /// Leaves out instances marked `moves`, or all others: for the sun's cascades.
    skip_moving: bool = false,
    skip_still: bool = false,
    _: u26 = 0,

    pub fn occludes(c: Culling) bool {
        return c.instances or c.clusters;
    }
};

/// One view's depth pyramid, for selection's occlusion tests.
pub const Occlusion = extern struct {
    /// Column-major, as `math.Mat4`.
    view_proj: [4][4]f32,
    /// Pixels of the depth it was built from.
    size: [2]f32,
    /// The projection's scale: clip x is scale[0] times view-space x, clip y scale[1] times y.
    scale: [2]f32,
    near: f32,
    /// 0 before a pyramid exists.
    valid: u32,
    flags: Culling,
    levels: u32,
    /// Width, height and first texel in the pyramid buffer of each level, and an unused word.
    level: [16][4]u32,
    /// A sun shadow cascade's caster tests, as shaders/shared.slang says; zero tests nothing.
    region: [6][4]f32 = @splat(@splat(0)),
    sweep: [4]f32 = @splat(0),
    finer: [4]f32 = @splat(0),
};

/// One compute pass of the depth pyramid's build: up to four levels at once.
pub const PyramidLevel = extern struct {
    src_size: [2]u32,
    dst_size: [2]u32,
    src_offset: u32,
    dst_offset: u32,
    count: u32 = 1,
    tiles_x: u32 = 1,
    levels: [4][4]u32 = @splat(@splat(0)),
};

/// Mirrored by shaders/sky.slang's MAX_LAMPS and MAX_DUST.
/// shortcut: every pixel asks each of these in turn; sort them into tiles of the view when a game shows more at once.
pub const max_lamps = 16;
pub const max_dust = 4;

/// `environment.Lamp` as shaders/lamps.slang reads it.
pub const Lamp = extern struct {
    /// xyz, w metres it reaches.
    at: [4]f32 = @splat(0),
    /// rgb in candela, in `light_unit`s; w its radius.
    light: [4]f32 = @splat(0),
    /// xyz, w the cosine of its spread; below -1 it shines all round.
    facing: [4]f32 = @splat(0),
    /// x the share of its highlights to leave out.
    more: [4]f32 = @splat(0),
};

/// `environment.Dust` as shaders/dust.slang reads it.
pub const Dust = extern struct {
    /// xyz, w what it scatters per metre.
    centre: [4]f32 = @splat(0),
    /// xyz, w the side of the cell each mote keeps to, 0 for no motes.
    half: [4]f32 = @splat(0),
    /// x the largest mote's radius, y the lens's, z one over the metres it is sharp at.
    mote: [4]f32 = @splat(0),
};

/// What shaders/sky.slang gets: lux, and lux per steradian, in `light_unit`s.
pub const Sky = extern struct {
    /// Column-major, as `math.Mat4`: the frame's, which the haze volume follows.
    view_proj: [4][4]f32,
    /// xyz, w unused.
    eye: [4]f32,
    /// xyz: unit vector towards the sun.
    sun_direction: [4]f32,
    /// rgb: on a surface facing the sun, at the camera; w `Environment.sky_light`.
    sun_illuminance: [4]f32,
    /// Ground reflectance in rgb, foliage variation in w.
    ground_albedo: [4]f32,
    /// The sun's outside the atmosphere, which the tables are per unit of.
    top_illuminance: f32,
    /// km.
    ground_radius: f32,
    /// km, as the sky-view table was built for.
    camera_radius: f32,
    fog_shadow_range: f32 = 0,
    /// The weather's, read only by the shaders' weather variants. x the cloud cover, y the optical depth of the
    /// thickest cloud, z the layer's height in metres, w the sun's mean share through it.
    cloud: [4]f32 = .{ 0, 0, 0, 1 },
    /// xy the clouds' drift in the map's metres, wrapped by the tile; z the share of the map covered, w the covered
    /// part's mean optical depth.
    cloud_drift: [4]f32 = @splat(0),
    /// Fog and mist: extinction per metre at the base, the base's height and the falloff in metres; fog's w the wetness.
    fog: [4]f32 = .{ 0, 0, 1, 0 },
    mist: [4]f32 = .{ 0, 0, 1, 0 },
    /// rgb `Environment.evenField`, w `Environment.far_ridges`.
    even: [4]f32 = @splat(0),
    /// `Weather.cloudFrame`.
    cloud_frame: [4]f32 = .{ 1, 0, 0, 1 },
    /// x the opacity, y the cover, zw the drift in metres.
    cirrus: [4]f32 = @splat(0),
    /// x the haze's extinction per metre at sea level, y the height in metres over which it falls by e, z
    /// `Weather.cloudScale` across the wind, w the open sky's illuminance on the clouds' tops, of the sun's outside the air.
    haze: [4]f32 = .{ 0, 1, 0, 0 },
    /// x `Weather.snow`, yzw `Environment.sky_tint`.
    snow: [4]f32 = .{ 0, 1, 1, 1 },
    /// `Atmosphere.eclipse` in km, w the air's density at the eye against that at sea level.
    eclipse: [4]f32 = @splat(0),
    lamp_count: u32 = 0,
    dust_count: u32 = 0,
    /// The weather's clock, wrapped every hour.
    seconds: f32 = 0,
    /// `Weather.fog_sun`.
    fog_sun: f32 = 1,
    lamps: [max_lamps]Lamp = @splat(.{}),
    dust: [max_dust]Dust = @splat(.{}),
};

/// What the passes building the sky's tables get (shaders/air.slang): the atmosphere in km and per km.
pub const Air = extern struct {
    /// a: `Atmosphere.rayleigh_falloff`.
    rayleigh_scattering: [4]f32,
    ozone_absorption: [4]f32,
    ground_albedo: [4]f32,
    sun_direction: [4]f32,
    /// The view's rays, as in `View`.
    ray_x: [4]f32,
    ray_y: [4]f32,
    ray_z: [4]f32,
    mie_scattering: f32,
    mie_absorption: f32,
    rayleigh_scale_height: f32,
    mie_scale_height: f32,
    mie_anisotropy: f32,
    ozone_center: f32,
    ozone_half_width: f32,
    ground_radius: f32,
    top_radius: f32,
    camera_radius: f32,
    high_haze: f32,
    high_haze_height: f32,
    /// For the sky pass's weather variant: rgb the cloud base's radiance per unit of the sun's illuminance outside the
    /// air, a the share of the map covered.
    cloud_base: [4]f32 = @splat(0),
    /// x the covered part's mean optical depth, y the sun's mean share through the clouds.
    cloud: [4]f32 = .{ 0, 1, 0, 0 },
    /// `Atmosphere.eclipse` in km.
    eclipse: [4]f32 = @splat(0),
};

/// One question for the self-test's sky probe (shaders/skyprobe.slang).
pub const Probe = extern struct {
    at: [4]f32,
    colour: [4]f32 = @splat(0),
    kind: Kind,
    _pad: [3]u32 = @splat(0),

    pub const Kind = enum(u32) { transmittance, radiance, irradiance, haze, open_radiance, sun };
};

/// Mirrors `Gi` in shaders/shared.slang: what the indirect light's passes (src/render/gi.zig) and shading read.
pub const Gi = extern struct {
    /// Column-major: last jittered view relative to last_eye.
    last_view_proj: [4][4]f32,
    /// w 1 where leaves too lose light to what stands close by.
    last_eye: [4]f32,
    /// Each level's cell (0, 0, 0) in its world cells, w 1 once built.
    origin: [6][4]i32,
    /// The level built: its place before, w 0 when built whole.
    old_origin: [4]i32,
    planes: [6][4]f32,
    /// rgb the self-test's furnace radiance, a 1 when on.
    furnace: [4]f32,
    size: [2]f32,
    scene: [2]f32,
    factor: u32,
    frame: u32,
    level: u32,
    history: u32,
    cones: u32,
    bounce: u32,
    ground: u32,
    on: u32,
    screen_bounce: u32 = 0,
    inverse_world: f32 = 0,
    jitter: [2]f32 = @splat(0),
    probe_origin: [4]i32 = @splat(0),
    /// Metres a side of the finest level's cells, 1 over that, how far off rays find the light out of doors, 0 indoors, and
    /// the height under which the sea hides the ground.
    cell: [4]f32 = .{ 1, 1, 0, -1e9 },
    tile: u32,
    turns: u32,
    lines: u32,
    gloss_factor: u32,
    at: [2]i32,
    last_at: [2]i32 = @splat(0),
    /// 1 where leaves too lose light to what stands close by.
    leaf_folds: u32 = 0,
    /// Instances that have moved since the last frame.
    moved: u32 = 0,
    _: [2]u32 = @splat(0),
};

/// Mirrors `Rooms` in shaders/rooms.slang.
pub const Rooms = extern struct {
    origin: [2][4]i32 = @splat(@splat(0)),
    lo: [4]i32 = @splat(0),
    hi: [4]i32 = @splat(0),
    level: u32,
    first: u32,
    instances: u32,
    frame: u32,
    threads: u32,
    most: u32,
    rays: u32,
    spent: u32,
    shut: f32,
    _: [3]u32 = @splat(0),
};

/// What the tone pass gets.
pub const Tone = extern struct {
    exposure: f32,
    /// `ToneCurve` as an integer.
    curve: u32,
    follow: f32,
    rate: f32,
    most: f32,
    /// `Taa.worn`; 0 without its history, or with a shutter, which softens what moves.
    regain: f32 = 0,
    _pad: [2]u32 = @splat(0),
};

/// What the lens's passes get, as shaders/shared.slang documents it.
pub const Lens = extern struct {
    ray_x: [4]f32,
    ray_y: [4]f32,
    ray_z: [4]f32,
    sun: [4]f32,
    sun_glare: [4]f32,
    sun_at: [4]f32,
    mix_r: [4]f32,
    mix_g: [4]f32,
    mix_b: [4]f32,
    slope: [4]f32,
    offset: [4]f32,
    power: [4]f32,
    white: [4]f32,
    sun_rate: f32,
    glare: f32,
    blur: f32,
    sharp: f32,
    blur_most: f32,
    softness: f32,
    corner_softness: f32,
    vignette: f32,
    grain: f32,
    grain_cell: f32,
    frame: u32,
    blur_follow: f32,
    eyes: [4]f32,
    bend: [4]f32,
};

pub const DrawArgs = extern struct {
    index_count: u32,
    instance_count: u32,
    first_index: u32 = 0,
    base_vertex: i32 = 0,
    first_instance: u32 = 0,
};

/// A baked mesh's draw arguments; `draw.instance_count` is the pairs kept, at most the draw list's capacity.
pub const ClusterArgs = extern struct {
    draw: DrawArgs,
    /// Pairs selected, kept or not: more than the capacity means some were dropped.
    pairs: u32 = 0,
    /// Triangles in the pairs kept.
    triangles: u32 = 0,
};

/// What selection counts in a frame: pass one's lists, then pass two's; and what pass one left for pass two.
pub const Counts = extern struct {
    lists: [8]ClusterArgs,
    retest_instances: u32 = 0,
    retest_pairs: u32 = 0,
    walk_instances: u32 = 0,
    /// Far entries of pass one, then of pass two.
    far_first: u32 = 0,
    far_second: u32 = 0,
    /// Pass one's instances past the frustum and the shadow casters' tests.
    instances: u32 = 0,
    _pad: [2]u32 = @splat(0),
    /// Voxel draws, pass one's `far_slots` then pass two's.
    far: [2 * far_slots]FarArgs,
    /// Indirect mesh dispatch arguments (group_x, group_y, group_z, pad) for each cluster list and voxel draw.
    mesh: [8][4]u32 = @splat(.{ 0, 1, 1, 0 }),
    far_mesh: [2 * far_slots][4]u32 = @splat(.{ 0, 1, 1, 0 }),
};

/// One voxel draw, whose instance count is its instances, and how many of them the far list's sort has placed.
pub const FarArgs = extern struct {
    draw: DrawArgs,
    cursor: u32 = 0,
    _pad: [2]u32 = @splat(0),
};

/// One cluster of one instance in a pair list.
pub const Pair = extern struct {
    instance: u32,
    cluster: u32,
};

/// Compact meshlet descriptor for hardware mesh shaders.
pub const Meshlet = extern struct {
    vert_offset: u32,
    tri_offset: u32,
    vert_count: u32,
    tri_count: u32,
};

/// Fails unless the shader `file` gives each name in `rows` the value beside it: a number, or an array for a vector.
pub fn expectMirrored(comptime file: []const u8, rows: anytype) !void {
    inline for (rows) |row| {
        const text = try written(@embedFile(file), row[0]);
        const plain = @typeInfo(@TypeOf(row[1])) != .array;
        const values = if (plain) .{row[1]} else row[1];
        var parts = std.mem.splitScalar(u8, if (plain) text else text[std.mem.indexOfScalar(u8, text, '(').? + 1 .. text.len - 1], ',');
        inline for (0..values.len) |i| {
            const got = try number(parts.next() orelse "");
            const same = if (@TypeOf(values[i]) == f32) @as(f32, @floatCast(got)) == values[i] else got == @as(f64, values[i]);
            if (!same) {
                std.debug.print("{s}: {s} is {d}, and {d} in Zig\n", .{ file, row[0], got, @as(f64, values[i]) });
                return error.TestExpectedEqual;
            }
        }
        try std.testing.expect(parts.next() == null);
    }
}

/// What shader `source` sets the constant `name` to.
fn written(source: []const u8, name: []const u8) ![]const u8 {
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, source, from, name)) |at| : (from = at + 1) {
        const rest = source[at + name.len ..];
        if (source[at - 1] == ' ' and std.mem.startsWith(u8, rest, " = ")) return rest[3..std.mem.indexOfScalar(u8, rest, ';').?];
    }
    std.debug.print("no constant {s}\n", .{name});
    return error.TestUnexpectedResult;
}

/// A shader's number: plain, or numbers with `*` or `<<` between, or (1u << n) - 1.
fn number(text: []const u8) !f64 {
    if (std.mem.indexOf(u8, text, ") - ")) |at| return try number(std.mem.trimStart(u8, text[0..at], " (")) - try number(text[at + 4 ..]);
    if (std.mem.indexOf(u8, text, "<<")) |at| return try number(text[0..at]) * @exp2(try number(text[at + 2 ..]));
    if (std.mem.indexOfScalar(u8, text, '*')) |at| return try number(text[0..at]) * try number(text[at + 1 ..]);
    const t = std.mem.trim(u8, text, " ");
    if (std.mem.startsWith(u8, t, "0x")) return @floatFromInt(try std.fmt.parseInt(u32, std.mem.trimEnd(u8, t[2..], "u"), 16));
    return std.fmt.parseFloat(f64, std.mem.trimEnd(u8, t, "uf"));
}

test "shaders repeat these constants" {
    try expectMirrored("shared.slang", .{ .{ "FAR_SLOTS", far_slots }, .{ "BEATS", beats }, .{ "BEAT_KINDS", beat_kinds }, .{ "CLUSTER_MASK", cluster_mask }, .{ "MOVES", moves } });
    try expectMirrored("sky.slang", .{ .{ "MAX_LAMPS", max_lamps }, .{ "MAX_DUST", max_dust } });
    // The mesh shaders written by hand for Metal.
    try expectMirrored("voxel_mesh.metal", .{.{ "FAR_SLOTS", far_slots }});
    inline for (.{ .{ "voxel_mesh.metal", &.{ "VOXEL_BASE", "VOXEL_WOOD", "FAR_PIECE" } }, .{ "visibility_mesh.metal", &.{"CLUSTER_MASK"} }, .{ "wind.metal", &.{ "PI", "GUST_CELL", "GUST_PERIOD", "BEND", "GUST_HEIGHT", "BRANCH", "BRANCH_REACH", "FLUTTER", "TWIG", "UNREST", "BOUGH_UNREST", "LIMB_SWAY", "LIMB_STREAM", "LULL", "PUFFS", "LIMB_USUAL", "BOB_MOST", "LIMP", "BEATS" } } }) |mesh| inline for (mesh[1]) |name| {
        try std.testing.expectEqual(try number(try written(@embedFile("shared.slang"), name)), try number(try written(@embedFile(mesh[0]), name)));
    };
    // `wind.branchShare` works with these by hand: with old ones there, what shows would be hidden in the wind.
    inline for (.{
        .{ "LIMB_GIVES", "float4(0.09, 0.35, 0.92, 1.15)" },
        .{ "LIMB_SWAY", "1.3" },
        .{ "TWIG", "0.5" },
        .{ "WANDERS", "1.3" },
        .{ "BRANCH_REACH", "4" },
        .{ "BRANCH_MOST", "(1.6 * LIMB_GIVES.w + 1.66 * LIMB_SWAY + WANDERS * TWIG) * BRANCH" },
    }) |c| try std.testing.expectEqualStrings(c[1], try written(@embedFile("shared.slang"), c[0]));
}

test "layouts match slangc's reflection" {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const cull = try parse("cull", format);
        defer cull.deinit();
        try expectLayout(Camera, cull.value, "camera");
        try expectLayout(Instance, cull.value, "instances");
        try expectLayout(DrawArgs, cull.value, "args");
        const select = try parse("select", format);
        defer select.deinit();
        try expectLayout(View, select.value, "view");
        try expectLayout(Occlusion, select.value, "occlusion");
        try expectLayout(BakedMesh, select.value, "meshes");
        try expectLayout(Selectable, select.value, "clusters");
        try expectLayout(Pair, select.value, "draws");
        try expectLayout(Counts, select.value, "counts");
        const visibility = try parse("visibility", format);
        defer visibility.deinit();
        try expectLayout(List, visibility.value, "list");
        try expectLayout(FoliageVertex, visibility.value, "vertices");
        try expectLayout(Cluster, visibility.value, "clusters");
        try expectLayout(Material, visibility.value, "materials");
        const pyramid = try parse("pyramid", format);
        defer pyramid.deinit();
        try expectLayout(PyramidLevel, pyramid.value, "level");
        const voxel = try parse("voxel", format);
        defer voxel.deinit();
        try expectLayout(View, voxel.value, "view");
        const resolve = try parse("resolve", format);
        defer resolve.deinit();
        try expectLayout(Sky, resolve.value, "sky");
        try expectLayout(@import("shadow.zig").Params, resolve.value, "shadow");
        const planet = try parse("planet", format);
        defer planet.deinit();
        try expectLayout(@import("planet.zig").World, planet.value, "world");
        const atmosphere = try parse("atmosphere", format);
        defer atmosphere.deinit();
        try expectLayout(Air, atmosphere.value, "params");
        const bakedlight = try parse("bakedlight", format);
        defer bakedlight.deinit();
        try expectLayout(@import("bakedlight.zig").Uniform, bakedlight.value, "baked");
        const probe = try parse("skyprobe", format);
        defer probe.deinit();
        try expectLayout(Probe, probe.value, "probes");
        const tone = try parse("tone", format);
        defer tone.deinit();
        try expectLayout(Tone, tone.value, "tone");
        const blur = try parse("blur", format);
        defer blur.deinit();
        try expectLayout(Lens, blur.value, "lens");
        const taa = try parse("taa", format);
        defer taa.deinit();
        try expectLayout(Taa, taa.value, "taa");
        const terrain = try parse("terrain", format);
        defer terrain.deinit();
        const t = @import("terrain.zig");
        try expectLayout(View, terrain.value, "view");
        try expectLayout(t.Uniform, terrain.value, "terrain");
        try expectLayout(t.Patch, terrain.value, "patches");
        try expectLayout(t.GroundUniform, terrain.value, "ground");
        const marks = try parse("marks", format);
        defer marks.deinit();
        try expectLayout(@import("marks.zig").Square, marks.value, "square");
        try expectLayout(@import("marks.zig").Row, marks.value, "marks");
        const bend = try parse("bend", format);
        defer bend.deinit();
        try expectLayout(@import("bend.zig").Uniform, bend.value, "bent");
        const rig = try parse("rig", format);
        defer rig.deinit();
        try expectLayout(@import("bend.zig").Stance, rig.value, "stance");
        const canopy = try parse("canopy", format);
        defer canopy.deinit();
        try expectLayout(View, canopy.value, "view");
        try expectLayout(t.Uniform, canopy.value, "terrain");
        try expectLayout(t.Patch, canopy.value, "patches");
        const grassgen = try parse("grassgen", format);
        defer grassgen.deinit();
        try expectLayout(@import("grass.zig").Params, grassgen.value, "grass");
        try expectLayout(@import("grass.zig").Tile, grassgen.value, "tiles");
        const gi = try parse("gi", format);
        defer gi.deinit();
        try expectLayout(Gi, gi.value, "params");
        const rooms = try parse("roomlight", format);
        defer rooms.deinit();
        try expectLayout(Rooms, rooms.value, "params");
        const terrain_shadow = try parse("terrainshadow", format);
        defer terrain_shadow.deinit();
        try expectLayout(@import("shadow.zig").Sweep, terrain_shadow.value, "sweep");
        const water = try parse("water", format);
        defer water.deinit();
        try expectLayout(View, water.value, "view");
        try expectLayout(@import("water.zig").Uniform, water.value, "water");
        const cascade = try parse("cascadeflow", format);
        defer cascade.deinit();
        try expectLayout(@import("cascade.zig").Uniform, cascade.value, "b");
        const falls = try parse("falls", format);
        defer falls.deinit();
        try expectLayout(@import("falls.zig").Uniform, falls.value, "falls");
        const glass = try parse("glass", format);
        defer glass.deinit();
        try expectLayout(@import("glass.zig").Uniform, glass.value, "piece");
        const sea = try parse("sea", format);
        defer sea.deinit();
        try expectLayout(@import("sea.zig").Uniform, sea.value, "sea");
        const born = try parse("grainborn", format);
        defer born.deinit();
        const grains = @import("grains.zig");
        try expectLayout(grains.Flight, born.value, "flight");
        try expectLayout(grains.SourceRow, born.value, "sources");
        try expectLayout(grains.Grain, born.value, "grains");
        const fly = try parse("grainfly", format);
        defer fly.deinit();
        try expectLayout(grains.SolidRow, fly.value, "solids");
        try expectLayout(grains.Landing, fly.value, "landings");
        const step = try parse("flowstep", format);
        defer step.deinit();
        try expectLayout(@import("flow.zig").Row, step.value, "flow");
        const press = try parse("packpress", format);
        defer press.deinit();
        try expectLayout(@import("pack.zig").Row, press.value, "pack");
        const sides = try parse("livesides", format);
        defer sides.deinit();
        try expectLayout(@import("live.zig").Uniform, sides.value, "live");
        try expectLayout(@import("live.zig").Cell, sides.value, "from");
    }
}

fn parse(comptime shader: []const u8, comptime format: []const u8) !std.json.Parsed(std.json.Value) {
    return std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/" ++ shader ++ "/" ++ format), .{});
}

fn expectLayout(comptime T: type, reflection: std.json.Value, parameter: []const u8) !void {
    const s = for (reflection.object.get("parameters").?.array.items) |p| {
        if (!std.mem.eql(u8, p.object.get("name").?.string, parameter)) continue;
        const ty = p.object.get("type").?.object;
        break (ty.get("elementType") orelse ty.get("resultType").?).object;
    } else return error.ParameterNotInReflection;
    try std.testing.expectEqual(@as(i64, @sizeOf(T)), s.get("sizes").?.array.items[0].object.get("value").?.integer);
    const fields = s.get("fields").?.array.items;
    // Padding is named with a leading underscore on both sides and not compared.
    var padding: usize = 0;
    for (fields) |f| padding += @intFromBool(f.object.get("name").?.string[0] == '_');
    var checked: usize = 0;
    inline for (@typeInfo(T).@"struct".field_names) |name| {
        if (name[0] == '_') continue;
        const field = for (fields) |f| {
            if (std.mem.eql(u8, f.object.get("name").?.string, name)) break f.object.get("binding").?.object;
        } else return error.FieldNotInReflection;
        try std.testing.expectEqual(@as(i64, @offsetOf(T, name)), field.get("offset").?.integer);
        try std.testing.expectEqual(@as(i64, @sizeOf(@FieldType(T, name))), field.get("size").?.integer);
        checked += 1;
    }
    try std.testing.expectEqual(fields.len, checked + padding);
}
