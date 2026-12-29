const std = @import("std");
const bagel = @import("bagel");
pub fn build(b: *std.Build) void {
    const world: bagel.Package = .{ .part = .sky, .name = "ToyWorld", .module = "toy_world", .file = b.path("toy_world.slang"), .planet = true };
    bagel.addGame(b, .{ .name = "toyworld", .root = b.path("game.zig"), .use = &.{ bagel.cel, world } });
}
