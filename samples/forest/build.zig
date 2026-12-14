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
    _ = worldBake(b);
}

/// The world bake (tools/world). `zig build world` generates the world into the build cache, rerun only
/// when the tool or its options change; `-Dworld-size=2048` makes the browser's world. Returns the
/// generated folder for whatever embeds or installs it. `zig build test` runs the tool's tests in Debug and
/// ReleaseFast, and `zig build world-pictures -- <folder> [--seed N] [--size metres]` draws trial pictures.
fn worldBake(b: *std.Build) std.Build.LazyPath {
    const seed = b.option(u32, "world-seed", "Seed of the generated world (default 1)") orelse 1;
    const size = b.option(u32, "world-size", "Side of the generated world in metres (default 8192)") orelse 8192;
    const tool = b.addExecutable(.{ .name = "world", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/world/main.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
    }) });
    const run = b.addRunArtifact(tool);
    const dir = run.addOutputDirectoryArg("world");
    run.addArgs(&.{ "--seed", b.fmt("{d}", .{seed}), "--size", b.fmt("{d}", .{size}) });
    b.step("world", "Generate the world").dependOn(&run.step);

    const tests = b.step("test", "Run the world tool's tests");
    for ([_]std.builtin.OptimizeMode{ .Debug, .ReleaseFast }) |mode| {
        tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = b.fmt("world-test-{t}", .{mode}), .root_module = b.createModule(.{
            .root_source_file = b.path("tools/world/main.zig"),
            .target = b.graph.host,
            .optimize = mode,
        }) })).step);
    }

    const pictures = b.addRunArtifact(b.addExecutable(.{ .name = "world-pictures", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/world/pictures.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
    }) }));
    pictures.addPassthruArgs();
    b.step("world-pictures", "Draw trial pictures of a generated world into a folder").dependOn(&pictures.step);
    return dir;
}
