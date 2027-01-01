const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const lod = @import("lod.zig");
const shadow = @import("shadow.zig");
const Environment = @import("environment.zig").Environment;
const sky = @import("sky.zig");
const render = @import("renderer.zig");
const Rooms = @import("rooms.zig").Rooms;
const glazing_layer = @import("glazing.zig");

pub const Extras = @import("packages").Extras;

pub const Moment = enum { simulate, depth, shadow, surface, colour, seeThrough, afterSmoothing };

pub const Quality = enum { auto, ultra, native, high, balanced, fast };

pub const Stage = struct {
    renderer: *render.Renderer,
    device: *gpu.Device,
    frame: *gpu.Frame,
    allocator: std.mem.Allocator,
    view: lod.View,
    ray: [3]math.Vec3,
    unjittered: render.View,
    size: [2]u32,
    seconds: f32,
    shutter: f32,
    environment: *const Environment,
    quality: Quality,
    uniform: gpu.Buffer,
    light: *const sky.Sky,
    rooms: ?*const Rooms,
    glazing: []const glazing_layer.Glazing,
    weather: bool,
    guides: bool,
    colour: gpu.Texture,
    depth: gpu.Texture,
    covered: bool = false,
    renewed: u32,
    passes: *Passes,

    pub const light_bindings = sky.bindings;
    pub const room_bindings = Rooms.bindings;
    pub const copy_shader = @embedFile("shaders/watercopy");

    pub fn mirror(s: *Stage, order: []const glazing_layer.GlazingId, to: gpu.Texture) !void {
        return s.renderer.glazing.mirror(s.renderer, s.frame, order, to);
    }

    pub fn veil(s: *Stage, v: shadow.Veil) void {
        s.renderer.veil = v;
    }

    pub fn moveMarks(s: *Stage, squares: [2][4]f32) void {
        s.renderer.terrain.?.moveMarks(s.device, squares);
    }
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

pub fn each(extras: *Extras, comptime moment: Moment, given: anytype) !void {
    inline for (@typeInfo(Extras).@"struct".field_names) |name| {
        const Layer = @FieldType(Extras, name);
        if (@hasDecl(Layer, @tagName(moment))) try @call(.auto, @field(Layer, @tagName(moment)), .{&@field(extras, name)} ++ given);
    }
}

pub fn restart(extras: *Extras, app: anytype) !void {
    inline for (@typeInfo(Extras).@"struct".field_names) |name| {
        if (@hasDecl(@FieldType(Extras, name), "restart")) try @field(extras, name).restart(app);
    }
}

pub const tests = list: {
    var all: []const type = &.{};
    for (@typeInfo(Extras).@"struct".field_names) |name| {
        const Layer = @FieldType(Extras, name);
        if (@hasDecl(Layer, "tests")) all = all ++ Layer.tests;
    }
    break :list all;
};

pub fn deinit(extras: *Extras, d: *gpu.Device, allocator: std.mem.Allocator) void {
    inline for (@typeInfo(Extras).@"struct".field_names) |name| {
        if (@hasDecl(@FieldType(Extras, name), "deinit")) @field(extras, name).deinit(d, allocator);
    }
}
