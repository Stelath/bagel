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
    jitter: [2]f32,
    salt: u32,
    last: ?math.Mat4,
    size: [2]u32,
    seconds: f32,
    wind: shared.Wind,
    last_wind: shared.Wind,
    went: f32,
    show: shared.Show,
    weather: bool,
    guides: bool,
    renewed: u32,
};

pub const Moves = struct { transforms: ?gpu.Buffer, count: u32 };
