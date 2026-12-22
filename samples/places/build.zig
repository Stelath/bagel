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
    // The falls' plants, by tools/grow_falls.sh, and some of the forest's.
    .{ .name = "turf_long", .file = "converted/places/turf_long.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "turf_mid", .file = "converted/places/turf_mid.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "turf_short", .file = "converted/places/turf_short.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "turf_rust", .file = "converted/places/turf_rust.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "turf_dead", .file = "converted/places/turf_dead.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "moss", .file = "converted/places/moss.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "herb_tall", .file = "converted/places/herb_tall.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "herb_low", .file = "converted/places/herb_low.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "herb_pink", .file = "converted/places/herb_pink.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "spill", .file = "converted/places/spill.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "yellow_bush", .file = "converted/places/yellow_bush.glb", .source = .{ .foliage_error = 1.2 } },
    .{ .name = "green_bush", .file = "converted/places/green_bush.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "maple_shoot", .file = "converted/places/maple_shoot.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "maple_sapling", .file = "converted/places/maple_sapling.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "maple_front", .file = "converted/places/maple_front.glb" },
    .{ .name = "old_spruce", .file = "converted/places/old_spruce.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "dead_trunk", .file = "converted/places/dead_trunk.glb", .source = .{ .max_texture_size = 1024 } },
    .{ .name = "maple_dome", .file = "converted/places/maple_dome.glb", .source = .{ .foliage_error = 2.5, .wood_error = 3, .max_texture_size = 1024 } },
    .{ .name = "maple_thin", .file = "converted/places/maple_thin.glb", .source = .{ .foliage_error = 2, .wood_error = 3, .max_texture_size = 1024 } },
    .{ .name = "maple_layered", .file = "converted/places/maple_layered.glb", .source = .{ .foliage_error = 3, .wood_error = 3, .max_texture_size = 1024 } },
    .{ .name = "maple_yellow", .file = "converted/places/maple_yellow.glb", .source = .{ .foliage_error = 3, .wood_error = 3, .max_texture_size = 1024 } },
    .{ .name = "maple_bush", .file = "converted/places/maple_bush.glb", .source = .{ .foliage_error = 3, .wood_error = 3, .max_texture_size = 1024 } },
    .{ .name = "burdock", .file = "converted/undergrowth/burdock.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "mugwort", .file = "converted/undergrowth/mugwort.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "cushion", .file = "converted/undergrowth/cushion.glb", .source = .{ .foliage_error = 2 } },
};

pub fn build(b: *std.Build) void {
    const assets = b.option([]const u8, "assets", "A folder of models (see README.md); without it the places are bare ground and water");
    const forest = struct {
        fn path(bb: *std.Build, file: []const u8) std.Build.LazyPath {
            return bb.path(bb.fmt("../forest/tools/{s}", .{file}));
        }
    }.path;
    const noise = b.createModule(.{ .root_source_file = forest(b, "world/noise.zig") });
    const imports = &.{ std.Build.Module.Import{ .name = "noise", .module = noise }, std.Build.Module.Import{ .name = "world_format", .module = bagel.worldFormatModule(b) } };
    const tool = b.addExecutable(.{ .name = "world", .root_module = b.createModule(.{ .root_source_file = b.path("tools/world.zig"), .target = b.graph.host, .optimize = .ReleaseFast, .imports = imports }) });
    const run = b.addRunArtifact(tool);
    const world = run.addOutputDirectoryArg("world");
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
        run.addArg(m.name);
    };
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
    bagel.addGame(b, .{ .name = "places", .root = b.path("src/game.zig"), .meshes = found.items, .ground = sets, .world = world });
}
