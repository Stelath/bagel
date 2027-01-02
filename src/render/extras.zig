const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const lod = @import("lod.zig");
const shadow = @import("shadow.zig");
const Environment = @import("environment.zig").Environment;
const lighting = @import("lighting.zig");
const Stage = @import("stage.zig").Stage;
const Solids = @import("solids.zig").Solids;
const Clipmap = @import("gi.zig").Clipmap;
const Terrain = @import("terrain.zig").Terrain;
const View = @import("view.zig").View;
const Rooms = @import("rooms.zig").Rooms;
const glazing_layer = @import("glazing.zig");
const Passes = @import("passes.zig").Passes;

pub const Extras = @import("packages").Extras;

pub const Moment = enum { simulate, depth, shadow, surface, colour, seeThrough, afterSmoothing };

pub const Quality = enum { auto, ultra, native, high, balanced, fast };

pub const Given = struct {
    base: *const Stage,
    solids: *const Solids,
    bounce: *Clipmap,
    ground: ?*Terrain,
    told_veil: *?shadow.Veil,
    device: *gpu.Device,
    frame: *gpu.Frame,
    allocator: std.mem.Allocator,
    view: lod.View,
    ray: [3]math.Vec3,
    unjittered: View,
    size: [2]u32,
    seconds: f32,
    shutter: f32,
    environment: *const Environment,
    quality: Quality,
    uniform: gpu.Buffer,
    light: lighting.Lighting,
    rooms: ?*const Rooms,
    glazing: []const glazing_layer.Glazing,
    weather: bool,
    guides: bool,
    colour: gpu.Texture,
    depth: gpu.Texture,
    covered: bool = false,
    renewed: u32,
    passes: *Passes,

    pub const light_bindings = lighting.bindings;
    pub const room_bindings = Rooms.bindings;
    pub const copy_shader = @embedFile("shaders/watercopy");

    pub fn mirror(s: *Given, order: []const glazing_layer.GlazingId, to: gpu.Texture) !void {
        return s.bounce.mirrorGlazing(s.base, s.solids, s.light, order, to);
    }

    pub fn veil(s: *Given, v: shadow.Veil) void {
        s.told_veil.* = v;
    }

    pub fn moveMarks(s: *Given, squares: [2][4]f32) void {
        s.ground.?.moveMarks(s.device, squares);
    }
};

pub fn LayerOf(comptime extra: type) type {
    if (!@hasDecl(extra, "Layer")) return struct {};
    inline for (comptime std.enums.values(Moment)) |m| if (@hasDecl(extra.Layer, @tagName(m))) return extra.Layer;
    @compileError(@typeName(extra) ++ ".Layer draws in no moment a frame has; Moment in src/render/extras.zig lists them");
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
