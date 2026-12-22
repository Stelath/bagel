const std = @import("std");
const bagel = @import("bagel");

/// A mesh a site places under its name. Without its file under `-Dassets` the place does without it.
const Mesh = struct {
    name: []const u8,
    file: []const u8,
    source: struct { node: ?[]const u8 = null, triangle_budget: ?u32 = null, foliage_error: ?f32 = null, wood_error: ?f32 = null, max_texture_size: ?u32 = null } = .{},
};

const meshes = [_]Mesh{
    .{ .name = "conifer", .file = "converted/conifer.glb" },
};

pub fn build(b: *std.Build) void {
    const assets = b.option([]const u8, "assets", "A folder of models (see README.md); without it the places are bare ground and water");
    const forest = struct {
        fn path(bb: *std.Build, file: []const u8) std.Build.LazyPath {
            return bb.path(bb.fmt("../forest/tools/{s}", .{file}));
        }
    }.path;
    const noise = b.createModule(.{ .root_source_file = forest(b, "world/noise.zig") });
    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "noise", .module = noise },
        .{ .name = "world_format", .module = bagel.worldFormatModule(b) },
        .{ .name = "baked", .module = bagel.bakedFormatModule(b) },
        // Its table of strands; the tool never calls what needs the engine.
        .{ .name = "water", .module = b.createModule(.{ .root_source_file = b.path("src/falls.zig") }) },
    };
    const tool = b.addExecutable(.{ .name = "world", .root_module = b.createModule(.{ .root_source_file = b.path("tools/world.zig"), .target = b.graph.host, .optimize = .ReleaseFast, .imports = imports }) });
    const run = b.addRunArtifact(tool);
    const world = run.addOutputDirectoryArg("world");
    const water = run.addOutputFileArg("water");
    var found: std.ArrayList(bagel.MeshSource) = .empty;
    if (assets) |root| for (meshes) |m| {
        const file = b.pathJoin(&.{ root, m.file });
        std.Io.Dir.cwd().access(b.graph.io, file, .{}) catch {
            std.debug.print("-Dassets: no {s}, so no {s}\n", .{ m.file, m.name });
            continue;
        };
        found.append(b.allocator, .{
            .name = m.name,
            .source = .{ .cwd_relative = file },
            .node = m.source.node,
            .triangle_budget = m.source.triangle_budget,
            .foliage_error = m.source.foliage_error,
            .wood_error = m.source.wood_error,
            .max_texture_size = m.source.max_texture_size,
        }) catch @panic("OOM");
    };
    const blobs = bagel.bakeMeshes(b, found.items);
    // The falls' water strikes the rocks; none are baked yet while the bake's own library is being fetched.
    for (found.items, 0..) |m, i| {
        if (std.mem.startsWith(u8, m.name, "rock_") and i < blobs.desktop.len) run.addPrefixedFileArg(b.fmt("{s}=", .{m.name}), blobs.desktop[i]) else run.addArg(m.name);
    }
    const tests = b.step("test", "Run the world tool's tests");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "world-test", .root_module = b.createModule(.{ .root_source_file = b.path("tools/world.zig"), .target = b.graph.host, .imports = imports }) })).step);

    // The forest's generated grounds; its pebbles stand in for the sand.
    const ground = b.createModule(.{ .root_source_file = forest(b, "ground.zig"), .target = b.graph.host, .optimize = .ReleaseFast });
    const images = b.addRunArtifact(b.addExecutable(.{ .name = "ground", .root_module = ground })).addOutputDirectoryArg("ground");
    const layers = [_]struct { name: []const u8, images: []const u8, size: f32, mean: ?[3]f32 = null }{
        .{ .name = "sand", .images = "pebbles", .size = 2, .mean = .{ 0.30, 0.22, 0.14 } },
        .{ .name = "meadow", .images = "meadow", .size = 2 },
        .{ .name = "litter", .images = "litter", .size = 2.5 },
        .{ .name = "moss", .images = "moss", .size = 1 },
        .{ .name = "rock", .images = "rock", .size = 2 },
    };
    const sets = b.allocator.alloc(bagel.GroundSource, layers.len) catch @panic("OOM");
    for (sets, layers) |*set, l| set.* = .{
        .name = l.name,
        .size = l.size,
        .base_color = images.path(b, b.fmt("{s}_color.png", .{l.images})),
        .normal = images.path(b, b.fmt("{s}_normal.png", .{l.images})),
        .roughness = images.path(b, b.fmt("{s}_roughness.png", .{l.images})),
        .height = images.path(b, b.fmt("{s}_height.png", .{l.images})),
        .mean = l.mean,
    };
    bagel.addGame(b, .{ .name = "places", .root = b.path("src/game.zig"), .meshes = found.items, .baked = blobs, .ground = sets, .world = world, .data = &.{.{ .name = "water", .file = water }} });
}
