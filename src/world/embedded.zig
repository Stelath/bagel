//! The browser build's world, embedded. build.zig copies this file, as the module "world_files", beside
//! a copy of the game's world folder named `world`; it is never compiled from here. The index is read at
//! compile time to name the region files, so a corrupt one fails the build.

const std = @import("std");
const format = @import("world_format");

pub const present = true;
pub const embedded = true;

pub const index = @embedFile("world/index.bin");
pub const height = @embedFile("world/height.r16");

const side = (format.readIndex(index) catch |err| @compileError("world/index.bin: " ++ @errorName(err))).region_side;

/// Region (x, z) is `regions[z * side + x]`.
pub const regions: [side * side][]const u8 = blk: {
    @setEvalBranchQuota(100 * side * side + 1000);
    var list: [side * side][]const u8 = undefined;
    for (0..side) |z| for (0..side) |x| {
        list[z * side + x] = @embedFile(std.fmt.comptimePrint("world/regions/" ++ format.region_file, .{ z, x }));
    };
    break :blk list;
};
