const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const assets = b.option([]const u8, "assets", "A folder of models (see README.md); a shot without its own is blocked out in plain shapes");
    const written = b.addWriteFiles();
    // What shines by itself: a colour each, as boxes and as rods.
    const cube = written.add("cube.obj", box(0.5));
    const rod = written.add("rod.obj", box(0.03));
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    for (0..4) |i| {
        meshes.append(b.allocator, .{ .name = b.fmt("glow_box_{d}", .{i}), .source = cube }) catch @panic("OOM");
        meshes.append(b.allocator, .{ .name = b.fmt("glow_rod_{d}", .{i}), .source = rod }) catch @panic("OOM");
    }

    // The wood of the dog's trail: its ground, and what grows on it by the recipes of examples/plants.
    const soils = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{
        .{ .material = "floor", .textures = bagel.makeMaterial(b, b.path("../materials/materials/needle_floor.zig"), 2048) },
        .{ .material = "path", .textures = bagel.makeMaterial(b, b.path("../materials/materials/trodden_path.zig"), 2048) },
    }) catch @panic("OOM");
    for (0..@import("src/trail.zig").stretches + 1) |i| {
        var floor = bagel.makePlant(b, b.fmt("trail_floor_{d}", .{i}), b.path("src/trail_floor.zig"), .{ .age = @floatFromInt(i) });
        floor.materials = if (i == 0) soils[0..1] else soils;
        meshes.append(b.allocator, floor) catch @panic("OOM");
    }
    for (wood) |w| {
        meshes.append(b.allocator, bagel.makePlantWith(b, w[0], b.path(b.fmt("../plants/plants/{s}.zig", .{w[1]})), w[2], &.{
            .{ "spruce_bark", b.path("../materials/materials/spruce_bark.zig") },
            .{ "rotten_wood", b.path("../materials/materials/rotten_wood.zig") },
        })) catch @panic("OOM");
        // assets/laden.py lays the snow on this one.
        if (std.mem.eql(u8, w[0], "spruce_laden")) b.step("laden", "Write the bent spruces' glTF into PREFIX/laden").dependOn(&b.addInstallDirectory(.{ .source_dir = meshes.items[meshes.items.len - 1].source.dirname(), .install_dir = .prefix, .install_subdir = "laden" }).step);
    }

    // Every model the scripts in assets/ have made, by its file's name.
    if (assets) |root| {
        const folder = b.pathJoin(&.{ root, "made" });
        b.dependOnDirectoryContents(.{ .cwd_relative = folder });
        const io = b.graph.io;
        const soil = ours(b, "materials", &.{ "lot_earth", "lot_earth_loose" }, 4096);
        if (std.Io.Dir.cwd().openDir(io, folder, .{ .iterate = true })) |dir| {
            var files = dir.iterate();
            while (files.next(io) catch null) |file| if (std.mem.endsWith(u8, file.name, ".glb")) {
                var mesh: bagel.MeshSource = .{ .name = b.dupe(file.name[0 .. file.name.len - 4]), .source = .{ .cwd_relative = b.pathJoin(&.{ folder, file.name }) } };
                for (of_ours) |made| if (std.mem.eql(u8, mesh.name, made[0])) {
                    mesh.materials = ours(b, "../materials/materials", made[1], if (std.mem.eql(u8, mesh.name, "crack")) 4096 else 2048);
                };
                if (std.mem.eql(u8, mesh.name, "spruce_snow")) mesh.materials = ours(b, "../materials/materials", &.{"settled_snow"}, 4096);
                if (std.mem.eql(u8, mesh.name, "ramps")) {
                    mesh.materials = ours(b, "materials", &.{ "ramp_mat", "ramp_mat_raised" }, 4096);
                    // Strands of the mat that are simplified show as dark specks long before the outline does.
                    mesh.wood_error = 0.25;
                }
                for ([_][]const u8{ "lot", "heap", "horizon" }) |name| if (std.mem.eql(u8, mesh.name, name)) {
                    mesh.materials = soil;
                };
                if (std.mem.eql(u8, mesh.name, "night_moto_steer")) continue; // tools/bike.zig makes it
                if (std.mem.eql(u8, mesh.name, "cockpit_deck")) mesh.materials = ours(b, "../materials/materials", &.{"cloud_deck"}, 4096);
                meshes.append(b.allocator, mesh) catch @panic("OOM");
            };
        } else |_| std.debug.print("-Dassets: no {s}, so every shot is plain shapes\n", .{folder});
        for (scans) |scan| {
            const from = b.pathJoin(&.{ root, "polyhaven", scan.folder });
            std.Io.Dir.cwd().access(io, b.pathJoin(&.{ from, scan.file }), .{}) catch continue;
            var mesh: bagel.MeshSource = .{ .name = scan.name, .source = .{ .cwd_relative = b.pathJoin(&.{ from, scan.file }) }, .node = scan.node, .triangle_budget = scan.budget };
            const image: std.Build.LazyPath = .{ .cwd_relative = b.fmt("{s}/textures/{s}_alpha_2k.png", .{ from, scan.mask orelse scan.leaves }) };
            const masks = b.allocator.dupe(@typeInfo(@TypeOf(mesh.alpha_masks)).pointer.child, &.{ .{ .material = scan.leaves, .image = image }, .{ .material = scan.twigs, .image = image } }) catch @panic("OOM");
            mesh.alpha_masks = masks[0 .. @as(usize, @intFromBool(scan.leaves.len > 0)) + @intFromBool(scan.twigs.len > 0)];
            meshes.append(b.allocator, mesh) catch @panic("OOM");
        }
        for ([_][3][]const u8{ .{ "turf", "turf_other", "plants/turf.zig" }, .{ "turf_rusty", "turf_rusty_other", "plants/turf_rusty.zig" }, .{ "birch_shoot", "birch_shoot_other", "plants/birch_shoot.zig" }, .{ "saxifrage", "saxifrage_other", grown ++ "saxifrage.zig" }, .{ "fern", "fern_other", grown ++ "fern.zig" }, .{ "grass", "grass_other", grown ++ "grass.zig" }, .{ "scrub_oak", "scrub_oak_other", grown ++ "scrub_oak.zig" }, .{ "oak", "oak_other", grown ++ "oak.zig" }, .{ "boulder", "boulder_other", grown ++ "boulder.zig" } }) |two| for (two[0..2], 1..) |name, seed|
            meshes.append(b.allocator, bagel.makePlant(b, name, b.path(two[2]), .{ .seed = seed })) catch @panic("OOM");
        // The front of the motocross bike, from code: tools/bike.zig says what each piece is made of. Trees for the lot.
        const bike = b.addRunArtifact(b.addExecutable(.{ .name = "bike", .root_module = b.createModule(.{
            .root_source_file = b.path("tools/bike.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
            .imports = &.{.{ .name = "material", .module = bagel.materialModule(b) }},
        }) })).addOutputDirectoryArg("bike");
        meshes.append(b.allocator, .{ .name = "night_moto_steer", .source = bike.path(b, "bars.gltf"), .materials = ours(b, "materials", &.{ "moto_plastic", "moto_rubber", "moto_lcd", "dark_metal", "bare_metal", "old_brass" }, 1024) }) catch @panic("OOM");
        meshes.append(b.allocator, bagel.makePlant(b, "lot_tree", b.path("../plants/plants/oak_young.zig"), .{ .seed = 3 })) catch @panic("OOM");
        meshes.append(b.allocator, bagel.makePlant(b, "lot_scrub", b.path("../plants/plants/scrub_oak.zig"), .{ .seed = 4 })) catch @panic("OOM");
        std.mem.sort(bagel.MeshSource, meshes.items, {}, struct {
            fn less(_: void, x: bagel.MeshSource, y: bagel.MeshSource) bool {
                return std.mem.lessThan(u8, x.name, y.name);
            }
        }.less);
    }

    // The spacecraft, from code: tools/craft.zig says what each piece is made of.
    const craft = b.addRunArtifact(b.addExecutable(.{ .name = "craft", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/craft.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .imports = &.{.{ .name = "material", .module = bagel.materialModule(b) }},
    }) })).addOutputDirectoryArg("craft");
    // The module wears the first sixteen, the capsule all from the eleventh on.
    const looks = ours(b, "materials", &.{
        "grey_panel",   "warm_panel", "tank_skin",  "primer",     "scorched_band", "thermal_cloth", "foil",        "black_foil",  "dull_panel",  "rose_cloth",
        "white_panel",  "bare_metal", "dark_metal", "old_brass",  "soot",          "yellow_tape",   "satin_metal", "slate_panel", "mirror_tape", "dark_tape",
        "turned_metal", "dark_tiles", "blue_tiles", "navy_tiles", "grey_tiles",    "murky_tiles",   "teal_tiles",  "black_glass",
    }, 2048);
    for ([_][]const u8{ "module", "capsule", "arm", "socket", "globe" }, [_][]const bagel.MeshSource.MaterialUse{ looks[0..16], looks[10..], ours(b, "materials", &.{ "dull_panel", "white_panel", "red_paint", "thermal_cloth", "soot", "bare_metal" }, 2048), ours(b, "materials", &.{ "grey_panel", "bare_metal", "soot", "dark_metal", "dull_panel" }, 2048), ours(b, "materials", &.{"globe"}, 2048) }) |name, worn|
        meshes.append(b.allocator, .{ .name = name, .source = craft.path(b, b.fmt("{s}.gltf", .{name})), .materials = worn }) catch @panic("OOM");
    // Whoever tools/person makes; without its model he is one of `made/`.
    const model = b.option([]const u8, "model", "The folder with the head model's files, an absolute path (docs/people.md): the rider at the ramp, the man in the tube and the surfer are then ours");
    if (model) |from| {
        for ([_]bagel.MeshSource{
            someone(b, "rider", .{ .cwd_relative = from }, &on_the_ramp),
            someone(b, "tuber", .{ .cwd_relative = from }, &in_the_tube),
        }) |he| meshes.append(b.allocator, he) catch @panic("OOM");
        for ([_][]const u8{ "surfer", "surfer_arm" }) |name| {
            var part = bagel.makePerson(b, name, b.path(b.fmt("looks/{s}.zig", .{name})), .{ .cwd_relative = from }, 4096);
            part.materials = std.mem.concat(b.allocator, bagel.MeshSource.MaterialUse, &.{ part.materials, &.{.{ .material = "trousers", .textures = bagel.makeMaterial(b, b.path("../materials/materials/shell_cloth.zig"), 1024) }} }) catch @panic("OOM");
            meshes.append(b.allocator, part) catch @panic("OOM");
        }
    }

    const world = b.createModule(.{ .root_source_file = b.path("tools/world.zig"), .target = b.graph.host, .imports = &.{.{ .name = "world_format", .module = bagel.worldFormatModule(b) }} });
    const made = b.addRunArtifact(b.addExecutable(.{ .name = "world", .root_module = world })).addOutputDirectoryArg("world");
    const bed = bagel.makeMaterial(b, b.path("../squirrel/materials/humus.zig"), 256);
    const turns: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "turns.bin" }) } else written.add("none", "");
    const ground: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "made", "ground.bin" }) } else written.add("bare", "");
    const earth: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "made", "earth.bin" }) } else written.add("level", "");
    const heath: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "made", "heath.bin" }) } else written.add("unplanted", "");
    const garden: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "made", "garden.bin" }) } else written.add("bed", "");
    const fjord: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "made", "fjord.bin" }) } else written.add("roadless", "");
    const snow: bagel.Package = .{ .part = .surface, .name = "Snowy", .module = "snow", .file = b.path("snow.slang") };
    const crew: bagel.Package = .{ .part = .surface, .name = "Crew", .module = "crew", .file = b.path("crew.slang"), .spreads = true };
    bagel.addGame(b, .{
        .name = "trailer",
        .root = b.path("src/game.zig"),
        .use = if (model != null) &.{ snow, crew, bagel.varied, bagel.lamps, bagel.dust, bagel.haze, bagel.planet } else &.{ snow, bagel.varied, bagel.lamps, bagel.dust, bagel.haze, bagel.planet },
        .clashes = .{ .air = .stack, .surface = .last },
        .extras = .{ .wide_lens = true, .plumes = true },
        .meshes = meshes.items,
        .ground = &.{bed.ground(b, "bed")},
        .world = made,
        .data = &.{ .{ .name = "turns", .file = turns }, .{ .name = "ground", .file = ground }, .{ .name = "earth", .file = earth }, .{ .name = "fjord", .file = fjord }, .{ .name = "heath", .file = heath }, .{ .name = "garden", .file = garden } },
    });

    // The camera needs no more of the engine than its vectors.
    const vectors = b.createModule(.{ .root_source_file = written.add("vectors.zig", "pub const math = @import(\"math\");"), .imports = &.{.{ .name = "math", .module = b.createModule(.{ .root_source_file = b.path("../../src/math/math.zig") }) }} });
    const camera = b.createModule(.{ .root_source_file = b.path("src/camera.zig"), .target = b.graph.host, .imports = &.{.{ .name = "bagel", .module = vectors }} });
    b.step("test", "Test the film's camera and sun").dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = camera })).step);
}

/// The models whose materials are recipes of examples/materials, all of them that each names.
const of_ours = [_]struct { []const u8, []const []const u8 }{
    .{ "crack", &.{ "lichen_rock", "lichen_rock_dark", "packed_snow", "settled_snow" } },
    .{ "fly_crags", &.{ "cliff_rock", "cliff_rock_mossy", "cliff_rock_dark" } },
    .{ "fly_road", &.{ "cliff_rock", "cliff_rock_mossy", "cliff_rock_dark", "hewn_granite" } },
    .{ "gorge", &.{"heath_rust"} },
    .{ "train_garden", &.{"rotten_wood"} },
    .{ "train_ground", &.{"bark_mulch"} },
    .{ "pass_mid", &.{ "cliff_rock", "heath_rust" } },
    .{ "summit_mid", &.{ "cliff_rock", "heath_rust" } },
    .{ "pass_near", &.{ "cliff_rock", "heath_rust", "cliff_rock_mossy", "heath_green", "river_gravel" } },
    .{ "pass_road", &.{ "worn_asphalt", "hewn_granite", "cliff_rock_mossy" } },
    .{ "crag", &.{ "lichen_rock", "cliff_rock_mossy", "heath_green" } },
    .{ "summit", &.{ "lichen_rock", "cliff_rock_mossy", "heath_rust" } },
};

/// Materials made from the code in `folder`, by the names their meshes give them.
fn ours(b: *std.Build, folder: []const u8, names: []const []const u8, texels: u32) []const bagel.MeshSource.MaterialUse {
    const all = b.allocator.alloc(bagel.MeshSource.MaterialUse, names.len) catch @panic("OOM");
    for (all, names) |*m, name| m.* = .{ .material = name, .textures = bagel.makeMaterial(b, b.path(b.fmt("{s}/{s}.zig", .{ folder, name })), texels) };
    return all;
}

/// What grows in the wood, and beside the rock gully: its name, its recipe and how it does.
const wood = [_]struct { []const u8, []const u8, bagel.Life }{
    .{ "pole_old", "pole", .{ .age = 1.5 } },
    .{ "pole", "pole", .{} },
    .{ "pole_other", "pole", .{ .seed = 2, .age = 1.15 } },
    .{ "pole_thin", "pole", .{ .seed = 3, .age = 0.5 } },
    .{ "spruce", "spruce", .{} },
    .{ "spruce_laden", "spruce_laden", .{} },
    .{ "spruce_trail", "spruce_laden", .{ .age = 1.4 } },
    .{ "snag", "snag", .{ .age = 0.6 } },
    .{ "stump", "snag", .{ .seed = 2, .age = 2, .wilt = 0.6 } },
    .{ "log", "log", .{ .wilt = 0.7 } },
    .{ "cut_log", "cut_log", .{} },
    .{ "split_log", "split_log", .{ .seed = 2, .age = 1.2 } },
    .{ "windfall", "windfall", .{} },
    .{ "windfall_other", "windfall", .{ .seed = 2, .age = 1.3 } },
    .{ "brush", "hazel", .{ .wilt = 1 } },
    .{ "brush_other", "hazel", .{ .seed = 2, .age = 0.7, .wilt = 1 } },
    .{ "brush_low", "hazel", .{ .seed = 3, .age = 0.4, .wilt = 1 } },
    .{ "archangel", "archangel", .{ .wilt = 0.08 } },
    .{ "archangel_pale", "archangel", .{ .seed = 2, .age = 1.2, .wilt = 0.4 } },
    .{ "archangel_fading", "archangel", .{ .seed = 3, .wilt = 0.25 } },
    .{ "ground_ivy", "ground_ivy", .{} },
    .{ "sticks", "sticks", .{} },
    .{ "litter", "litter", .{} },
    .{ "crumbs", "crumbs", .{} },
    .{ "grass", "grass", .{ .age = 2, .wilt = 0.35 } },
    .{ "grass_dead", "grass", .{ .seed = 2, .wilt = 0.95 } },
    // For afar, on the hill of the ski tow.
    .{ "dry_pine", "dry_pine", .{} },
    .{ "dry_pine_small", "dry_pine", .{ .seed = 2, .age = 0.75 } },
    .{ "dry_pine_large", "dry_pine", .{ .seed = 3, .age = 1.3 } },
};

/// What somebody wears: the name of its material there, a recipe, and how many texels a side.
const Worn = struct { []const u8, []const u8, u32 };
const recipes = "../materials/materials/";
const grown = "../plants/plants/";

/// Somebody of ../people/looks/ in his clothes.
fn someone(b: *std.Build, name: []const u8, model: std.Build.LazyPath, wears: []const Worn) bagel.MeshSource {
    var made = bagel.makePerson(b, name, b.path(b.fmt("../people/looks/{s}.zig", .{name})), model, 4096);
    var all: std.ArrayList(bagel.MeshSource.MaterialUse) = .empty;
    all.appendSlice(b.allocator, made.materials) catch @panic("OOM");
    for (wears) |m| all.append(b.allocator, .{ .material = m[0], .textures = bagel.makeMaterial(b, b.path(m[1]), m[2]) }) catch @panic("OOM");
    made.materials = all.items;
    return made;
}

const on_the_ramp = [_]Worn{
    .{ "jacket", recipes ++ "shirt_cotton.zig", 4096 },
    .{ "trousers", recipes ++ "work_trousers.zig", 2048 },
    .{ "gaiter", recipes ++ "gaiter_jersey.zig", 1024 },
    .{ "cap", recipes ++ "cap_twill.zig", 2048 },
    .{ "badge", "../people/materials/plaster.zig", 256 },
    .{ "buttons", recipes ++ "sole_rubber.zig", 256 },
    .{ "shoes", recipes ++ "shoe_leather.zig", 1024 },
    .{ "soles", recipes ++ "sole_rubber.zig", 1024 },
};
const in_the_tube = [_]Worn{
    .{ "jacket", recipes ++ "shell_cloth.zig", 4096 },
    .{ "trousers", recipes ++ "ski_trousers.zig", 2048 },
    .{ "gloves", recipes ++ "glove_leather.zig", 1024 },
    .{ "shoes", recipes ++ "glove_leather.zig", 1024 },
    .{ "soles", recipes ++ "sole_rubber.zig", 1024 },
};

/// Models used as they come, where the assets' folder has them.
const Scan = struct { name: []const u8, folder: []const u8, file: []const u8, node: ?[]const u8 = null, leaves: []const u8 = "", twigs: []const u8 = "", mask: ?[]const u8 = null, budget: ?u32 = null };
const scans = [_]Scan{
    .{ .name = "sapling_a", .folder = "fir_sapling_medium", .file = "fir_sapling_medium_2k.gltf", .node = "fir_sapling_medium_a_LOD0", .leaves = "fir_sapling_medium_twigs" },
    .{ .name = "sapling_b", .folder = "fir_sapling_medium", .file = "fir_sapling_medium_2k.gltf", .node = "fir_sapling_medium_b_LOD0", .leaves = "fir_sapling_medium_twigs" },
    .{ .name = "sapling_c", .folder = "fir_sapling_medium", .file = "fir_sapling_medium_2k.gltf", .node = "fir_sapling_medium_c_LOD0", .leaves = "fir_sapling_medium_twigs" },
    .{ .name = "fir", .folder = "fir_tree_01", .file = "fir_tree_01_2k.gltf", .node = "fir_tree_01_a_LOD0", .leaves = "fir_tree_01_twig", .budget = 1_000_000 },
    .{ .name = "tree", .folder = "tree_small_02", .file = "tree_small_02_2k.gltf", .node = "tree_small_02_LOD0", .leaves = "tree_small_02_leaves", .budget = 600_000 },
    .{ .name = "oak", .folder = "island_tree_02", .file = "island_tree_02_2k.gltf", .node = "island_tree_02_LOD0", .leaves = "island_tree_02_leaves", .budget = 400_000 },
    .{ .name = "karoo_l", .folder = "searsia_burchellii", .file = "searsia_burchellii.gltf", .node = "searsia_burchellii_large_LOD0", .leaves = "searsia_burchellii_leaves", .twigs = "searsia_burchellii_twigs", .mask = "searsia_burchellii", .budget = 150_000 },
    .{ .name = "karoo_m", .folder = "searsia_burchellii", .file = "searsia_burchellii.gltf", .node = "searsia_burchellii_medium_LOD0", .leaves = "searsia_burchellii_leaves", .twigs = "searsia_burchellii_twigs", .mask = "searsia_burchellii", .budget = 100_000 },
    .{ .name = "karoo_s", .folder = "searsia_burchellii", .file = "searsia_burchellii.gltf", .node = "searsia_burchellii_small_LOD0", .leaves = "searsia_burchellii_leaves", .twigs = "searsia_burchellii_twigs", .mask = "searsia_burchellii", .budget = 30_000 },
    .{ .name = "lucida_a", .folder = "searsia_lucida", .file = "searsia_lucida.gltf", .node = "searsia_lucida_a_LOD0", .leaves = "searsia_lucida_leaves", .twigs = "searsia_lucida_twigs", .mask = "searsia_lucida", .budget = 110_000 },
    .{ .name = "lucida_b", .folder = "searsia_lucida", .file = "searsia_lucida.gltf", .node = "searsia_lucida_b_LOD0", .leaves = "searsia_lucida_leaves", .twigs = "searsia_lucida_twigs", .mask = "searsia_lucida", .budget = 90_000 },
    .{ .name = "lucida_c", .folder = "searsia_lucida", .file = "searsia_lucida.gltf", .node = "searsia_lucida_c_LOD0", .leaves = "searsia_lucida_leaves", .twigs = "searsia_lucida_twigs", .mask = "searsia_lucida", .budget = 70_000 },
    .{ .name = "lucida_e", .folder = "searsia_lucida", .file = "searsia_lucida.gltf", .node = "searsia_lucida_e_LOD0", .leaves = "searsia_lucida_leaves", .twigs = "searsia_lucida_twigs", .mask = "searsia_lucida" },
    .{ .name = "bush_a", .folder = "shrub_02", .file = "shrub_02_2k.gltf", .node = "shrub_02_a", .leaves = "shrub_02" },
    .{ .name = "bush_b", .folder = "shrub_02", .file = "shrub_02_2k.gltf", .node = "shrub_02_b", .leaves = "shrub_02" },
    .{ .name = "bush_c", .folder = "shrub_02", .file = "shrub_02_2k.gltf", .node = "shrub_02_c", .leaves = "shrub_02" },
    .{ .name = "bush_d", .folder = "shrub_02", .file = "shrub_02_2k.gltf", .node = "shrub_02_d", .leaves = "shrub_02" },
    .{ .name = "sage", .folder = "shrub_04", .file = "shrub_04_2k.gltf", .leaves = "shrub_04" },
    .{ .name = "grass_large_b", .folder = "grass_medium_01", .file = "grass_medium_01_2k.gltf", .node = "grass_medium_01_large_b_LOD0", .leaves = "grass_medium_01" },
    .{ .name = "grass_mid_a", .folder = "grass_medium_01", .file = "grass_medium_01_2k.gltf", .node = "grass_medium_01_mid_a_LOD0", .leaves = "grass_medium_01" },
    .{ .name = "grass_small_a", .folder = "grass_medium_01", .file = "grass_medium_01_2k.gltf", .node = "grass_medium_01_small_a_LOD0", .leaves = "grass_medium_01" },
    .{ .name = "grass_tall_c", .folder = "grass_medium_01", .file = "grass_medium_01_2k.gltf", .node = "grass_medium_01_tall_c_LOD0", .leaves = "grass_medium_01" },
    .{ .name = "hay_b", .folder = "grass_medium_02", .file = "grass_medium_02_2k.gltf", .node = "grass_medium_02_b", .leaves = "grass_medium_02" },
    .{ .name = "hay_d", .folder = "grass_medium_02", .file = "grass_medium_02_2k.gltf", .node = "grass_medium_02_d", .leaves = "grass_medium_02" },
    .{ .name = "hay_e", .folder = "grass_medium_02", .file = "grass_medium_02_2k.gltf", .node = "grass_medium_02_e", .leaves = "grass_medium_02" },
    .{ .name = "flower_c", .folder = "celandine_01", .file = "celandine_01_2k.gltf", .node = "celandine_01_c_LOD0", .leaves = "celandine_01" },
    .{ .name = "flower_d", .folder = "celandine_01", .file = "celandine_01_2k.gltf", .node = "celandine_01_d_LOD0", .leaves = "celandine_01" },
    .{ .name = "fern_b", .folder = "fern_02", .file = "fern_02_2k.gltf", .node = "fern_02_b", .leaves = "fern_02" },
    .{ .name = "fern_c", .folder = "fern_02", .file = "fern_02_2k.gltf", .node = "fern_02_c", .leaves = "fern_02" },
    .{ .name = "rock_a", .folder = "rock_07", .file = "rock_07_2k.gltf" },
    .{ .name = "rock_b", .folder = "rock_09", .file = "rock_09_2k.gltf" },
    .{ .name = "stone", .folder = "stone_01", .file = "stone_01_2k.gltf", .budget = 20_000 },
    .{ .name = "mossy_1", .folder = "rock_moss_set_01", .file = "rock_moss_set_01_2k.gltf", .node = "rock_moss_set_01_rock01" },
    .{ .name = "mossy_2", .folder = "rock_moss_set_01", .file = "rock_moss_set_01_2k.gltf", .node = "rock_moss_set_01_rock02" },
    .{ .name = "mossy_5", .folder = "rock_moss_set_01", .file = "rock_moss_set_01_2k.gltf", .node = "rock_moss_set_01_rock05" },
};

/// A box a metre long and twice `half` the other ways, as an OBJ file.
fn box(comptime half: f32) []const u8 {
    comptime var text: []const u8 = "";
    comptime {
        for (0..8) |i| text = text ++ std.fmt.comptimePrint("v {d} {d} {d}\n", .{ if (i & 1 != 0) 0.5 else -0.5, if (i & 2 != 0) half else -half, if (i & 4 != 0) half else -half });
        text = text ++ "f 1 3 4 2\nf 5 6 8 7\nf 1 2 6 5\nf 3 7 8 4\nf 1 5 7 3\nf 2 4 8 6\n";
    }
    return text;
}
