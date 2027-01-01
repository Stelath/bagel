const std = @import("std");
const bagel = @import("bagel");
pub fn build(b: *std.Build) void {
    bagel.addGame(b, .{ .name = "snow", .root = b.path("game.zig"), .use = &.{bagel.loose} });
}
