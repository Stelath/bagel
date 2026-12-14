//! Structs the GPU reads, mirroring shaders/shared.slang. The test below checks every field's
//! offset and size against slangc's reflection for each shader format.

const std = @import("std");

pub const Instance = extern struct {
    position: [3]f32,
    scale: f32,
    /// Unit quaternion, xyz then w.
    rotation: [4]f32,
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
};

/// A baked mesh in the geometry stream.
pub const BakedMesh = extern struct {
    bounds: [4]f32,
    cluster_base: u32,
    cluster_count: u32,
    _pad: [2]u32 = @splat(0),
};

/// Which pair list a draw reads.
pub const List = extern struct {
    index: u32,
    _pad: [3]u32 = @splat(0),
};

/// What shaders/sky.slang gets: lux, and lux per steradian, in `light_unit`s.
pub const Sky = extern struct {
    /// Column-major, as `math.Mat4`: the frame's, which the haze volume follows.
    view_proj: [4][4]f32,
    /// xyz, w unused.
    eye: [4]f32,
    /// xyz: unit vector towards the sun.
    sun_direction: [4]f32,
    /// rgb: on a surface facing the sun, at the camera.
    sun_illuminance: [4]f32,
    /// rgb.
    ground_albedo: [4]f32,
    /// The sun's outside the atmosphere, which the tables are per unit of.
    top_illuminance: f32,
    /// km.
    ground_radius: f32,
    /// km, as the sky-view table was built for.
    camera_radius: f32,
    _pad: u32 = 0,
};

/// What the passes building the sky's tables get (shaders/air.slang): the atmosphere in km and per km.
pub const Air = extern struct {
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
    _pad: [2]u32 = @splat(0),
};

/// One question for the self-test's sky probe (shaders/skyprobe.slang).
pub const Probe = extern struct {
    at: [4]f32,
    colour: [4]f32 = @splat(0),
    kind: Kind,
    _pad: [3]u32 = @splat(0),

    pub const Kind = enum(u32) { transmittance, radiance, irradiance, haze };
};

/// What the tone pass gets.
pub const Tone = extern struct {
    exposure: f32,
    /// `ToneCurve` as an integer.
    curve: u32,
    _pad: [2]u32 = @splat(0),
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

/// One cluster of one instance in a pair list.
pub const Pair = extern struct {
    instance: u32,
    cluster: u32,
};

test "layouts match slangc's reflection" {
    const baked = @import("baked");
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const cull = try parse("cull", format);
        defer cull.deinit();
        try expectLayout(Camera, cull.value, "camera");
        try expectLayout(Instance, cull.value, "instances");
        try expectLayout(DrawArgs, cull.value, "args");
        const select = try parse("select", format);
        defer select.deinit();
        try expectLayout(View, select.value, "view");
        try expectLayout(BakedMesh, select.value, "meshes");
        try expectLayout(baked.Cluster, select.value, "clusters");
        try expectLayout(baked.Material, select.value, "materials");
        try expectLayout(Pair, select.value, "draws");
        try expectLayout(ClusterArgs, select.value, "args");
        const visibility = try parse("visibility", format);
        defer visibility.deinit();
        try expectLayout(List, visibility.value, "list");
        try expectLayout(baked.Vertex, visibility.value, "vertices");
        const resolve = try parse("resolve", format);
        defer resolve.deinit();
        try expectLayout(Sky, resolve.value, "sky");
        const atmosphere = try parse("atmosphere", format);
        defer atmosphere.deinit();
        try expectLayout(Air, atmosphere.value, "params");
        const probe = try parse("skyprobe", format);
        defer probe.deinit();
        try expectLayout(Probe, probe.value, "probes");
        const tone = try parse("tone", format);
        defer tone.deinit();
        try expectLayout(Tone, tone.value, "tone");
        const terrain = try parse("terrain", format);
        defer terrain.deinit();
        const t = @import("terrain.zig");
        try expectLayout(View, terrain.value, "view");
        try expectLayout(t.Uniform, terrain.value, "terrain");
        try expectLayout(t.Patch, terrain.value, "patches");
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
