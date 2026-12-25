const std = @import("std");
const bagel = @import("bagel");

const all = [_][]const u8{"oak"};

pub fn build(b: *std.Build) void {
    const only = b.option([]const u8, "plant", "Grow only this one: a file in plants/, without .zig (default: the whole garden)");
    const seed = b.option(u64, "seed", "Which of its kind each plant is (default: 1)") orelse 1;
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    const names: []const []const u8 = if (only) |name| &.{name} else &all;
    for (names) |name|
        meshes.append(b.allocator, bagel.makePlant(b, name, b.path(b.fmt("plants/{s}.zig", .{name})), seed)) catch @panic("OOM");
    bagel.addGame(b, .{ .name = "plants", .root = b.path("game.zig"), .meshes = meshes.items });
}
