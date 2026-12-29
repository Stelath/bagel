//! The same turf where autumn has got to it.

const turf = @import("turf.zig");

pub const materials = .{ .blade = turf.blade(&.{
    .{ .young = .{ 0.118, 0.068, 0.040 }, .old = .{ 0.169, 0.094, 0.057 }, .dry = 0 },
    .{ .young = .{ 0.153, 0.101, 0.057 }, .old = .{ 0.214, 0.143, 0.087 }, .dry = 0 },
    .{ .young = .{ 0.097, 0.094, 0.052 }, .old = .{ 0.143, 0.127, 0.075 }, .dry = 0 },
    .{ .young = .{ 0.194, 0.149, 0.144 }, .old = .{ 0.266, 0.204, 0.215 }, .dry = 0.002, .spots = 0.3 },
}) };

pub const make = turf.make;
