//! How the plants of the headland and the dune are drawn: how small each may get, and how it gives way to the wind.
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
};

/// Null for a kind that is not a plant of these places.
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
