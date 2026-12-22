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
    // The headland's and the dune's plants and the tide's wrack, from tools/grow_plants.py.
    .{ .name = "fireweed_tall", .file = "converted/places/fireweed_tall.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "fireweed_late", .file = "converted/places/fireweed_late.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "fireweed_seed", .file = "converted/places/fireweed_seed.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "fireweed_leafy", .file = "converted/places/fireweed_leafy.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "fireweed_stand_a", .file = "converted/places/fireweed_stand_a.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "fireweed_stand_b", .file = "converted/places/fireweed_stand_b.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "fireweed_stand_c", .file = "converted/places/fireweed_stand_c.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "fireweed_green_a", .file = "converted/places/fireweed_green_a.glb", .source = .{ .foliage_error = 3 } },
    .{ .name = "fireweed_green_b", .file = "converted/places/fireweed_green_b.glb", .source = .{ .foliage_error = 3 } },
    .{ .name = "tuft_green", .file = "converted/places/tuft_green.glb" },
    .{ .name = "tuft_straw", .file = "converted/places/tuft_straw.glb" },
    .{ .name = "umbel", .file = "converted/places/umbel.glb" },
    .{ .name = "bare_tree_a", .file = "converted/places/bare_tree_a.glb" },
    .{ .name = "bare_tree_b", .file = "converted/places/bare_tree_b.glb" },
    .{ .name = "wrack_stick_a", .file = "converted/places/wrack_stick_a.glb" },
    .{ .name = "wrack_stick_b", .file = "converted/places/wrack_stick_b.glb" },
    .{ .name = "wrack_weed", .file = "converted/places/wrack_weed.glb" },
    .{ .name = "wrack_log", .file = "converted/places/wrack_log.glb" },
    .{ .name = "bush", .file = "converted/places/bush.glb", .source = .{ .foliage_error = 1.8 } },
    .{ .name = "spruce", .file = "converted/places/spruce.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "scrub_a", .file = "converted/places/scrub_a.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "scrub_b", .file = "converted/places/scrub_b.glb", .source = .{ .foliage_error = 1 } },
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
        .{ .name = "turf", .images = "meadow", .size = 2, .mean = .{ 0.125, 0.170, 0.034 } },
        .{ .name = "straw", .images = "meadow", .size = 2, .mean = .{ 0.205, 0.215, 0.074 } },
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
