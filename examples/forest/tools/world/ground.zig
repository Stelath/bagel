const std = @import("std");

pub const Ground = @import("world_format").Ground;

pub const units_per_metre = 100;
pub const scale: f32 = 1.0 / @as(f32, units_per_metre);
pub const offset: f32 = 0;

pub fn encode(h: f32) u16 {
    return @intFromFloat(@round(std.math.clamp(h * units_per_metre, 0, 65535)));
}

pub fn stored(h: f32) f32 {
    return offset + @as(f32, @floatFromInt(encode(h))) * scale;
}
