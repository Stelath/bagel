//! The same turf where autumn has got to it.

const turf = @import("turf.zig");

pub const materials = .{ .blade = turf.blade(&.{
    .{ .young = .{ 0.127, 0.068, 0.023 }, .old = .{ 0.182, 0.094, 0.033 }, .dry = 0 },
    .{ .young = .{ 0.165, 0.101, 0.033 }, .old = .{ 0.231, 0.143, 0.050 }, .dry = 0 },
    .{ .young = .{ 0.105, 0.094, 0.030 }, .old = .{ 0.154, 0.127, 0.043 }, .dry = 0 },
    .{ .young = .{ 0.209, 0.149, 0.083 }, .old = .{ 0.286, 0.204, 0.124 }, .dry = 0.002, .spots = 0.3 },
}) };

pub const make = turf.make;
