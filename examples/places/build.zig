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
    .{ .name = "fireweed_young", .file = "converted/places/fireweed_young.glb", .source = .{ .foliage_error = 1.5 } },
    .{ .name = "fireweed_seed", .file = "converted/places/fireweed_seed.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "fireweed_leafy", .file = "converted/places/fireweed_leafy.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "fireweed_stand_a", .file = "converted/places/fireweed_stand_a.glb", .source = .{ .foliage_error = 1.8 } },
    .{ .name = "fireweed_stand_b", .file = "converted/places/fireweed_stand_b.glb", .source = .{ .foliage_error = 1.8 } },
    .{ .name = "fireweed_stand_c", .file = "converted/places/fireweed_stand_c.glb", .source = .{ .foliage_error = 1.8 } },
    .{ .name = "fireweed_green_a", .file = "converted/places/fireweed_green_a.glb", .source = .{ .foliage_error = 3 } },
    .{ .name = "fireweed_green_b", .file = "converted/places/fireweed_green_b.glb", .source = .{ .foliage_error = 3 } },
    .{ .name = "tuft_green", .file = "converted/places/tuft_green.glb" },
    .{ .name = "tuft_straw", .file = "converted/places/tuft_straw.glb" },
    .{ .name = "umbel", .file = "converted/places/umbel.glb" },
    .{ .name = "bare_tree_a", .file = "converted/places/bare_tree_a.glb" },
    .{ .name = "bare_tree_b", .file = "converted/places/bare_tree_b.glb" },
    .{ .name = "wrack_stick_a", .file = "converted/places/wrack_stick_a.glb" },
    .{ .name = "wrack_stick_b", .file = "converted/places/wrack_stick_b.glb" },
    .{ .name = "wrack_reed_a", .file = "converted/places/wrack_reed_a.glb" },
    .{ .name = "wrack_reed_b", .file = "converted/places/wrack_reed_b.glb" },
    .{ .name = "wrack_flecks_a", .file = "converted/places/wrack_flecks_a.glb" },
    .{ .name = "wrack_flecks_b", .file = "converted/places/wrack_flecks_b.glb" },
    .{ .name = "wrack_weed", .file = "converted/places/wrack_weed.glb" },
    .{ .name = "wrack_log", .file = "converted/places/wrack_log.glb" },
    .{ .name = "bush", .file = "converted/places/bush.glb", .source = .{ .foliage_error = 1.8 } },
    .{ .name = "spruce", .file = "converted/places/spruce.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "scrub_a", .file = "converted/places/scrub_a.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "scrub_b", .file = "converted/places/scrub_b.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "rock_cliff_0", .file = "converted/places/rock_cliff_0.glb", .source = .{ .max_texture_size = 1024 } },
    .{ .name = "rock_cliff_1", .file = "converted/places/rock_cliff_1.glb" },
    .{ .name = "rock_cliff_2", .file = "converted/places/rock_cliff_2.glb" },
    .{ .name = "rock_cliff_3", .file = "converted/places/rock_cliff_3.glb" },
    .{ .name = "rock_cliff_4", .file = "converted/places/rock_cliff_4.glb" },
    .{ .name = "rock_cliff_5", .file = "converted/places/rock_cliff_5.glb" },
    .{ .name = "rock_cliff_6", .file = "converted/places/rock_cliff_6.glb" },
    .{ .name = "rock_cliff_7", .file = "converted/places/rock_cliff_7.glb", .source = .{ .max_texture_size = 1024 } },
    .{ .name = "rock_quarry_a", .file = "converted/places/rock_quarry_a.glb", .source = .{ .triangle_budget = 16000 } },
    .{ .name = "rock_quarry_b", .file = "converted/places/rock_quarry_b.glb", .source = .{ .triangle_budget = 16000 } },
    .{ .name = "rock_quarry_c", .file = "converted/places/rock_quarry_c.glb", .source = .{ .triangle_budget = 16000 } },
    .{ .name = "rock_wet_a", .file = "converted/places/rock_wet_a.glb", .source = .{ .triangle_budget = 16000 } },
    .{ .name = "rock_wet_b", .file = "converted/places/rock_wet_b.glb", .source = .{ .triangle_budget = 16000 } },
    .{ .name = "rock_slab_a", .file = "converted/places/rock_slab_a.glb", .source = .{ .triangle_budget = 60000 } },
    .{ .name = "rock_slab_b", .file = "converted/places/rock_slab_b.glb", .source = .{ .triangle_budget = 60000 } },
    .{ .name = "rock_block_a", .file = "converted/places/rock_block_a.glb", .source = .{ .triangle_budget = 20000 } },
    .{ .name = "rock_block_b", .file = "converted/places/rock_block_b.glb", .source = .{ .triangle_budget = 20000 } },
    .{ .name = "rock_awash", .file = "converted/places/rock_awash.glb", .source = .{ .triangle_budget = 20000 } },
    // The falls' plants, by tools/grow_falls.sh, and some of the forest's.
    .{ .name = "turf_long", .file = "converted/places/turf_long.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "turf_mid", .file = "converted/places/turf_mid.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "turf_short", .file = "converted/places/turf_short.glb", .source = .{ .foliage_error = 1.2 } },
    .{ .name = "turf_rust", .file = "converted/places/turf_rust.glb", .source = .{ .foliage_error = 1.6 } },
    .{ .name = "turf_beard_green", .file = "converted/places/turf_beard_green.glb", .source = .{ .foliage_error = 1.6 } },
    .{ .name = "turf_beard_lime", .file = "converted/places/turf_beard_lime.glb", .source = .{ .foliage_error = 1.6 } },
    .{ .name = "turf_beard_gold", .file = "converted/places/turf_beard_gold.glb", .source = .{ .foliage_error = 1.6 } },
    .{ .name = "turf_dead", .file = "converted/places/turf_dead.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "moss", .file = "converted/places/moss.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "herb_tall", .file = "converted/places/herb_tall.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "herb_low", .file = "converted/places/herb_low.glb", .source = .{ .foliage_error = 2 } },
    .{ .name = "herb_pink", .file = "converted/places/herb_pink.glb", .source = .{ .foliage_error = 1 } },
    .{ .name = "spill", .file = "converted/places/spill.glb", .source = .{ .foliage_error = 1.5 } },
    .{ .name = "spill_light", .file = "converted/places/spill_light.glb", .source = .{ .foliage_error = 1.5 } },
    .{ .name = "yellow_bush", .file = "converted/places/yellow_bush.glb", .source = .{ .foliage_error = 2.2 } },
    .{ .name = "green_bush", .file = "converted/places/green_bush.glb", .source = .{ .foliage_error = 2.2 } },
    .{ .name = "maple_shoot", .file = "converted/places/maple_shoot.glb", .source = .{ .foliage_error = 1.2 } },
    .{ .name = "maple_sapling", .file = "converted/places/maple_sapling.glb", .source = .{ .foliage_error = 1.2 } },
    .{ .name = "maple_front", .file = "converted/places/maple_front.glb" },
    .{ .name = "old_spruce", .file = "converted/places/old_spruce.glb", .source = .{ .foliage_error = 0.7 } },
    .{ .name = "dead_trunk", .file = "converted/places/dead_trunk.glb", .source = .{ .max_texture_size = 2048 } },
    .{ .name = "maple_dome", .file = "converted/places/maple_dome.glb", .source = .{ .foliage_error = 3, .wood_error = 3, .max_texture_size = 1024 } },
    .{ .name = "maple_thin", .file = "converted/places/maple_thin.glb", .source = .{ .foliage_error = 1.8, .wood_error = 3, .max_texture_size = 1024 } },
    .{ .name = "maple_layered", .file = "converted/places/maple_layered.glb", .source = .{ .foliage_error = 2.4, .wood_error = 3, .max_texture_size = 1024 } },
    .{ .name = "maple_yellow", .file = "converted/places/maple_yellow.glb", .source = .{ .foliage_error = 2.4, .wood_error = 3, .max_texture_size = 1024 } },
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

    // The beach's generated sands and the forest's grounds.
    const ground = b.createModule(.{ .root_source_file = forest(b, "ground.zig"), .target = b.graph.host, .optimize = .ReleaseFast });
    const images = b.addRunArtifact(b.addExecutable(.{ .name = "ground", .root_module = ground })).addOutputDirectoryArg("ground");
    const sand = b.createModule(.{ .root_source_file = b.path("tools/sand.zig"), .target = b.graph.host, .optimize = .ReleaseFast, .imports = &.{.{ .name = "ground", .module = ground }} });
    const beach = b.addRunArtifact(b.addExecutable(.{ .name = "sand", .root_module = sand })).addOutputDirectoryArg("sand");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "sand-test", .root_module = sand })).step);
    const layers = [_]struct { name: []const u8, images: ?[]const u8 = null, size: f32, scan: ?[2][]const u8 = null, sand: ?[]const u8 = null, mean: ?[3]f32 = null }{
        .{ .name = "sand", .size = 6, .sand = "damp_beach_sand", .mean = .{ 0.16, 0.127, 0.093 } },
        .{ .name = "crust", .size = 6, .sand = "sand_03", .mean = .{ 0.25, 0.199, 0.146 } },
        .{ .name = "meadow", .size = 2, .scan = .{ "Forest_Floor", "sfjmafua" } },
        .{ .name = "turf", .images = "meadow", .size = 2, .scan = .{ "Forest_Floor", "sfjmafua" }, .mean = .{ 0.125, 0.170, 0.034 } },
        .{ .name = "straw", .images = "meadow", .size = 2, .scan = .{ "Forest_Floor", "sfjmafua" }, .mean = .{ 0.205, 0.215, 0.074 } },
        .{ .name = "litter", .size = 2.5, .scan = .{ "Rocky_Forest_Floor", "vl0gbbwo" } },
        .{ .name = "moss", .size = 2, .scan = .{ "Mossy_Forest_Floor", "vfylbge" } },
        .{ .name = "rock", .size = 2, .scan = .{ "River_Bank_Rocks", "tcnjehgs" } },
    };
    const sets = b.allocator.alloc(bagel.GroundSource, layers.len) catch @panic("OOM");
    for (sets, layers) |*set, l| {
        const from = if (l.sand != null) beach else images;
        set.* = .{
            .name = l.name,
            .size = l.size,
            .base_color = from.path(b, b.fmt("{s}_color.png", .{l.images orelse l.name})),
            .normal = from.path(b, b.fmt("{s}_normal.png", .{l.images orelse l.name})),
            .roughness = from.path(b, b.fmt("{s}_roughness.png", .{l.images orelse l.name})),
            .height = from.path(b, b.fmt("{s}_height.png", .{l.images orelse l.name})),
            .mean = l.mean,
        };
        // Sand scanned on a beach in its place, where the folder of models has it: Poly Haven's 4K images.
        if (assets) |root| if (l.sand) |scan| {
            const stem = b.pathJoin(&.{ root, "polyhaven/sand", scan });
            if (std.Io.Dir.cwd().access(b.graph.io, b.fmt("{s}_Diffuse.jpg", .{stem}), .{})) {
                set.size = 2;
                set.base_color = .{ .cwd_relative = b.fmt("{s}_Diffuse.jpg", .{stem}) };
                set.normal = .{ .cwd_relative = b.fmt("{s}_nor_gl.jpg", .{stem}) };
                set.roughness = .{ .cwd_relative = b.fmt("{s}_Rough.jpg", .{stem}) };
                set.height = .{ .cwd_relative = b.fmt("{s}_Displacement.png", .{stem}) };
                set.max_texture_size = 2048;
            } else |_| {}
        };
        // A scanned surface in its place, where the folder of models has it: Megascans' 4K JPEG download.
        const root = assets orelse continue;
        const scan = l.scan orelse continue;
        const lower = std.ascii.allocLowerString(b.allocator, scan[0]) catch @panic("OOM");
        const stem = b.pathJoin(&.{ root, "fab", b.fmt("{s}_{s}_4k", .{ lower, scan[1] }), b.fmt("{s}_{s}_4K_", .{ scan[0], scan[1] }) });
        std.Io.Dir.cwd().access(b.graph.io, b.fmt("{s}BaseColor.jpg", .{stem}), .{}) catch continue;
        set.base_color = .{ .cwd_relative = b.fmt("{s}BaseColor.jpg", .{stem}) };
        set.normal = .{ .cwd_relative = b.fmt("{s}Normal.jpg", .{stem}) };
        set.roughness = .{ .cwd_relative = b.fmt("{s}Roughness.jpg", .{stem}) };
        set.height = .{ .cwd_relative = b.fmt("{s}Displacement.jpg", .{stem}) };
        set.max_texture_size = 2048;
    }
    bagel.addGame(b, .{ .name = "places", .root = b.path("src/game.zig"), .meshes = found.items, .baked = blobs, .ground = sets, .world = world, .data = &.{.{ .name = "water", .file = water }} });
}
