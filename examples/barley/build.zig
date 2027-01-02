const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const noise = b.createModule(.{ .root_source_file = b.path("../forest/tools/world/noise.zig") });
    const tool = b.createModule(.{ .root_source_file = b.path("tools/world.zig"), .target = b.graph.host, .optimize = .ReleaseFast, .imports = &.{
        .{ .name = "world_format", .module = bagel.worldFormatModule(b) },
        .{ .name = "noise", .module = noise },
    } });
    const world = b.addRunArtifact(b.addExecutable(.{ .name = "world", .root_module = tool })).addOutputDirectoryArg("world");
    const tests = b.step("test", "Run the world tool's tests");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "world-test", .root_module = tool })).step);

    var crop = bagel.makeMaterial(b, b.path("../materials/materials/green_sward.zig"), 1024).ground(b, "crop");
    crop.mean = .{ 0.165, 0.225, 0.055 };
    bagel.addGame(b, .{
        .name = "barley",
        .root = b.path("src/game.zig"),
        .use = &.{ bagel.ground, bagel.layered, bagel.varied },
        .meshes = &.{
            bagel.makePlant(b, "bush", b.path("plants/hedge.zig"), .{}),
            bagel.makePlant(b, "bush_other", b.path("plants/hedge.zig"), .{ .seed = 2 }),
            bagel.makePlant(b, "bare_bush", b.path("plants/bare_bush.zig"), .{}),
        },
        .ground = &.{ crop, bagel.makeMaterial(b, b.path("../squirrel/materials/humus.zig"), 1024).ground(b, "soil") },
        .world = world,
    });
}
