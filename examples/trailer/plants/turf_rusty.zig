//! The same turf where autumn has got to it.

const turf = @import("turf.zig");

pub const materials = .{ .blade = turf.blade(&.{
    .{ .young = .{ 0.104, 0.061, 0.040 }, .old = .{ 0.149, 0.085, 0.057 }, .dry = 0 },
    .{ .young = .{ 0.135, 0.091, 0.057 }, .old = .{ 0.188, 0.129, 0.087 }, .dry = 0 },
    .{ .young = .{ 0.085, 0.085, 0.052 }, .old = .{ 0.126, 0.114, 0.075 }, .dry = 0 },
    .{ .young = .{ 0.171, 0.134, 0.144 }, .old = .{ 0.234, 0.184, 0.215 }, .dry = 0.002, .spots = 0.3 },
}) };

pub const make = turf.make;
