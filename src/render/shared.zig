const std = @import("std");
const baked = @import("baked");

pub const Instance = @import("world_format").Instance;

pub const Motion = extern struct {
    key: u32,
    bent: u32 = 0,
    padding: [2]u32 = @splat(0),
    current: Instance,
    previous: Instance,

    pub fn lessThan(_: void, a: Motion, b: Motion) bool {
        return a.key < b.key;
    }
};

pub const FoliageVertex = extern struct {
    position: [3]f32,
    u: f32,
    normal: [3]f32,
    v: f32,
    joints: baked.Joints,
};

pub const Camera = extern struct {
    view_proj: [4][4]f32,
    planes: [6][4]f32,
    bounds: [4]f32,
    eye: [4]f32,
    color: [4]f32 = @splat(0.5),
    instance_total: u32,
    _pad: [3]u32 = @splat(0),
};

pub const View = extern struct {
    view_proj: [4][4]f32,
    planes: [6][4]f32,
    eye: [4]f32,
    ray_x: [4]f32,
    ray_y: [4]f32,
    ray_z: [4]f32,
    size: [2]f32,
    proj_px: f32,
    threshold_px: f32,
    near: f32,
    instance_total: u32,
    capacity: u32,
    stride: u32,
    band: f32 = 0,
    walk_threads: u32 = 0,
    switch_px: f32 = 0,
    far_positions: u32 = 0,
    dither: u32 = 0,
    frame: u32 = 0,
    handover: f32 = 0,
    handover_band: f32 = 0,
    wind: Wind,
};

pub const Wind = extern struct {
    field: [4]f32 = @splat(0),
    drift: [4]f32 = @splat(0),
    eye: [4]f32 = @splat(0),
};

pub const Taa = extern struct {
    reproject: [4][4]f32,
    jitter: [2]f32,
    scene_size: [2]f32,
    size: [2]f32,
    near: f32,
    exposure: f32,
    blend: f32,
    accumulate: f32,
    sharpness: f32,
    valid: u32,
    from_screen: [4][4]f32 = @splat(@splat(0)),
    last_view_proj: [4][4]f32 = @splat(@splat(0)),
    wind: Wind = .{},
    last_wind: Wind = .{},
    motion_count: [4]u32 = @splat(0),
    water: [4]f32 = @splat(0),
    went: [4]f32 = @splat(0),
    ball_turn: [4]f32 = @splat(0),
    ball: [4]f32 = @splat(0),
};

pub const mesh_slices = 4;

pub const BakedMesh = extern struct {
    bounds: [4]f32,
    cluster_base: u32,
    cluster_count: u32,
    far_base: u32 = 0,
    far_levels: u32 = 0,
    size: f32 = 0,
    voxel: f32 = 0,
    switch_px: f32 = 0,
    minimum_px: f32 = 0,
    wind: [4]f32 = @splat(0),
    slices: [2 * mesh_slices][4]f32 = @splat(@splat(0)),
};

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
    under: u32 = 0x40404040,
    wind: [4]f32 = @splat(0),
    coat: [4]f32 = .{ 1, 1, 1, 0 },
    cloth: [4]f32 = .{ 0, 0, 0, 1 },
    skin: [4]f32 = .{ 0, 0, 0, 1 },
    glow: [4]f32 = @splat(0),
    vary: [4]f32 = @splat(0),
    brushed: f32 = 0,
    _pad: [3]u32 = @splat(0),
};

pub fn writeFinish(m: baked.Material, to: *Material, unit: f32) void {
    const f = m.finish;
    to.brushed = f.brushed;
    to.coat = f.coat_tint ++ .{f.coat};
    to.cloth = f.cloth ++ .{f.cloth_roughness};
    const sheet = @reduce(.Max, @as(@Vector(3, f32), f.through)) > 0;
    to.skin = (if (sheet) f.through else f.skin) ++ .{f.coat_roughness};
    for (to.glow[0..3], f.glow) |*g, v| g.* = v / unit;
    to.glow[3] = @floatFromInt(m.finish_masked);
    to.under = 0;
    for (f.under, 0..) |v, i| to.under |= @as(u32, @intFromFloat(@min(@round(64 * v), 255))) << @intCast(8 * i);
    to.vary = .{ f.vary, f.skin_depth, if (f.hair > 0) 2 else @floatFromInt(@intFromBool(sheet)), 1 - f.specular };
}

pub const FarLevel = extern struct {
    origin: [4]f32,
    bounds: [4]f32,
    first: u32,
    count: u32,
    size: f32,
    switch_px: f32,
    wind: [4]f32,
};

pub const list_count = 4;

pub const pair_capacity = 1 << 20;

comptime {
    std.debug.assert(list_count * pair_capacity <= 1 << 25);
}

pub const no_id = 0xffff_ffff;
pub const voxel_base = 1 << 29;
pub const terrain_id = 0xffff_fffe;
pub const canopy_id = 0xffff_fffd;
pub const grass_id = 0xf800_0000;

pub const max_instances = 1 << 23;
pub const retest_threads = 65536;
pub const light_unit = 1024;

pub const far_slots = 512;
pub const far_header = 4 * far_slots;
pub const far_records = 4 * (far_slots / 2);
pub const beats = 512;
pub const beat_kinds = 10;
pub const cluster_mask = (1 << 28) - 1;

pub const List = extern struct {
    index: u32,
    top: u32,
    far_slots: u32 = 0,
    _pad: u32 = 0,
};

pub const Cluster = extern struct {
    position: [3]f32 = @splat(0),
    scale: f32 = 0,
    rotation: [4]f32 = @splat(0),
    index_offset: u32,
    triangle_count_material: u32,
    _pad: [2]u32 = @splat(0),
};

pub const Selectable = extern struct {
    self_sphere: [4]f32,
    parent_sphere: [4]f32,
    self_error: f32,
    parent_error: f32,
    triangles: u32,
    list: u32,
    sphere: [4]f32,
    cone: [4]f32,
};

pub const moves: u32 = 1 << 31;

pub const Culling = packed struct(u32) {
    instances: bool = true,
    clusters: bool = true,
    frustum: bool = true,
    cones: bool = true,
    skip_moving: bool = false,
    skip_still: bool = false,
    _: u26 = 0,

    pub fn occludes(c: Culling) bool {
        return c.instances or c.clusters;
    }
};

pub const Occlusion = extern struct {
    view_proj: [4][4]f32,
    size: [2]f32,
    scale: [2]f32,
    near: f32,
    valid: u32,
    flags: Culling,
    levels: u32,
    level: [16][4]u32,
    region: [6][4]f32 = @splat(@splat(0)),
    sweep: [4]f32 = @splat(0),
    finer: [4]f32 = @splat(0),
};

pub const PyramidLevel = extern struct {
    src_size: [2]u32,
    dst_size: [2]u32,
    src_offset: u32,
    dst_offset: u32,
    count: u32 = 1,
    tiles_x: u32 = 1,
    levels: [4][4]u32 = @splat(@splat(0)),
};

pub const max_lamps = 16;
pub const max_dust = 4;

pub const Lamp = extern struct {
    at: [4]f32 = @splat(0),
    light: [4]f32 = @splat(0),
    facing: [4]f32 = @splat(0),
    more: [4]f32 = @splat(0),
};

pub const Dust = extern struct {
    centre: [4]f32 = @splat(0),
    half: [4]f32 = @splat(0),
    mote: [4]f32 = @splat(0),
};

pub const Sky = extern struct {
    view_proj: [4][4]f32,
    eye: [4]f32,
    sun_direction: [4]f32,
    sun_illuminance: [4]f32,
    ground_albedo: [4]f32,
    top_illuminance: f32,
    ground_radius: f32,
    camera_radius: f32,
    fog_shadow_range: f32 = 0,
    cloud: [4]f32 = .{ 0, 0, 0, 1 },
    cloud_drift: [4]f32 = @splat(0),
    fog: [4]f32 = .{ 0, 0, 1, 0 },
    mist: [4]f32 = .{ 0, 0, 1, 0 },
    even: [4]f32 = @splat(0),
    cloud_frame: [4]f32 = .{ 1, 0, 0, 1 },
    cirrus: [4]f32 = @splat(0),
    haze: [4]f32 = .{ 0, 1, 0, 0 },
    snow: [4]f32 = .{ 0, 1, 1, 1 },
    eclipse: [4]f32 = @splat(0),
    lamp_count: u32 = 0,
    dust_count: u32 = 0,
    seconds: f32 = 0,
    fog_sun: f32 = 1,
    lamps: [max_lamps]Lamp = @splat(.{}),
    dust: [max_dust]Dust = @splat(.{}),
};

pub const Air = extern struct {
    rayleigh_scattering: [4]f32,
    ozone_absorption: [4]f32,
    ground_albedo: [4]f32,
    sun_direction: [4]f32,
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
    cloud_base: [4]f32 = @splat(0),
    cloud: [4]f32 = .{ 0, 1, 0, 0 },
    eclipse: [4]f32 = @splat(0),
};

pub const Probe = extern struct {
    at: [4]f32,
    colour: [4]f32 = @splat(0),
    kind: Kind,
    _pad: [3]u32 = @splat(0),

    pub const Kind = enum(u32) { transmittance, radiance, irradiance, haze, open_radiance, sun };
};

pub const Show = enum(u32) {
    picture,
    cascades,
    plain,
    colour,
    normals,
    roughness,
    depth,
    clay,
    direct,
    indirect,
};

pub const Gi = extern struct {
    last_view_proj: [4][4]f32,
    last_eye: [4]f32,
    origin: [6][4]i32,
    old_origin: [4]i32,
    planes: [6][4]f32,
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
    cell: [4]f32 = .{ 1, 1, 0, -1e9 },
    tile: u32,
    turns: u32,
    lines: u32,
    gloss_factor: u32,
    at: [2]i32,
    last_at: [2]i32 = @splat(0),
    leaf_folds: u32 = 0,
    moved: u32 = 0,
    _: [2]u32 = @splat(0),
};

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

pub const Tone = extern struct {
    exposure: f32,
    curve: u32,
    follow: f32,
    rate: f32,
    most: f32,
    regain: f32 = 0,
    _pad: [2]u32 = @splat(0),
};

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

pub const ClusterArgs = extern struct {
    draw: DrawArgs,
    pairs: u32 = 0,
    triangles: u32 = 0,
};

pub const Counts = extern struct {
    lists: [8]ClusterArgs,
    retest_instances: u32 = 0,
    retest_pairs: u32 = 0,
    walk_instances: u32 = 0,
    far_first: u32 = 0,
    far_second: u32 = 0,
    instances: u32 = 0,
    _pad: [2]u32 = @splat(0),
    far: [2 * far_slots]FarArgs,
    mesh: [8][4]u32 = @splat(.{ 0, 1, 1, 0 }),
    far_mesh: [2 * far_slots][4]u32 = @splat(.{ 0, 1, 1, 0 }),
};

pub const FarArgs = extern struct {
    draw: DrawArgs,
    cursor: u32 = 0,
    _pad: [2]u32 = @splat(0),
};

pub const Pair = extern struct {
    instance: u32,
    cluster: u32,
};

pub const Meshlet = extern struct {
    vert_offset: u32,
    tri_offset: u32,
    vert_count: u32,
    tri_count: u32,
};

pub fn expectMirrored(comptime file: []const u8, rows: anytype) !void {
    try expectConstants(file, @embedFile(file), rows);
}

pub fn expectConstants(file: []const u8, source: []const u8, rows: anytype) !void {
    inline for (rows) |row| {
        const text = try written(source, row[0]);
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

fn written(source: []const u8, name: []const u8) ![]const u8 {
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, source, from, name)) |at| : (from = at + 1) {
        const rest = source[at + name.len ..];
        if (source[at - 1] == ' ' and std.mem.startsWith(u8, rest, " = ")) return rest[3..std.mem.indexOfScalar(u8, rest, ';').?];
    }
    std.debug.print("no constant {s}\n", .{name});
    return error.TestUnexpectedResult;
}

fn number(text: []const u8) !f64 {
    if (std.mem.indexOf(u8, text, ") - ")) |at| return try number(std.mem.trimStart(u8, text[0..at], " (")) - try number(text[at + 4 ..]);
    if (std.mem.indexOf(u8, text, "<<")) |at| return try number(text[0..at]) * @exp2(try number(text[at + 2 ..]));
    if (std.mem.indexOfScalar(u8, text, '*')) |at| return try number(text[0..at]) * try number(text[at + 1 ..]);
    const t = std.mem.trim(u8, text, " ");
    if (std.mem.startsWith(u8, t, "0x")) return @floatFromInt(try std.fmt.parseInt(u32, std.mem.trimEnd(u8, t[2..], "u"), 16));
    return std.fmt.parseFloat(f64, std.mem.trimEnd(u8, t, "uf"));
}

test "shaders repeat these constants" {
    try expectMirrored("shared.slang", .{ .{ "NO_ID", no_id }, .{ "VOXEL_BASE", voxel_base }, .{ "TERRAIN_ID", terrain_id }, .{ "CANOPY_ID", canopy_id }, .{ "GRASS_ID", grass_id }, .{ "SLOT_BIT", @ctz(@as(u32, max_instances)) }, .{ "RETEST_THREADS", retest_threads }, .{ "MESH_SLICES", mesh_slices }, .{ "FAR_SLOTS", far_slots }, .{ "BEATS", beats }, .{ "BEAT_KINDS", beat_kinds }, .{ "CLUSTER_MASK", cluster_mask }, .{ "MOVES", moves } });
    try expectMirrored("sky.slang", .{ .{ "MAX_LAMPS", max_lamps }, .{ "MAX_DUST", max_dust } });
    try expectMirrored("voxel_mesh.metal", .{.{ "FAR_SLOTS", far_slots }});
    inline for (.{ .{ "voxel_mesh.metal", &.{ "VOXEL_BASE", "VOXEL_WOOD", "FAR_PIECE" } }, .{ "visibility_mesh.metal", &.{"CLUSTER_MASK"} }, .{ "wind.metal", &.{ "PI", "GUST_CELL", "GUST_PERIOD", "BEND", "GUST_HEIGHT", "BRANCH", "BRANCH_REACH", "FLUTTER", "TWIG", "UNREST", "BOUGH_UNREST", "LIMB_SWAY", "LIMB_STREAM", "LULL", "PUFFS", "LIMB_USUAL", "BOB_MOST", "LIMP", "FRONDS", "FROND_WAVES", "FROND_OFTEN", "FROND_BEATS", "BEATS" } } }) |mesh| inline for (mesh[1]) |name| {
        try std.testing.expectEqual(try number(try written(@embedFile("shared.slang"), name)), try number(try written(@embedFile(mesh[0]), name)));
    };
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
    try expectLayouts("cull", .{ .{ Camera, "camera" }, .{ Instance, "instances" }, .{ DrawArgs, "args" } });
    try expectLayouts("select", .{ .{ View, "view" }, .{ Occlusion, "occlusion" }, .{ BakedMesh, "meshes" }, .{ Selectable, "clusters" }, .{ Pair, "draws" }, .{ Counts, "counts" } });
    try expectLayouts("visibility", .{ .{ List, "list" }, .{ FoliageVertex, "vertices" }, .{ Cluster, "clusters" }, .{ Material, "materials" } });
    try expectLayouts("pyramid", .{.{ PyramidLevel, "level" }});
    try expectLayouts("voxel", .{.{ View, "view" }});
    try expectLayouts("resolve", .{.{ Sky, "sky" }});
    try expectLayouts("atmosphere", .{.{ Air, "params" }});
    try expectLayouts("skyprobe", .{.{ Probe, "probes" }});
    try expectLayouts("tone", .{.{ Tone, "tone" }});
    try expectLayouts("blur", .{.{ Lens, "lens" }});
    try expectLayouts("taa", .{.{ Taa, "taa" }});
    try expectLayouts("rig", .{.{ baked.rigged.Stance, "stance" }});
    try expectLayouts("gi", .{.{ Gi, "params" }});
    try expectLayouts("roomlight", .{.{ Rooms, "params" }});
}

pub fn expectLayouts(comptime shader: []const u8, comptime rows: anytype) !void {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const reflection = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/" ++ shader ++ "/" ++ format), .{});
        defer reflection.deinit();
        inline for (rows) |row| try expectLayout(row[0], reflection.value, row[1]);
    }
}

pub fn expectLayout(comptime T: type, reflection: std.json.Value, parameter: []const u8) !void {
    const s = for (reflection.object.get("parameters").?.array.items) |p| {
        if (!std.mem.eql(u8, p.object.get("name").?.string, parameter)) continue;
        const ty = p.object.get("type").?.object;
        break (ty.get("elementType") orelse ty.get("resultType").?).object;
    } else return error.ParameterNotInReflection;
    try std.testing.expectEqual(@as(i64, @sizeOf(T)), s.get("sizes").?.array.items[0].object.get("value").?.integer);
    const fields = s.get("fields").?.array.items;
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
