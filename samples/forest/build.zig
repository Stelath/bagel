const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    // The test tree, generated on the build machine. A fixed mode: its bytes differ between Debug and release.
    const tree = b.addRunArtifact(b.addExecutable(.{ .name = "tree", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/tree.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
    }) }));
    const tree_dir = tree.addOutputDirectoryArg("tree");
    bagel.addGame(b, .{
        .name = "forest",
        .root = b.path("src/game.zig"),
        .meshes = &.{.{ .name = "tree", .source = tree_dir.path(b, "tree.gltf") }},
    });
}
