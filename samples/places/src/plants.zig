//! How the places' plants are drawn: how small each may get, and how it gives way to the wind.
const std = @import("std");
const bagel = @import("bagel");

const Plant = struct { prefix: []const u8, minimum_px: f32 = 0, bend: f32 = 1, branch: f32 = 1, flutter: f32 = 0.6 };

const plants = [_]Plant{
    // What hangs from the falls' lip, and the herbs and bushes about it. Herbs answer a wind that hardly moves a tree.
    .{ .prefix = "turf", .minimum_px = 6 },
    .{ .prefix = "spill", .minimum_px = 6 },
    .{ .prefix = "moss", .minimum_px = 8, .bend = 0 },
    .{ .prefix = "herb", .minimum_px = 9, .bend = 5 },
    .{ .prefix = "burdock", .minimum_px = 9, .bend = 5 },
    .{ .prefix = "mugwort", .minimum_px = 9, .bend = 5 },
    .{ .prefix = "cushion", .minimum_px = 9, .bend = 5 },
    .{ .prefix = "yellow_bush", .minimum_px = 6, .bend = 3 },
    .{ .prefix = "green_bush", .minimum_px = 6, .bend = 3 },
    .{ .prefix = "maple_shoot", .bend = 3 },
    .{ .prefix = "maple_sapling", .bend = 3 },
    .{ .prefix = "maple_front", .bend = 2 },
    .{ .prefix = "dead_trunk", .bend = 0, .branch = 0, .flutter = 0 },
};

/// Null for a kind that moves and is drawn as a tree.
pub fn drawing(name: []const u8) ?bagel.WorldKind {
    for (plants) |p| if (std.mem.startsWith(u8, name, p.prefix)) return .{
        .kind = name,
        .mesh = name,
        .minimum_px = p.minimum_px,
        .voxels = false,
        .wind = .{ .wood = .{ .bend = p.bend, .branch = p.branch }, .foliage = .{ .bend = p.bend, .branch = p.branch, .flutter = p.flutter } },
    };
    return null;
}
