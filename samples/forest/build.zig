const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    bagel.addGame(b, .{ .name = "forest", .root = b.path("src/game.zig") });
}
