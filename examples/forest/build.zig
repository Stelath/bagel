const std = @import("std");
const bagel = @import("bagel");
const stand_in_ground = @import("tools/ground.zig");

pub fn build(b: *std.Build) void {
    const tests = b.step("test", "Run the world tool's and the stand-in grounds' tests");
    // The stand-in ground sets, generated on the build machine (tools/ground.zig).
    const ground = b.createModule(.{ .root_source_file = b.path("tools/ground.zig"), .target = b.graph.host, .optimize = .ReleaseFast });
    const ground_images = b.addRunArtifact(b.addExecutable(.{ .name = "ground", .root_module = ground })).addOutputDirectoryArg("ground");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{
        .name = "ground-test",
        .root_module = b.createModule(.{ .root_source_file = b.path("tools/ground.zig"), .target = b.graph.host, .optimize = .ReleaseFast }),
    })).step);
    // The tree first: the self-test draws the game's first mesh.
    const stand_in_meshes = [_]bagel.MeshSource{
        standIn(b, "tree", "plants/tree.zig", 1, null, 0.95),
        standIn(b, "conifer", "plants/conifer.zig", 1, 160_000, 2),
        standIn(b, "shrub", "plants/shrub.zig", 1, 25_000, 2),
        standIn(b, "rock", "../plants/plants/boulder.zig", 1, 25_000, 2),
    };
    const assets = b.option([]const u8, "assets", "A folder of downloaded models that replace the stand-in meshes (see README.md)");
    const reference = b.option(bool, "reference", "Build the 1 km² summer reference site with the local scans") orelse false;
    const base = if (assets) |root| localMeshes(b, root, &stand_in_meshes, reference) else &stand_in_meshes;
    const beech = if (reference) foliagePath(b, assets orelse @panic("-Dreference requires -Dassets"), "beech") else "converted/summer/beech.glb";
    const mixed = if (assets) |root| have(b, root, beech) else false;
    if (reference and !mixed) @panic("-Dreference requires -Dassets and the summer and reference conversions. See README.md.");
    const extra = [_]struct { id: []const u8, node: []const u8, budget: u32 }{
        .{ .id = "dandelion_01", .node = "dandelion_01_a_LOD0", .budget = 2000 },
        .{ .id = "shrub_02", .node = "shrub_02_b", .budget = 5400 },
    };
    // Broad-leaved low plants, grown by tools/grow_undergrowth.py.
    const undergrowth = [_][]const u8{ "burdock", "thicket", "strapleaf", "mugwort", "cushion", "elder" };
    // The meadow's flowers and seed heads, modelled by tools/meadow_plants.py.
    const meadow = [_][]const u8{ "meadow_foxtail", "meadow_bloom", "meadow_lily", "meadow_buttercup", "meadow_panicle" };
    const count = base.len + 2 + @as(usize, if (assets == null) 8 else @intFromBool(mixed)) + @as(usize, if (reference) 24 else 0);
    const all = b.allocator.alloc(bagel.MeshSource, count + extra.len + undergrowth.len + 1 + meadow.len) catch @panic("OOM");
    var meshes = all[0..count];
    @memcpy(meshes[0..base.len], base);
    // Its needles are two texels thick at this size.
    if (assets == null) meshes[1].max_texture_size = 1024;
    meshes[base.len] = standIn(b, "fern", "../plants/plants/fern.zig", 1, 25_000, 2);
    meshes[base.len + 1] = stand_in_meshes[3];
    meshes[base.len + 1].name = "stump";
    if (assets == null) for ([_][]const u8{ "tall_tree", "tall_tree_light", "tall_tree_dark" }, base.len + 2.., 1..) |name, i, seed| {
        meshes[i] = standIn(b, name, b.fmt("plants/{s}.zig", .{name}), seed, null, 0.95);
    };
    if (assets == null) for ([_][]const u8{ "tree_2", "tree_3", "tree_4" }, [_][]const u8{ "young_tree", "oak", "tree" }, base.len + 5.., 2..) |name, recipe, i, seed| {
        meshes[i] = standIn(b, name, b.fmt("plants/{s}.zig", .{recipe}), seed, null, 0.95);
    };
    // What lies on the wood's floor.
    if (assets == null) for ([_][]const u8{ "litter", "sticks" }, base.len + 8..) |name, i| {
        meshes[i] = standIn(b, name, b.fmt("../plants/plants/{s}.zig", .{name}), 1, null, 2);
        // At the usual 16 a voxel would be ten sticks wide.
        meshes[i].voxel_side = 32;
    };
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
    if (reference) {
        const root = assets.?;
        const cobbles = need(b, root, "fab/stones_and_pebbles_pack_ukhkbediw_gltf_high/Stones_and_Pebbles_Pack_ukhkbediw_High.gltf");
        for ([_]u8{ 0, 3, 5 }, 22..) |node, index| meshes[index] = .{
            .name = b.fmt("stone_{d}", .{node}),
            .source = cobbles,
            .node = b.fmt("ukhkbediw_LOD0_TIER1_00{d}", .{node}),
            .triangle_budget = 256,
            .max_texture_size = 1024,
        };
        meshes[0].foliage_error = 1.25;
        meshes[6].foliage_error = 1.25;
        const detail = [_]struct { id: []const u8, node: ?[]const u8, triangles: u32 }{
            .{ .id = "dry_branches_medium_01", .node = "dry_branches_medium_01_b", .triangles = 1800 },
            .{ .id = "root_cluster_02", .node = "root_cluster_02_d", .triangles = 2400 },
            .{ .id = "rock_face_02", .node = null, .triangles = 4600 },
            .{ .id = "tree_stump_01", .node = null, .triangles = 11000 },
            .{ .id = "dead_tree_trunk_02", .node = null, .triangles = 16000 },
            .{ .id = "coastal_cliff_04", .node = null, .triangles = 45000 },
            .{ .id = "rock_moss_set_02", .node = "rock_moss_set_02_rock08", .triangles = 1900 },
            .{ .id = "bark_debris_01", .node = "bark_debris_01_b", .triangles = 360 },
        };
        for (detail, 14..) |model, i| meshes[i] = .{
            .name = model.id,
            .node = model.node,
            .source = need(b, root, b.fmt("polyhaven/models/{s}/{s}_2k.gltf", .{ model.id, model.id })),
            .triangle_budget = model.triangles,
            .max_texture_size = if (model.node == null) 2048 else 1024,
        };
        meshes[7] = .{ .name = "birch", .source = need(b, root, foliagePath(b, root, "birch")), .wood_error = 1.6, .foliage_error = 1.15, .max_texture_size = 2048 };
        meshes[8] = .{ .name = "pasture_oak", .source = need(b, root, foliagePath(b, root, "pasture_oak")), .wood_error = 1.35, .foliage_error = 1.1, .max_texture_size = 2048 };
        const plants = [_]struct { []const u8, []const u8 }{
            .{ "celandine_01", "celandine_01_a_LOD0" },
            .{ "nettle_plant", "nettle_plant_medium_a_LOD0" },
        };
        for (plants, 9..) |plant, i| {
            const id = plant[0];
            const path = b.fmt("polyhaven/models/{s}/", .{id});
            const alpha = need(b, root, b.fmt("{s}textures/{s}_alpha_2k.png", .{ path, id }));
            meshes[i] = .{ .name = id, .node = plant[1], .source = need(b, root, b.fmt("{s}{s}_2k.gltf", .{ path, id })), .alpha_masks = b.allocator.dupe(bagel.MeshSource.AlphaMask, &.{.{ .material = id, .image = alpha }}) catch @panic("OOM"), .max_texture_size = 1024 };
        }
        for (extra) |plant| {
            const model = b.fmt("polyhaven/models/{s}/{s}_2k.gltf", .{ plant.id, plant.id });
            const alpha = b.fmt("polyhaven/models/{s}/textures/{s}_alpha_2k.png", .{ plant.id, plant.id });
            if (!have(b, root, model) or !have(b, root, alpha)) continue;
            all[meshes.len] = .{
                .name = plant.id,
                .source = need(b, root, model),
                .node = plant.node,
                .alpha_masks = b.allocator.dupe(bagel.MeshSource.AlphaMask, &.{.{ .material = plant.id, .image = need(b, root, alpha) }}) catch @panic("OOM"),
                .triangle_budget = plant.budget,
                .max_texture_size = 1024,
            };
            meshes = all[0 .. meshes.len + 1];
        }
        all[meshes.len] = .{ .name = "gully_stone", .source = need(b, root, "polyhaven/models/rock_moss_set_02/rock_moss_set_02_2k.gltf"), .node = "rock_moss_set_02_rock11", .triangle_budget = 1500, .max_texture_size = 1024 };
        meshes = all[0 .. meshes.len + 1];
        for (undergrowth) |name| {
            const file = b.fmt("converted/undergrowth/{s}.glb", .{name});
            if (!have(b, root, file)) std.debug.panic("-Dreference: {s} has no {s}. tools/convert_reference.sh grows it with tools/grow_undergrowth.py.", .{ root, file });
            all[meshes.len] = .{ .name = name, .source = need(b, root, file), .foliage_error = 2 };
            meshes = all[0 .. meshes.len + 1];
        }
        for (meadow) |name| {
            const file = b.fmt("converted/{s}.glb", .{name});
            if (!have(b, root, file)) std.debug.panic("-Dreference: {s} has no {s}. tools/convert_reference.sh makes it with tools/meadow_plants.py.", .{ root, file });
            all[meshes.len] = .{ .name = name, .source = need(b, root, file), .foliage_error = 1 };
            meshes = all[0 .. meshes.len + 1];
        }
        const sorrel = "polyhaven/models/shrub_sorrel_01/";
        meshes[25] = .{
            .name = "sorrel",
            .source = need(b, root, sorrel ++ "shrub_sorrel_01_2k.gltf"),
            .alpha_masks = b.allocator.dupe(bagel.MeshSource.AlphaMask, &.{.{ .material = "shrub_sorrel_01", .image = need(b, root, sorrel ++ "textures/shrub_sorrel_01_alpha_2k.png") }}) catch @panic("OOM"),
            .max_texture_size = 1024,
        };
        meshes[11] = .{ .name = "field_beech", .source = need(b, root, foliagePath(b, root, "field_beech")), .wood_error = 2, .foliage_error = 1.25, .max_texture_size = 2048 };
        for ([_][]const u8{ "alder", "dome_tree", "layered_tree", "airy_tree", "bush_tree" }, 26..) |name, i| {
            const made = b.fmt("converted/foliage/{s}.glb", .{name});
            // The script grows the others from nothing, but the alder needs a scan: without it the field beech stands in.
            const found = have(b, root, made);
            if (!found and i != 26) std.debug.panic("-Dreference: {s} has no {s}. tools/convert_reference.sh makes it.", .{ root, made });
            meshes[i] = .{ .name = name, .source = need(b, root, if (found) made else foliagePath(b, root, "field_beech")), .wood_error = 2, .foliage_error = 1.25, .max_texture_size = 2048 };
        }
        meshes[12] = .{ .name = "log", .source = need(b, root, "fab/mossy_tree_log_rdkeg_gltf_high/Mossy_Tree_Log_rdkeg_High.gltf"), .max_texture_size = 2048, .triangle_budget = 60000 };
        meshes[13] = .{ .name = "outcrop", .source = need(b, root, "fab/mossy_rock_formation_plfhy_gltf_high/Mossy_Rock_Formation_plFhY_High.gltf"), .max_texture_size = 2048, .triangle_budget = 85000 };
    }
    // Baked here, since the world bake reads the trees' and shrubs' voxel forms for the canopy.
    const blobs = bagel.bakeMeshes(b, meshes);
    const world = worldBake(b, tests, blobs.desktop, reference, assets == null);
    const desktop_world = world.generate(b, world.size)[1];
    // The browser holds its whole world in memory.
    var browser = world;
    browser.trees = null;
    browser.reference = false;
    const web_world = browser.generate(b, 2048)[1];
    // Milestone 13's check 2 over both worlds' stream and heights.
    const water_check = b.addRunArtifact(world.water_check);
    water_check.addDirectoryArg(desktop_world);
    water_check.addDirectoryArg(web_world);
    tests.dependOn(&water_check.step);
    const upscalers = b.option(bool, "upscalers", "DLSS, FSR and MetalFX in place of the engine's anti-aliasing, where they run (see README.md)") orelse false;
    const frames = b.option(bool, "frames", "DLSS Frame Generation or MetalFX's interpolation: a picture between every two drawn ones, where one runs") orelse false;
    bagel.addGame(b, .{
        .name = "forest",
        .root = b.path("src/game.zig"),
        .meshes = meshes,
        .baked = blobs,
        .ground = if (assets) |root| localGround(b, root, ground_images, reference) else standInGround(b, ground_images),
        .world = desktop_world,
        .web_world = web_world,
        .use = std.mem.concat(b.allocator, bagel.Package, &.{
            if (upscalers) &.{ @import("dlss").upscaler, @import("fsr").upscaler, @import("metalfx").upscaler } else &.{},
            if (frames) &.{ @import("dlss").frames, @import("fsr").frames, @import("metalfx").frames } else &.{},
        }) catch @panic("OOM"),
        .clashes = .{ .rebuild = .first, .between = .first },
    });
}

/// A plant from code. Far off a leaf stands for others and grows until it is twice `foliage_error` pixels wide: at 2 one could
/// count the leaves of a crown from any distance. Under 1 is for trees of small leaves on boughs placed many times, which also
/// get voxels as small as their leaves and an image that holds up beside one's face.
/// shortcut: such a tree is 32 to 52 MB, and the browser gets the same; give it its own numbers once it is measured.
fn standIn(b: *std.Build, name: []const u8, recipe: []const u8, seed: u64, triangles: ?u32, foliage_error: f32) bagel.MeshSource {
    var mesh = bagel.makePlant(b, name, b.path(recipe), .{ .seed = seed });
    mesh.foliage_error = foliage_error;
    mesh.wood_error = 3;
    mesh.max_texture_size = if (foliage_error < 1) 1024 else 512;
    mesh.triangle_budget = triangles;
    if (foliage_error < 1) mesh.voxel_side = 128;
    return mesh;
}

/// The meshes of `-Dassets`: downloads from a folder on this machine in place of the stand-ins, under the same
/// names, so the game is the same. For each kind the best the folder holds, said in the build output: a tree or
/// shrub converted by tools/convert_trees.sh (`converted/<kind>.glb`; the build never runs Blender), else the Poly
/// Haven model; a Megascans boulder, else Poly Haven's. The bake reads them into the build cache; nothing of them
/// enters the repo. Every file is looked for first, so a missing or wrong folder stops the build saying what it
/// expected under the folder.
fn localMeshes(b: *std.Build, root: []const u8, stand_ins: []const bagel.MeshSource, reference: bool) []const bagel.MeshSource {
    const mask = bagel.MeshSource.AlphaMask;
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    const kinds = [_]struct { name: []const u8, converted: []const u8 }{
        .{ .name = "tree", .converted = if (reference) foliagePath(b, root, "oak") else if (have(b, root, "converted/summer/oak.glb")) "converted/summer/oak.glb" else "converted/broadleaf.glb" },
        .{ .name = "conifer", .converted = "converted/conifer.glb" },
        .{ .name = "shrub", .converted = if (reference) foliagePath(b, root, "shrub") else "converted/shrub.glb" },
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
            // The stand-in with a scan's bark: the Poly Haven broadleaf trees are a third of the height a forest needs.
            const bark = b.addWriteFiles();
            inline for (.{ "color", "normal", "roughness" }, .{ "diff", "nor_gl", "arm" }) |as, map|
                _ = bark.addCopyFile(need(b, root, "polyhaven/textures/bark_brown_02/bark_brown_02_" ++ map ++ "_2k.png"), as ++ ".png");
            var tree = stand_ins[0];
            tree.materials = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{.{ .material = "bark", .textures = .{ .folder = bark.getDirectory() } }}) catch @panic("OOM");
            tree.max_texture_size = 2048;
            break :tree tree;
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
    // The floor under the trees is a material of its own: leaves on leaves, not a pattern of blots.
    sets[0] = bagel.makeMaterial(b, b.path("../materials/materials/litter_floor.zig"), 2048).ground(b, "litter");
    sets[0].mean = stand_in_ground.layers[0].mean;
    return sets;
}

/// The ground sets of `-Dassets`: Megascans surfaces, each as `fab/<folder>_4k/<Name>_4K_<map>.jpg`, under the
/// stand-ins' names, and the stand-in where the folder has no such surface. Their sizes are the scans' own; their
/// textures are baked at 2048, a texel a millimetre or so, and scaled to the stand-ins' mean colours, so the hills
/// keep their colours from afar.
fn localGround(b: *std.Build, root: []const u8, images: std.Build.LazyPath, reference: bool) []const bagel.GroundSource {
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
    for (sets, scans, 0..) |*set, s, i| {
        if (reference and i < 2) continue;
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
            .size = if (reference and std.mem.eql(u8, s.name, "pebbles")) 1.12 else s.size,
            .base_color = file(b, root, s, "BaseColor"),
            .normal = file(b, root, s, "Normal"),
            .roughness = file(b, root, s, "Roughness"),
            .height = file(b, root, s, "Displacement"),
            .max_texture_size = 2048,
            .mean = if (reference and std.mem.eql(u8, s.name, "rock")) .{ 0.122, 0.110, 0.094 } else set.mean,
        };
    }
    if (reference) {
        const materials = [_]struct { id: []const u8, mean: [3]f32 }{
            .{ .id = "forest_leaves_03", .mean = .{ 0.085, 0.059, 0.032 } },
            // The ground under the blades, as dark as the self-shadowed sward over it, so gaps and the far meadow match.
            .{ .id = "leafy_grass", .mean = .{ 0.056, 0.110, 0.0085 } },
        };
        for (materials, sets[0..materials.len]) |material, *set| {
            const stem = b.fmt("polyhaven/textures/{s}/{s}", .{ material.id, material.id });
            set.* = .{
                .name = set.name,
                .size = if (std.mem.eql(u8, set.name, "litter")) 2.8 else 2,
                .mean = material.mean,
                .base_color = need(b, root, b.fmt("{s}_diff_2k.jpg", .{stem})),
                .normal = need(b, root, b.fmt("{s}_nor_gl_2k.jpg", .{stem})),
                .roughness = need(b, root, b.fmt("{s}_rough_2k.jpg", .{stem})),
                .height = need(b, root, b.fmt("{s}_disp_2k.jpg", .{stem})),
            };
        }
    }
    return sets;
}

// Keep manually installed scans first. dl3d stores models and textures by provider and ID.
fn findAsset(b: *std.Build, root: []const u8, file: []const u8) ?[]const u8 {
    const direct = b.pathJoin(&.{ root, file });
    const cwd = std.Io.Dir.cwd();
    cwd.access(b.graph.io, direct, .{}) catch {
        var it = std.mem.splitScalar(u8, file, '/');
        const provider = it.next() orelse return null;
        if (std.mem.eql(u8, provider, "polyhaven")) {
            _ = it.next() orelse return null;
        } else if (!std.mem.eql(u8, provider, "fab")) return null;
        const id = it.next() orelse return null;
        const cached = b.pathJoin(&.{ root, "dl3d", "sources", provider, id, "files", it.rest() });
        cwd.access(b.graph.io, cached, .{}) catch return null;
        return cached;
    };
    return direct;
}

// Prefer masked crowns while allowing earlier local conversions to keep working.
fn foliagePath(b: *std.Build, root: []const u8, comptime species: []const u8) []const u8 {
    const file = "converted/foliage/" ++ species ++ ".glb";
    if (have(b, root, file)) return file;
    return if (std.mem.eql(u8, species, "shrub")) "converted/shrub.glb" else "converted/reference/" ++ species ++ ".glb";
}

fn have(b: *std.Build, root: []const u8, file: []const u8) bool {
    return findAsset(b, root, file) != null;
}

/// `file` under the -Dassets folder, or the build stops naming what the folder must hold.
fn need(b: *std.Build, root: []const u8, file: []const u8) std.Build.LazyPath {
    const path = findAsset(b, root, file) orelse {
        std.log.err(
            \\-Dassets: {s} has no {s}. Without converted trees the folder must hold Poly Haven's 2k glTF downloads of
            \\fir_tree_01, shrub_02 and rock_moss_set_02 as polyhaven/models/<name>/<name>_2k.gltf, with the separate alpha
            \\PNGs of the first two in their textures/ folders, and the 2k PNG texture set bark_brown_02 in polyhaven/textures/.
        , .{ root, file });
        std.process.exit(1);
    };
    return .{ .cwd_relative = path };
}

/// The world bake (tools/world), which writes its files with the engine's own writers. `zig build world`
/// generates a world into the build cache with `-Dworld-seed` and `-Dworld-size`, rerun only when the
/// tool or its options change; the game gets the 8 km world on desktop and the 2 km one in the browser,
/// both of that seed, with canopy maps from the voxel forms of `blobs`, the meshes' in `stand_in_meshes`'s order.
/// `zig build test` runs the tool's tests in Debug and ReleaseFast and `water_check` over the game's worlds, and
/// `zig build world-pictures -- <folder> [--seed N] [--size metres]` draws trial pictures.
fn worldBake(b: *std.Build, tests: *std.Build.Step, blobs: []const std.Build.LazyPath, reference: bool, stand_ins: bool) WorldBake {
    const seed = b.option(u32, "world-seed", "Seed of the generated world (default 1)") orelse 1;
    const size = b.option(u32, "world-size", "Desktop world side in metres (default 8192)") orelse 8192;
    const format = bagel.worldFormatModule(b);
    const imports: []const std.Build.Module.Import = &.{ .{ .name = "world_format", .module = format }, .{ .name = "baked", .module = bagel.bakedFormatModule(b) } };
    const bake: WorldBake = .{ .reference = reference, .stand_ins = stand_ins, .size = size, .trees = b.option(u32, "trees", "Exact desktop tree count, subject to spacing"), .seed = seed, .blobs = blobs, .tool = b.addExecutable(.{ .name = "world", .root_module = b.createModule(.{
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
    reference: bool,
    stand_ins: bool,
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
    const Canopy = struct { []const u8, usize };
    const canopy_kinds = [_]Canopy{ .{ "broadleaf", 0 }, .{ "conifer", 1 }, .{ "beech", 6 }, .{ "birch", 7 }, .{ "pasture_oak", 8 }, .{ "field_beech", 11 }, .{ "alder", 26 }, .{ "dome_tree", 27 }, .{ "layered_tree", 28 }, .{ "airy_tree", 29 }, .{ "bush_tree", 30 } };
    const stand_in_canopy_kinds = [_]Canopy{ .{ "broadleaf", 0 }, .{ "conifer", 1 }, .{ "tall_tree", 6 }, .{ "tall_tree_light", 7 }, .{ "tall_tree_dark", 8 }, .{ "broadleaf_2", 9 }, .{ "broadleaf_3", 10 }, .{ "broadleaf_4", 11 } };

    /// Generates a world `size` metres a side; returns the step and the folder.
    fn generate(w: WorldBake, b: *std.Build, size: u32) struct { *std.Build.Step.Run, std.Build.LazyPath } {
        const run = b.addRunArtifact(w.tool);
        const dir = run.addOutputDirectoryArg("world");
        run.addArgs(&.{ "--seed", b.fmt("{d}", .{w.seed}), "--size", b.fmt("{d}", .{size}) });
        if (w.reference) run.addArgs(&.{ "--reference", "1" });
        if (w.trees) |trees| run.addArgs(&.{ "--trees", b.fmt("{d}", .{trees}) });
        for (if (w.stand_ins) &stand_in_canopy_kinds else @as([]const Canopy, &canopy_kinds)) |k| {
            if (k[1] >= w.blobs.len) continue;
            run.addArg("--voxels");
            run.addPrefixedFileArg(b.fmt("{s}=", .{k[0]}), w.blobs[k[1]]);
        }
        return .{ run, dir };
    }
};
