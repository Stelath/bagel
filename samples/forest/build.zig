const std = @import("std");
const bagel = @import("bagel");
const stand_in_ground = @import("tools/ground.zig");

pub fn build(b: *std.Build) void {
    // The stand-in meshes, generated on the build machine. A fixed mode: their bytes differ between Debug and release.
    const stand_ins = b.createModule(.{ .root_source_file = b.path("tools/stand_ins.zig"), .target = b.graph.host, .optimize = .ReleaseFast });
    const generated = b.addRunArtifact(b.addExecutable(.{ .name = "stand-ins", .root_module = stand_ins })).addOutputDirectoryArg("stand-ins");
    const tests = b.step("test", "Run the world tool's and the stand-in generator's tests");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{
        .name = "stand-ins-test",
        .root_module = b.createModule(.{ .root_source_file = b.path("tools/stand_ins.zig"), .target = b.graph.host }),
    })).step);
    // The stand-in ground sets, generated likewise (tools/ground.zig).
    const ground = b.createModule(.{ .root_source_file = b.path("tools/ground.zig"), .target = b.graph.host, .optimize = .ReleaseFast });
    const ground_images = b.addRunArtifact(b.addExecutable(.{ .name = "ground", .root_module = ground })).addOutputDirectoryArg("ground");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{
        .name = "ground-test",
        .root_module = b.createModule(.{ .root_source_file = b.path("tools/ground.zig"), .target = b.graph.host, .optimize = .ReleaseFast }),
    })).step);
    // The tree first: the self-test draws the game's first mesh. Foliage at 2 pixels of error: under temporal
    // anti-aliasing the canopy keeps its brightness and detail and draws a quarter fewer triangles (docs/plan.md).
    const stand_in_meshes = [_]bagel.MeshSource{
        .{ .name = "tree", .source = generated.path(b, "tree.gltf"), .foliage_error = 2 },
        .{ .name = "conifer", .source = generated.path(b, "conifer.gltf"), .foliage_error = 2 },
        .{ .name = "shrub", .source = generated.path(b, "shrub.gltf"), .foliage_error = 2 },
        .{ .name = "rock", .source = generated.path(b, "rock.gltf") },
    };
    const assets = b.option([]const u8, "assets", "A folder of downloaded models that replace the stand-in meshes (see README.md)");
    const base = if (assets) |root| localMeshes(b, root, generated) else &stand_in_meshes;
    const beech = "converted/summer/beech.glb";
    const mixed = if (assets) |root| have(b, root, beech) else false;
    const meshes = b.allocator.alloc(bagel.MeshSource, base.len + 2 + @as(usize, @intFromBool(mixed))) catch @panic("OOM");
    @memcpy(meshes[0..base.len], base);
    meshes[base.len] = .{ .name = "fern", .source = generated.path(b, "shrub.gltf") };
    meshes[base.len + 1] = .{ .name = "stump", .source = generated.path(b, "rock.gltf") };
    if (assets) |root| {
        if (mixed) meshes[base.len + 2] = .{ .name = "beech", .source = need(b, root, beech), .wood_error = 3, .foliage_error = 2, .max_texture_size = 2048 };
        const fern = "polyhaven/models/fern_02/fern_02_2k.gltf";
        const alpha = "polyhaven/models/fern_02/textures/fern_02_alpha_2k.png";
        if (have(b, root, fern) and have(b, root, alpha)) meshes[base.len] = .{
            .name = "fern",
            .source = need(b, root, fern),
            .node = "fern_02_a",
            .alpha_masks = b.allocator.dupe(bagel.MeshSource.AlphaMask, &.{.{ .material = "fern_02", .image = need(b, root, alpha) }}) catch @panic("OOM"),
        };
        const stump = "fab/mossy_tree_stump_qdyf7_gltf_high/Mossy_Tree_Stump_qdyf7_High.gltf";
        if (have(b, root, stump)) meshes[base.len + 1] = .{ .name = "stump", .source = need(b, root, stump), .triangle_budget = 30000, .max_texture_size = 2048 };
    }
    // Baked here, since the world bake reads the trees' and shrubs' voxel forms for the canopy.
    const blobs = bagel.bakeMeshes(b, meshes);
    const world = worldBake(b, tests, blobs.desktop);
    const desktop_world = world.generate(b, world.size)[1];
    // The browser holds its whole world in memory.
    var browser = world;
    browser.trees = null;
    const web_world = browser.generate(b, 2048)[1];
    // Milestone 13's check 2 over both worlds' stream and heights.
    const water_check = b.addRunArtifact(world.water_check);
    water_check.addDirectoryArg(desktop_world);
    water_check.addDirectoryArg(web_world);
    tests.dependOn(&water_check.step);
    bagel.addGame(b, .{
        .name = "forest",
        .root = b.path("src/game.zig"),
        .meshes = meshes,
        .baked = blobs,
        .ground = if (assets) |root| localGround(b, root, ground_images) else standInGround(b, ground_images),
        .world = desktop_world,
        .web_world = web_world,
    });
}

/// The meshes of `-Dassets`: downloads from a folder on this machine in place of the stand-ins, under the same
/// names, so the game is the same. For each kind the best the folder holds, said in the build output: a tree or
/// shrub converted by tools/convert_trees.sh (`converted/<kind>.glb`; the build never runs Blender), else the Poly
/// Haven model; a Megascans boulder, else Poly Haven's. The bake reads them into the build cache; nothing of them
/// enters the repo. Every file is looked for first, so a missing or wrong folder stops the build saying what it
/// expected under the folder.
fn localMeshes(b: *std.Build, root: []const u8, generated: std.Build.LazyPath) []const bagel.MeshSource {
    const mask = bagel.MeshSource.AlphaMask;
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    const kinds = [_]struct { name: []const u8, converted: []const u8 }{
        .{ .name = "tree", .converted = if (have(b, root, "converted/summer/oak.glb")) "converted/summer/oak.glb" else "converted/broadleaf.glb" },
        .{ .name = "conifer", .converted = "converted/conifer.glb" },
        .{ .name = "shrub", .converted = "converted/shrub.glb" },
    };
    for (kinds) |k| {
        if (have(b, root, k.converted)) {
            std.debug.print("-Dassets: {s} from {s}\n", .{ k.name, k.converted });
            // Give subpixel twigs a larger error than leaves: a scanned oak's twigs are under a pixel across and several long from 30 m
            // out, so at 1 they were three quarters of a forest view's triangles, 26 for each pixel they won.
            meshes.append(b.allocator, .{ .name = k.name, .source = need(b, root, k.converted), .wood_error = 3, .foliage_error = 2, .max_texture_size = 2048 }) catch @panic("OOM");
            continue;
        }
        std.debug.print("-Dassets: no {s} (made by tools/convert_trees.sh), so the {s} is as before\n", .{ k.converted, k.name });
        meshes.append(b.allocator, if (std.mem.eql(u8, k.name, "tree")) tree: {
            // The generated broadleaf with bark_brown_02's colour as its bark: its glTF reads bark.png from beside it.
            // The Poly Haven broadleaf trees are a third of the height a forest needs.
            const dir = b.addWriteFiles();
            for ([_][]const u8{ "tree.gltf", "tree.bin", "leaf.png" }) |f| _ = dir.addCopyFile(generated.path(b, f), f);
            _ = dir.addCopyFile(need(b, root, "polyhaven/textures/bark_brown_02/bark_brown_02_diff_2k.png"), "bark.png");
            break :tree .{ .name = k.name, .source = dir.getDirectory().path(b, "tree.gltf") };
        } else if (std.mem.eql(u8, k.name, "conifer"))
            // Variant a, 19 m; c cannot bake (its trunk has no texture coordinates). 4.2 million triangles are
            // simplified to 1 million, keeping 76% of the leaf area; 2 million keep 91% at 1.8 times the size and
            // look the same from 30 m out.
            .{
                .name = k.name,
                .source = need(b, root, "polyhaven/models/fir_tree_01/fir_tree_01_2k.gltf"),
                .node = "fir_tree_01_a_LOD0",
                .alpha_masks = b.allocator.dupe(mask, &.{.{ .material = "fir_tree_01_twig", .image = need(b, root, "polyhaven/models/fir_tree_01/textures/fir_tree_01_twig_alpha_2k.png") }}) catch @panic("OOM"),
                .triangle_budget = 1_000_000,
            }
        else
            .{
                .name = k.name,
                .source = need(b, root, "polyhaven/models/shrub_02/shrub_02_2k.gltf"),
                .node = "shrub_02_a",
                .alpha_masks = b.allocator.dupe(mask, &.{.{ .material = "shrub_02", .image = need(b, root, "polyhaven/models/shrub_02/textures/shrub_02_alpha_2k.png") }}) catch @panic("OOM"),
            }) catch @panic("OOM");
    }
    // About 2 m across and 1.3 m high, like the stand-in; its 4096 textures are kept.
    const boulder = "fab/mossy_forest_boulder_wfstcdnaw_gltf_high/Mossy_Forest_Boulder_wfstcdnaw_High.gltf";
    if (have(b, root, boulder)) {
        std.debug.print("-Dassets: rock from {s}\n", .{boulder});
        meshes.append(b.allocator, .{ .name = "rock", .source = need(b, root, boulder) }) catch @panic("OOM");
    } else {
        std.debug.print("-Dassets: no {s}, so the rock is as before\n", .{boulder});
        meshes.append(b.allocator, .{ .name = "rock", .source = need(b, root, "polyhaven/models/rock_moss_set_02/rock_moss_set_02_2k.gltf"), .node = "rock_moss_set_02_rock10" }) catch @panic("OOM");
    }
    return meshes.items;
}

/// The stand-in ground sets, one per layer of tools/ground.zig, under the names src/game.zig gives the layers.
fn standInGround(b: *std.Build, images: std.Build.LazyPath) []const bagel.GroundSource {
    const sets = b.allocator.alloc(bagel.GroundSource, stand_in_ground.layers.len) catch @panic("OOM");
    for (sets, stand_in_ground.layers) |*set, l| set.* = .{
        .name = l.name,
        .size = l.metres,
        .base_color = images.path(b, b.fmt("{s}_color.png", .{l.name})),
        .normal = images.path(b, b.fmt("{s}_normal.png", .{l.name})),
        .roughness = images.path(b, b.fmt("{s}_roughness.png", .{l.name})),
        .height = images.path(b, b.fmt("{s}_height.png", .{l.name})),
        // Their own mean already; this is what -Dassets scales its surfaces to.
        .mean = l.mean,
    };
    return sets;
}

/// The ground sets of `-Dassets`: Megascans surfaces, each as `fab/<folder>_4k/<Name>_4K_<map>.jpg`, under the
/// stand-ins' names, and the stand-in where the folder has no such surface. Their sizes are the scans' own; their
/// textures are baked at 2048, a texel a millimetre or so, and scaled to the stand-ins' mean colours, so the hills
/// keep their colours from afar.
fn localGround(b: *std.Build, root: []const u8, images: std.Build.LazyPath) []const bagel.GroundSource {
    const scans = [_]struct { name: []const u8, folder: []const u8, file: []const u8, size: f32 }{
        // Brown needles and roots over grey slabs: the floor under the trees.
        .{ .name = "litter", .folder = "rocky_forest_floor_vl0gbbwo", .file = "Rocky_Forest_Floor_vl0gbbwo", .size = 2.5 },
        // Grass, weeds and soil: the open ground.
        .{ .name = "meadow", .folder = "forest_floor_sfjmafua", .file = "Forest_Floor_sfjmafua", .size = 2 },
        .{ .name = "moss", .folder = "mossy_forest_floor_vfylbge", .file = "Mossy_Forest_Floor_vfylbge", .size = 1 },
        // Broken rock: crags and scree.
        .{ .name = "rock", .folder = "river_bank_rocks_tcnjehgs", .file = "River_Bank_Rocks_tcnjehgs", .size = 2 },
        // Rounded stones: the stream's bed and banks.
        .{ .name = "pebbles", .folder = "pebble_ground_uk1medslw", .file = "Pebble_Ground_uk1medslw", .size = 2 },
    };
    const sets = b.allocator.dupe(bagel.GroundSource, standInGround(b, images)) catch @panic("OOM");
    for (sets, scans) |*set, s| {
        if (!have(b, root, b.fmt("fab/{s}_4k/{s}_4K_BaseColor.jpg", .{ s.folder, s.file }))) {
            std.debug.print("-Dassets: no fab/{s}_4k, so the {s} ground is as before\n", .{ s.folder, s.name });
            continue;
        }
        const file = struct {
            fn f(bb: *std.Build, r: []const u8, scan: @TypeOf(s), map: []const u8) std.Build.LazyPath {
                return need(bb, r, bb.fmt("fab/{s}_4k/{s}_4K_{s}.jpg", .{ scan.folder, scan.file, map }));
            }
        }.f;
        std.debug.print("-Dassets: ground {s} from fab/{s}_4k\n", .{ s.name, s.folder });
        set.* = .{
            .name = s.name,
            .size = s.size,
            .base_color = file(b, root, s, "BaseColor"),
            .normal = file(b, root, s, "Normal"),
            .roughness = file(b, root, s, "Roughness"),
            .height = file(b, root, s, "Displacement"),
            .max_texture_size = 2048,
            .mean = set.mean,
        };
    }
    return sets;
}

fn have(b: *std.Build, root: []const u8, file: []const u8) bool {
    std.Io.Dir.cwd().access(b.graph.io, b.pathJoin(&.{ root, file }), .{}) catch return false;
    return true;
}

/// `file` under the -Dassets folder, or the build stops naming what the folder must hold.
fn need(b: *std.Build, root: []const u8, file: []const u8) std.Build.LazyPath {
    if (!have(b, root, file)) {
        std.log.err(
            \\-Dassets: {s} has no {s}. Without converted trees the folder must hold Poly Haven's 2k glTF downloads of
            \\fir_tree_01, shrub_02 and rock_moss_set_02 as polyhaven/models/<name>/<name>_2k.gltf, with the separate alpha
            \\PNGs of the first two in their textures/ folders, and the 2k PNG texture set bark_brown_02 in polyhaven/textures/.
        , .{ root, file });
        std.process.exit(1);
    }
    return .{ .cwd_relative = b.pathJoin(&.{ root, file }) };
}

/// The world bake (tools/world), which writes its files with the engine's own writers. `zig build world`
/// generates a world into the build cache with `-Dworld-seed` and `-Dworld-size`, rerun only when the
/// tool or its options change; the game gets the 8 km world on desktop and the 2 km one in the browser,
/// both of that seed, with canopy maps from the voxel forms of `blobs`, the meshes' in `stand_in_meshes`'s order.
/// `zig build test` runs the tool's tests in Debug and ReleaseFast and `water_check` over the game's worlds, and
/// `zig build world-pictures -- <folder> [--seed N] [--size metres]` draws trial pictures.
fn worldBake(b: *std.Build, tests: *std.Build.Step, blobs: []const std.Build.LazyPath) WorldBake {
    const seed = b.option(u32, "world-seed", "Seed of the generated world (default 1)") orelse 1;
    const size = b.option(u32, "world-size", "Desktop world side in metres (default 8192)") orelse 8192;
    const format = bagel.worldFormatModule(b);
    const imports: []const std.Build.Module.Import = &.{ .{ .name = "world_format", .module = format }, .{ .name = "baked", .module = bagel.bakedFormatModule(b) } };
    const bake: WorldBake = .{ .size = size, .trees = b.option(u32, "trees", "Exact desktop tree count, subject to spacing"), .seed = seed, .blobs = blobs, .tool = b.addExecutable(.{ .name = "world", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/world/main.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .imports = imports,
    }) }), .water_check = b.addExecutable(.{ .name = "watercheck", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/world/watercheck.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .imports = imports,
    }) }) };
    b.step("world", "Generate the world").dependOn(&bake.generate(b, size)[0].step);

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
    size: u32,
    trees: ?u32,
    seed: u32,
    /// Empty while meshoptimizer is being fetched.
    blobs: []const std.Build.LazyPath,
    tool: *std.Build.Step.Compile,
    /// tools/world/watercheck.zig, run on world folders.
    water_check: *std.Build.Step.Compile,

    /// The world's kinds in its canopy, each with its mesh's index in `blobs`: not shrubs and rocks, which instances
    /// beyond the hand-over draw at under a pixel, so in the canopy would cover meadows as forest.
    const canopy_kinds = [_]struct { []const u8, usize }{ .{ "broadleaf", 0 }, .{ "conifer", 1 }, .{ "beech", 6 } };

    /// Generates a world `size` metres a side; returns the step and the folder.
    fn generate(w: WorldBake, b: *std.Build, size: u32) struct { *std.Build.Step.Run, std.Build.LazyPath } {
        const run = b.addRunArtifact(w.tool);
        const dir = run.addOutputDirectoryArg("world");
        run.addArgs(&.{ "--seed", b.fmt("{d}", .{w.seed}), "--size", b.fmt("{d}", .{size}) });
        if (w.trees) |trees| run.addArgs(&.{ "--trees", b.fmt("{d}", .{trees}) });
        for (canopy_kinds) |k| {
            if (k[1] >= w.blobs.len) continue;
            run.addArg("--voxels");
            run.addPrefixedFileArg(b.fmt("{s}=", .{k[0]}), w.blobs[k[1]]);
        }
        return .{ run, dir };
    }
};
