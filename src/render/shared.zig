//! Structs the GPU reads, mirroring shaders/shared.slang. The test below checks every field's
//! offset and size against slangc's reflection for each shader format.

const std = @import("std");

pub const Instance = extern struct {
    position: [3]f32,
    scale: f32,
    /// Unit quaternion, xyz then w.
    rotation: [4]f32,
};

pub const Camera = extern struct {
    /// Column-major, as `math.Mat4`.
    view_proj: [4][4]f32,
    planes: [6][4]f32,
    /// The mesh's bounding sphere in its own space: xyz centre, w radius.
    bounds: [4]f32,
    // The fields from here to `capacity` serve baked meshes only.
    /// xyz, w unused.
    eye: [4]f32 = .{ 0, 0, 0, 0 },
    /// Screen height in pixels / (2 tan(fov_y / 2)).
    proj_px: f32 = 0,
    /// Most error a drawn cluster may show, in pixels.
    threshold_px: f32 = 0,
    near: f32 = 0,
    instance_total: u32,
    cluster_count: u32 = 0,
    /// Pairs the draw list holds.
    capacity: u32 = 0,
    /// Where the mesh's materials start in the renderer's material buffer.
    material_base: u32 = 0,
    _pad: u32 = 0,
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

/// One cluster of one instance in the draw list.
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
        try expectLayout(Camera, select.value, "camera");
        try expectLayout(baked.Cluster, select.value, "clusters");
        try expectLayout(Pair, select.value, "draws");
        try expectLayout(ClusterArgs, select.value, "args");
        const cluster = try parse("cluster", format);
        defer cluster.deinit();
        try expectLayout(baked.Vertex, cluster.value, "vertices");
        try expectLayout(baked.Material, cluster.value, "materials");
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
