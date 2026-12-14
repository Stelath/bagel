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
    instance_total: u32,
    _pad: [3]u32 = .{ 0, 0, 0 },
};

pub const DrawArgs = extern struct {
    index_count: u32,
    instance_count: u32,
    first_index: u32 = 0,
    base_vertex: i32 = 0,
    first_instance: u32 = 0,
};

test "layouts match slangc's reflection" {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/" ++ format), .{});
        defer parsed.deinit();
        try expectLayout(Camera, parsed.value, "camera");
        try expectLayout(Instance, parsed.value, "instances");
        try expectLayout(DrawArgs, parsed.value, "args");
    }
}

fn expectLayout(comptime T: type, reflection: std.json.Value, parameter: []const u8) !void {
    const s = for (reflection.object.get("parameters").?.array.items) |p| {
        if (!std.mem.eql(u8, p.object.get("name").?.string, parameter)) continue;
        const ty = p.object.get("type").?.object;
        break (ty.get("elementType") orelse ty.get("resultType").?).object;
    } else return error.ParameterNotInReflection;
    try std.testing.expectEqual(@as(i64, @sizeOf(T)), s.get("sizes").?.array.items[0].object.get("value").?.integer);
    const fields = s.get("fields").?.array.items;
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
    try std.testing.expectEqual(fields.len, checked);
}
