const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const lod = @import("lod.zig");
const sky = @import("sky.zig");

pub const Extras = @import("packages").Extras;

pub const Moment = enum { seeThrough };

pub const Stage = struct {
    device: *gpu.Device,
    frame: *gpu.Frame,
    allocator: std.mem.Allocator,
    view: lod.View,
    ray: [3]math.Vec3,
    size: [2]u32,
    uniform: gpu.Buffer,
    light: [light_bindings.len]gpu.Resource,
    weather: bool,
    colour: gpu.Texture,
    depth: gpu.Texture,
    renewed: u32,
    passes: *Passes,

    pub const light_bindings = sky.bindings;
    pub const copy_shader = @embedFile("shaders/watercopy");
};

pub const Passes = struct {
    names: [128][]const u8 = undefined,
    count: usize = 0,

    pub fn label(p: *Passes, name: []const u8) void {
        if (p.count == p.names.len) return;
        p.names[p.count] = name;
        p.count += 1;
    }
};

pub fn LayerOf(comptime extra: type) type {
    if (!@hasDecl(extra, "Layer")) return struct {};
    inline for (comptime std.enums.values(Moment)) |m| if (@hasDecl(extra.Layer, @tagName(m))) return extra.Layer;
    @compileError(@typeName(extra) ++ ".Layer draws in no moment a frame has; Moment in src/render/stage.zig lists them");
}

pub fn has(comptime moment: Moment) bool {
    inline for (@typeInfo(Extras).@"struct".field_names) |name| if (@hasDecl(@FieldType(Extras, name), @tagName(moment))) return true;
    return false;
}

pub fn each(extras: *Extras, comptime moment: Moment, s: *Stage) !void {
    inline for (@typeInfo(Extras).@"struct".field_names) |name| {
        const Layer = @FieldType(Extras, name);
        if (@hasDecl(Layer, @tagName(moment))) try @field(Layer, @tagName(moment))(&@field(extras, name), s);
    }
}

pub fn deinit(extras: *Extras, d: *gpu.Device, allocator: std.mem.Allocator) void {
    inline for (@typeInfo(Extras).@"struct".field_names) |name| {
        if (@hasDecl(@FieldType(Extras, name), "deinit")) @field(extras, name).deinit(d, allocator);
    }
}
