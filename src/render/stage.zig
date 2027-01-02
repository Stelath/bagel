const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const shared = @import("shared.zig");
const Environment = @import("environment.zig").Environment;
const View = @import("view.zig").View;
const Passes = @import("passes.zig").Passes;

pub const Stage = struct {
    device: *gpu.Device,
    frame: *gpu.Frame,
    allocator: std.mem.Allocator,
    passes: *Passes,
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
    show: shared.Show,
    weather: bool = false,
    guides: bool = false,
    renewed: u32 = 0,
};
