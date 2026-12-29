//! A tuft of the dry country's grass in late summer, bleached to straw.

const turf = @import("turf.zig");

pub const materials = .{ .blade = turf.blade(&.{
    .{ .young = .{ 0.215, 0.168, 0.105 }, .old = .{ 0.300, 0.240, 0.160 }, .dry = 0 },
    .{ .young = .{ 0.160, 0.118, 0.074 }, .old = .{ 0.230, 0.175, 0.112 }, .dry = 0 },
    .{ .young = .{ 0.118, 0.082, 0.052 }, .old = .{ 0.165, 0.118, 0.076 }, .dry = 0 },
    .{ .young = .{ 0.112, 0.118, 0.066 }, .old = .{ 0.170, 0.165, 0.095 }, .dry = 0 },
}) };

pub const make = turf.make;
