const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const shared = @import("shared.zig");
const Environment = @import("environment.zig").Environment;
const View = @import("view.zig").View;
const Passes = @import("passes.zig").Passes;
const extras_layer = @import("extras.zig");

pub const Quality = enum { auto, ultra, native, high, balanced, fast };

pub const Variant = struct { weather: bool, guides: bool };

pub const Stage = struct {
    device: *gpu.Device,
    frame: *gpu.Frame,
    allocator: std.mem.Allocator,
    passes: *Passes,
    extras: *extras_layer.Extras,
    quality: Quality = .auto,
    environment: *const Environment,
    uniform: gpu.Buffer,
    view: View,
    unjittered: View,
    jitter: [2]f32 = .{ 0, 0 },
    dither: u32 = 0,
    salt: u32 = 0,
    last: ?math.Mat4 = null,
    fresh: bool = true,
    size: [2]u32,
    seconds: f32,
    wind: shared.Wind = .{},
    last_wind: shared.Wind = .{},
    went: f32 = 0,
    handover: f32 = 0,
    show: shared.Show,
    weather: bool = false,
    guides: bool = false,
    renewed: u32 = 0,

    pub fn variant(s: *const Stage) Variant {
        return .{ .weather = s.weather, .guides = s.guides };
    }

    pub fn gather(s: *const Stage, comptime place: extras_layer.Place, given: anytype) !extras_layer.Facts(place) {
        comptime extras_layer.expectPlaces(Stage);
        return extras_layer.ask(s.extras, place, given);
    }

    pub fn ask(s: *const Stage, comptime place: extras_layer.Place, given: anytype) !void {
        _ = try s.gather(place, given);
    }
};
