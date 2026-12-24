const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const assets = b.option([]const u8, "assets", "A folder of models (see README.md); without it the garden is its floor plan in boxes");
    var found: std.ArrayList(bagel.MeshSource) = .empty;
    const none = b.addWriteFiles().add("none", "");
    var film = none;
    var placed = none;
    var panes = none;
    // Every model tools/import.py has made.
    if (assets) |root| {
        const folder = b.pathJoin(&.{ root, "converted/backyard" });
        // Models added since are found by the next build.
        b.dependOnDirectoryContents(.{ .cwd_relative = folder });
        const io = b.graph.io;
        if (std.Io.Dir.cwd().openDir(io, folder, .{ .iterate = true })) |dir| {
            var files = dir.iterate();
            while (files.next(io) catch null) |file| if (std.mem.endsWith(u8, file.name, ".glb")) {
                const name = b.dupe(file.name[0 .. file.name.len - 4]);
                // Blades, petals and the leaves of the trees over the roof are a pixel or two wide: an error of the usual size
                // would make straps and rags of them.
                const fine: ?f32 = for ([_][]const u8{ "lawn_p_", "horizon_tree_", "plants_", "props_coir" }, [_]f32{ 0.8, 0.8, 0.8, 0.2 }) |start, pixels| {
                    if (std.mem.startsWith(u8, name, start)) break pixels;
                } else null;
                found.append(b.allocator, .{ .name = name, .source = .{ .cwd_relative = b.pathJoin(&.{ folder, file.name }) }, .foliage_error = fine }) catch @panic("OOM");
            };
            film = .{ .cwd_relative = b.pathJoin(&.{ folder, "film.bin" }) };
            placed = .{ .cwd_relative = b.pathJoin(&.{ folder, "placed.bin" }) };
            panes = .{ .cwd_relative = b.pathJoin(&.{ folder, "panes.bin" }) };
        } else |_| std.debug.print("-Dassets: no {s}, so the garden is its floor plan in boxes\n", .{folder});
        std.mem.sort(bagel.MeshSource, found.items, {}, struct {
            fn less(_: void, x: bagel.MeshSource, y: bagel.MeshSource) bool {
                return std.mem.lessThan(u8, x.name, y.name);
            }
        }.less);
    }

    const imports: []const std.Build.Module.Import = &.{.{ .name = "world_format", .module = bagel.worldFormatModule(b) }};
    const tool = b.createModule(.{ .root_source_file = b.path("tools/world.zig"), .target = b.graph.host, .optimize = .ReleaseFast, .imports = imports });
    const run = b.addRunArtifact(b.addExecutable(.{ .name = "world", .root_module = tool }));
    const world = run.addOutputDirectoryArg("world");
    if (found.items.len > 0) run.addArg("sunk");
    const tests = b.step("test", "Run the world tool's and the film's tests");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "world-test", .root_module = tool })).step);
    const reel = b.createModule(.{ .root_source_file = b.path("src/film.zig"), .target = b.graph.host });
    reel.addAnonymousImport("film", .{ .root_source_file = none });
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "film-test", .root_module = reel })).step);

    // The forest's generated grounds.
    const ground = b.createModule(.{ .root_source_file = b.path("../forest/tools/ground.zig"), .target = b.graph.host, .optimize = .ReleaseFast });
    const images = b.addRunArtifact(b.addExecutable(.{ .name = "ground", .root_module = ground })).addOutputDirectoryArg("ground");
    var sets: [2]bagel.GroundSource = undefined;
    for (&sets, [_][2][]const u8{ .{ "lawn", "meadow" }, .{ "soil", "litter" } }) |*set, names| set.* = .{
        .name = names[0],
        .size = 2,
        .base_color = images.path(b, b.fmt("{s}_color.png", .{names[1]})),
        .normal = images.path(b, b.fmt("{s}_normal.png", .{names[1]})),
        .roughness = images.path(b, b.fmt("{s}_roughness.png", .{names[1]})),
        .height = images.path(b, b.fmt("{s}_height.png", .{names[1]})),
    };
    bagel.addGame(b, .{ .name = "backyard", .root = b.path("src/game.zig"), .meshes = found.items, .ground = &sets, .world = world, .data = &.{ .{ .name = "film", .file = film }, .{ .name = "placed", .file = placed }, .{ .name = "panes", .file = panes } } });
}
