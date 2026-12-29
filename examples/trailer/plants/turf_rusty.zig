//! The same turf where autumn has got to it.

const turf = @import("turf.zig");

pub const materials = .{ .blade = turf.blade(&.{
    .{ .young = .{ 0.137, 0.078, 0.036 }, .old = .{ 0.197, 0.108, 0.051 }, .dry = 0 },
    .{ .young = .{ 0.178, 0.116, 0.051 }, .old = .{ 0.249, 0.164, 0.078 }, .dry = 0 },
    .{ .young = .{ 0.113, 0.108, 0.046 }, .old = .{ 0.166, 0.146, 0.067 }, .dry = 0 },
    .{ .young = .{ 0.226, 0.171, 0.129 }, .old = .{ 0.309, 0.235, 0.192 }, .dry = 0.002, .spots = 0.3 },
}) };

pub const make = turf.make;
