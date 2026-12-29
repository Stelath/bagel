//! The grey brush of dry high country: `scrub.zig`'s stems, seen through a thin felt of narrow silver leaves.

const plant = @import("plant");
const scrub = @import("scrub.zig");

pub const materials = .{
    .bark = plant.Bark(.{ .size = .{ 0.4, 0.8 }, .texels = 1024, .ridge = .{ 0.010, 0.10 }, .deep = 0.002, .plate = .{ 0.01, 0.05 }, .lift = 0.0015, .furrow = .{ 0.060, 0.050, 0.040 }, .side = .{ 0.170, 0.148, 0.120 }, .crest = .{ 0.270, 0.240, 0.200 } }),
    .leaf = plant.Leaf(.{ .long = 0.03, .texels = 1024, .wide = 0.22, .widest = 0.75, .foot = 0.9, .tip = 0.6, .stalk = 0.05, .teeth = 0, .veins = 2, .curl = 0.3, .roll = 0.3, .roughness = 0.8, .through = .{ 0.30, 0.28, 0.17 }, .tones = &.{
        .{ .young = .{ 0.150, 0.158, 0.098 }, .old = .{ 0.205, 0.205, 0.135 }, .vein = .{ 0.24, 0.24, 0.16 } },
        .{ .young = .{ 0.185, 0.165, 0.095 }, .old = .{ 0.260, 0.222, 0.130 }, .vein = .{ 0.28, 0.25, 0.16 } },
        .{ .young = .{ 0.120, 0.132, 0.080 }, .old = .{ 0.170, 0.175, 0.112 }, .vein = .{ 0.20, 0.20, 0.13 } },
    } }),
};

pub fn make(p: *plant.Plant) !void {
    try scrub.grown(p, 7);
}
