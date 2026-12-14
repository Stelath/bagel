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
    const world = worldBake(b);
    bagel.addGame(b, .{
        .name = "forest",
        .root = b.path("src/game.zig"),
        .meshes = &.{.{ .name = "tree", .source = tree_dir.path(b, "tree.gltf") }},
        .world = world.generate(b, 8192)[1],
        // The browser holds its whole world in memory.
        .web_world = world.generate(b, 2048)[1],
    });
}

/// The world bake (tools/world), which writes its files with the engine's own writers. `zig build world`
/// generates a world into the build cache with `-Dworld-seed` and `-Dworld-size`, rerun only when the
/// tool or its options change; the game gets the 8 km world on desktop and the 2 km one in the browser,
/// both of that seed. `zig build test` runs the tool's tests in Debug and ReleaseFast, and
/// `zig build world-pictures -- <folder> [--seed N] [--size metres]` draws trial pictures.
fn worldBake(b: *std.Build) WorldBake {
    const seed = b.option(u32, "world-seed", "Seed of the generated world (default 1)") orelse 1;
    const size = b.option(u32, "world-size", "Side of `zig build world`'s world in metres (default 8192)") orelse 8192;
    const format = bagel.worldFormatModule(b);
    const imports: []const std.Build.Module.Import = &.{.{ .name = "world_format", .module = format }};
    const bake: WorldBake = .{ .seed = seed, .tool = b.addExecutable(.{ .name = "world", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/world/main.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .imports = imports,
    }) }) };
    b.step("world", "Generate the world").dependOn(&bake.generate(b, size)[0].step);

    const tests = b.step("test", "Run the world tool's tests");
    for ([_]std.builtin.OptimizeMode{ .Debug, .ReleaseFast }) |mode| {
        tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = b.fmt("world-test-{t}", .{mode}), .root_module = b.createModule(.{
            .root_source_file = b.path("tools/world/main.zig"),
            .target = b.graph.host,
            .optimize = mode,
            .imports = imports,
        }) })).step);
    }

    const pictures = b.addRunArtifact(b.addExecutable(.{ .name = "world-pictures", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/world/pictures.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .imports = imports,
    }) }));
    pictures.addPassthruArgs();
    b.step("world-pictures", "Draw trial pictures of a generated world into a folder").dependOn(&pictures.step);
    return bake;
}

const WorldBake = struct {
    seed: u32,
    tool: *std.Build.Step.Compile,

    /// Generates a world `size` metres a side; returns the step and the folder.
    fn generate(w: WorldBake, b: *std.Build, size: u32) struct { *std.Build.Step.Run, std.Build.LazyPath } {
        const run = b.addRunArtifact(w.tool);
        const dir = run.addOutputDirectoryArg("world");
        run.addArgs(&.{ "--seed", b.fmt("{d}", .{w.seed}), "--size", b.fmt("{d}", .{size}) });
        return .{ run, dir };
    }
};
