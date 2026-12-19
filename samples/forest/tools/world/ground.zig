//! The height map's quantisation. The map's layout and the height and slope queries everything placed
//! on it uses are the engine's (`Ground` in src/world/format.zig), so an instance's height is exactly
//! what the engine's query returns.

const std = @import("std");

pub const Ground = @import("world_format").Ground;

/// Stored heights are centimetres from 0; the index file records this as its scale and offset.
pub const units_per_metre = 100;
pub const scale: f32 = 1.0 / @as(f32, units_per_metre);
pub const offset: f32 = 0;

pub fn encode(h: f32) u16 {
    return @intFromFloat(@round(std.math.clamp(h * units_per_metre, 0, 65535)));
}

/// A height as it reads back from the map, as `Ground` decodes it.
pub fn stored(h: f32) f32 {
    return offset + @as(f32, @floatFromInt(encode(h))) * scale;
}
