//! A tuft of the dry country's grass in late summer, bleached to straw.

const turf = @import("turf.zig");

pub const materials = .{ .blade = turf.blade(&.{
    .{ .young = .{ 0.265, 0.180, 0.082 }, .old = .{ 0.370, 0.262, 0.130 }, .dry = 0 },
    .{ .young = .{ 0.200, 0.130, 0.060 }, .old = .{ 0.290, 0.195, 0.095 }, .dry = 0 },
    .{ .young = .{ 0.150, 0.092, 0.045 }, .old = .{ 0.210, 0.135, 0.068 }, .dry = 0 },
    .{ .young = .{ 0.140, 0.140, 0.060 }, .old = .{ 0.215, 0.195, 0.088 }, .dry = 0 },
}) };

pub const make = turf.make;
