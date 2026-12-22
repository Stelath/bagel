//! How the places' plants are drawn: how small each may get, and how it gives way to the wind.
const std = @import("std");
const bagel = @import("bagel");

/// `voxels`: whether it is drawn from its voxel form far off and shades what is under it; the renderer holds only so many.
const Plant = struct { prefix: []const u8, minimum_px: f32 = 0, bend: f32 = 1, branch: f32 = 1, flutter: f32 = 0.6, voxels: bool = false };

const plants = [_]Plant{
    // Herbs answer a wind that hardly moves a tree.
    .{ .prefix = "fireweed_stand", .minimum_px = 6, .bend = 5, .voxels = true },
    .{ .prefix = "fireweed_green", .minimum_px = 6, .bend = 5, .voxels = true },
    .{ .prefix = "fireweed", .minimum_px = 6, .bend = 5 },
    .{ .prefix = "tuft", .minimum_px = 12, .bend = 6 },
    .{ .prefix = "umbel", .minimum_px = 8, .bend = 6 },
    .{ .prefix = "bush", .minimum_px = 6, .voxels = true },
    .{ .prefix = "bare_tree", .voxels = true },
    .{ .prefix = "spruce", .voxels = true },
    .{ .prefix = "scrub", .voxels = true },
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

/// Null for a kind that moves and is drawn as a tree, and for stone.
pub fn drawing(name: []const u8) ?bagel.WorldKind {
    for (plants) |p| if (std.mem.startsWith(u8, name, p.prefix)) return .{
        .kind = name,
        .mesh = name,
        .minimum_px = p.minimum_px,
        .voxels = p.voxels,
        .wind = .{ .wood = .{ .bend = p.bend, .branch = p.branch }, .foliage = .{ .bend = p.bend, .branch = p.branch, .flutter = p.flutter } },
    };
    // What the tide left lies still.
    if (std.mem.startsWith(u8, name, "wrack")) return .{ .kind = name, .mesh = name, .minimum_px = 2, .voxels = false };
    return null;
}
