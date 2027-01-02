const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const assets = b.option([]const u8, "assets", "A folder of models (see README.md); a shot without its own is blocked out in plain shapes");
    const only = b.option([]const []const u8, "only", "A model to make, by its name or how it begins; give it once for each (without it, all are made)");
    const written = b.addWriteFiles();
    const cube = written.add("cube.obj", box(0.5));
    const rod = written.add("rod.obj", box(0.03));
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    for (0..4) |i| {
        meshes.append(b.allocator, .{ .name = b.fmt("glow_box_{d}", .{i}), .source = cube }) catch @panic("OOM");
        meshes.append(b.allocator, .{ .name = b.fmt("glow_rod_{d}", .{i}), .source = rod }) catch @panic("OOM");
    }

    const soils = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{
        .{ .material = "floor", .textures = bagel.makeMaterial(b, b.path("../materials/materials/needle_floor.zig"), 2048) },
        .{ .material = "path", .textures = bagel.makeMaterial(b, b.path("../materials/materials/trodden_path.zig"), 2048) },
    }) catch @panic("OOM");
    for (0..@import("src/trail.zig").stretches + 1) |i| {
        var floor = bagel.makePlant(b, b.fmt("trail_floor_{d}", .{i}), b.path("src/trail_floor.zig"), .{ .age = @floatFromInt(i) });
        floor.materials = if (i == 0) soils[0..1] else soils;
        meshes.append(b.allocator, floor) catch @panic("OOM");
    }
    const laden = b.step("laden", "Write the glTF of the trees that bear snow into PREFIX/laden");
    for (wood) |w| {
        meshes.append(b.allocator, bagel.makePlantWith(b, w[0], b.path(b.fmt("../plants/plants/{s}.zig", .{w[1]})), w[2], &.{
            .{ "spruce_bark", b.path("../materials/materials/spruce_bark.zig") },
            .{ "rotten_wood", b.path("../materials/materials/rotten_wood.zig") },
        })) catch @panic("OOM");
        if (std.mem.eql(u8, w[0], "spruce_laden")) ladenWith(b, laden, meshes.items[meshes.items.len - 1], "laden");
    }
    for ([_][]const u8{ "far_pine_a", "far_pine_b", "far_pine_c" }, [_]bagel.Life{ .{}, .{ .seed = 2, .age = 0.75 }, .{ .seed = 3, .age = 1.3 } }) |name, life| {
        var pine = bagel.makePlant(b, name, b.path("plants/far_pine.zig"), life);
        pine.max_texture_size = 512;
        pine.voxel_side = 64;
        meshes.append(b.allocator, pine) catch @panic("OOM");
    }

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
                    mesh.wood_error = 0.25;
                }
                for ([_][]const u8{ "lot", "heap", "horizon", "takeoff" }) |name| if (std.mem.eql(u8, mesh.name, name)) {
                    mesh.materials = soil;
                };
                if (std.mem.eql(u8, mesh.name, "night_moto_steer")) continue;
                if (std.mem.eql(u8, mesh.name, "cockpit_deck")) mesh.materials = ours(b, "../materials/materials", &.{"cloud_deck"}, 4096);
                meshes.append(b.allocator, mesh) catch @panic("OOM");
            };
        } else |_| std.debug.print("-Dassets: no {s}, so every shot is plain shapes\n", .{folder});
        for ([_][3][]const u8{ .{ "turf", "turf_other", "plants/turf.zig" }, .{ "turf_rusty", "turf_rusty_other", "plants/turf_rusty.zig" }, .{ "birch_shoot", "birch_shoot_other", "plants/birch_shoot.zig" }, .{ "heather", "heather_other", "plants/heather.zig" }, .{ "straw", "straw_other", "plants/straw.zig" } }) |two| for (two[0..2], 1..) |name, seed|
            meshes.append(b.allocator, bagel.makePlant(b, name, b.path(two[2]), .{ .seed = seed })) catch @panic("OOM");
        for (growth) |g| {
            meshes.append(b.allocator, bagel.makePlant(b, g[0], b.path(b.fmt("{s}{s}.zig", .{ grown, g[1] })), g[2])) catch @panic("OOM");
            if (std.mem.startsWith(u8, g[0], "spruce_young")) ladenWith(b, laden, meshes.items[meshes.items.len - 1], b.fmt("laden/{s}", .{g[0]}));
        }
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

    const craft = b.addRunArtifact(b.addExecutable(.{ .name = "craft", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/craft.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .imports = &.{.{ .name = "material", .module = bagel.materialModule(b) }},
    }) })).addOutputDirectoryArg("craft");
    const looks = ours(b, "materials", &.{
        "crimson_paint", "grey_panel", "warm_panel", "tank_skin",  "primer",      "scorched_band", "thermal_cloth", "foil",        "black_foil",  "dull_panel", "rose_cloth",
        "white_panel",   "bare_metal", "dark_metal", "old_brass",  "soot",        "yellow_tape",   "satin_metal",   "slate_panel", "mirror_tape", "dark_tape",  "turned_metal",
        "dark_tiles",    "blue_tiles", "navy_tiles", "grey_tiles", "murky_tiles", "teal_tiles",    "black_glass",
    }, 2048);
    for ([_][]const u8{ "module", "capsule", "arm", "socket", "globe" }, [_][]const bagel.MeshSource.MaterialUse{ looks[0..17], looks[11..], ours(b, "materials", &.{ "dull_panel", "white_panel", "red_paint", "thermal_cloth", "soot", "bare_metal" }, 2048), ours(b, "materials", &.{ "grey_panel", "bare_metal", "soot", "dark_metal", "dull_panel" }, 2048), ours(b, "materials", &.{"globe"}, 2048) }) |name, worn|
        meshes.append(b.allocator, .{ .name = name, .source = craft.path(b, b.fmt("{s}.gltf", .{name})), .materials = worn }) catch @panic("OOM");
    const tow = b.addRunArtifact(b.addExecutable(.{ .name = "tow", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/tow.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .imports = &.{.{ .name = "material", .module = bagel.materialModule(b) }},
    }) })).addOutputDirectoryArg("tow");
    meshes.append(b.allocator, .{ .name = "tube_ring", .source = tow.path(b, "tube.gltf"), .materials = ours(b, "materials", &.{ "tube_red", "tube_red_snowed", "black_webbing", "slate_panel" }, 2048) }) catch @panic("OOM");
    meshes.append(b.allocator, .{ .name = "tube_bar", .source = tow.path(b, "bar.gltf"), .materials = ours(b, "materials", &.{ "bar_carbon", "black_webbing" }, 2048) }) catch @panic("OOM");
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

    if (only) |names| {
        var kept: usize = 0;
        for (meshes.items) |m| for (names) |name| if (std.mem.startsWith(u8, m.name, name)) {
            meshes.items[kept] = m;
            kept += 1;
            break;
        };
        meshes.shrinkRetainingCapacity(kept);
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
        .use = if (model != null) &.{ snow, crew, bagel.varied, bagel.lamps, bagel.dust, bagel.haze, bagel.planet, bagel.ground, bagel.plume, bagel.loose, bagel.water } else &.{ snow, bagel.varied, bagel.lamps, bagel.dust, bagel.haze, bagel.planet, bagel.ground, bagel.plume, bagel.loose, bagel.water },
        .clashes = .{ .air = .stack, .surface = .last },
        .extras = .{ .wide_lens = true },
        .meshes = meshes.items,
        .ground = &.{bed.ground(b, "bed")},
        .world = made,
        .data = &.{ .{ .name = "turns", .file = turns }, .{ .name = "survey", .file = ground }, .{ .name = "earth", .file = earth }, .{ .name = "fjord", .file = fjord }, .{ .name = "heath", .file = heath }, .{ .name = "garden", .file = garden } },
    });

    const vectors = b.createModule(.{ .root_source_file = written.add("vectors.zig", "pub const math = @import(\"math\");"), .imports = &.{.{ .name = "math", .module = b.createModule(.{ .root_source_file = b.path("../../src/math/math.zig") }) }} });
    const camera = b.createModule(.{ .root_source_file = b.path("src/camera.zig"), .target = b.graph.host, .imports = &.{.{ .name = "bagel", .module = vectors }} });
    b.step("test", "Test the film's camera and sun").dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = camera })).step);
}

const of_ours = [_]struct { []const u8, []const []const u8 }{
    .{ "ski_wood", &.{"walnut"} },
    .{ "crack", &.{ "lichen_rock", "lichen_rock_dark", "packed_snow", "settled_snow" } },
    .{ "chute", &.{"lichen_rock"} },
    .{ "tower", &.{"lichen_rock_dark"} },
    .{ "fly_crags", &.{ "cliff_rock", "cliff_rock_mossy", "cliff_rock_dark" } },
    .{ "fly_road", &.{ "cliff_rock", "cliff_rock_mossy", "cliff_rock_dark", "split_rock", "hewn_granite" } },
    .{ "gorge", &.{ "heath_rust", "slab_gneiss", "green_sward", "river_gravel" } },
    .{ "train_garden", &.{"weathered_board"} },
    .{ "train_ground", &.{"bark_mulch"} },
    .{ "pass_mid", &.{ "cliff_rock", "heath_rust" } },
    .{ "boulder", &.{"lichen_rock_dark"} },
    .{ "summit_mid", &.{ "cliff_rock", "heath_rust" } },
    .{ "pass_near", &.{ "cliff_rock", "heath_rust", "cliff_rock_mossy", "heath_green", "river_gravel" } },
    .{ "pass_road", &.{ "worn_asphalt", "hewn_granite", "cliff_rock_mossy" } },
    .{ "jump", &.{ "dun_earth", "green_sward" } },
    .{ "hump", &.{ "brown_heap", "brown_bank", "brown_way", "straw_sward" } },
    .{ "edge", &.{ "red_earth", "straw_sward" } },
    .{ "trail", &.{ "stony_trail", "stony_bank", "straw_sward" } },
    .{ "ochre", &.{ "ochre_way", "ochre_bank", "ochre_ledge", "ochre_dug" } },
    .{ "pebble_a", &.{"stony_trail"} },
    .{ "pebble_b", &.{"stony_trail"} },
    .{ "pebble_c", &.{"stony_trail"} },
    .{ "crag", &.{ "lichen_rock", "cliff_rock_mossy", "heath_green" } },
    .{ "summit", &.{ "lichen_rock", "cliff_rock_mossy", "heath_rust" } },
};

fn ours(b: *std.Build, folder: []const u8, names: []const []const u8, texels: u32) []const bagel.MeshSource.MaterialUse {
    const all = b.allocator.alloc(bagel.MeshSource.MaterialUse, names.len) catch @panic("OOM");
    for (all, names) |*m, name| m.* = .{ .material = name, .textures = bagel.makeMaterial(b, b.path(b.fmt("{s}/{s}.zig", .{ folder, name })), texels) };
    return all;
}

fn ladenWith(b: *std.Build, step: *std.Build.Step, tree: bagel.MeshSource, folder: []const u8) void {
    step.dependOn(&b.addInstallDirectory(.{ .source_dir = tree.source.dirname(), .install_dir = .prefix, .install_subdir = folder }).step);
}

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
};

const Worn = struct { []const u8, []const u8, u32 };
const recipes = "../materials/materials/";
const grown = "../plants/plants/";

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

const Grown = struct { []const u8, []const u8, bagel.Life };
const growth = [_]Grown{
    .{ "spruce_young_a", "spruce_edge", .{} },
    .{ "spruce_young_b", "spruce_edge", .{ .seed = 2, .age = 0.88 } },
    .{ "spruce_young_c", "spruce_edge", .{ .seed = 3, .age = 0.67 } },
    .{ "oak", "oak", .{} },
    .{ "oak_other", "oak", .{ .seed = 2 } },
    .{ "oak_live", "oak_live", .{} },
    .{ "oak_live_other", "oak_live", .{ .seed = 2 } },
    .{ "oak_gambel", "oak_gambel", .{} },
    .{ "oak_gambel_other", "oak_gambel", .{ .seed = 2 } },
    .{ "oak_low", "oak_low", .{} },
    .{ "oak_low_other", "oak_low", .{ .seed = 2 } },
    .{ "oak_young", "oak_young", .{} },
    .{ "oak_young_other", "oak_young", .{ .seed = 2 } },
    .{ "scrub", "scrub", .{} },
    .{ "scrub_other", "scrub", .{ .seed = 2 } },
    .{ "sagebrush", "sagebrush", .{ .seed = 3 } },
    .{ "sagebrush_other", "sagebrush", .{ .seed = 4 } },
    .{ "sumac", "sumac", .{} },
    .{ "sumac_other", "sumac", .{ .seed = 2 } },
    .{ "box_tree", "box_tree", .{} },
    .{ "box_tree_other", "box_tree", .{ .seed = 2 } },
    .{ "scrub_oak", "scrub_oak", .{} },
    .{ "scrub_oak_other", "scrub_oak", .{ .seed = 2 } },
    .{ "saxifrage", "saxifrage", .{} },
    .{ "saxifrage_other", "saxifrage", .{ .seed = 2 } },
    .{ "sword_fern", "sword_fern", .{} },
    .{ "sword_fern_other", "sword_fern", .{ .seed = 2 } },
    .{ "fern", "fern", .{} },
    .{ "fern_other", "fern", .{ .seed = 2 } },
    .{ "granite", "boulder", .{} },
    .{ "granite_other", "boulder", .{ .seed = 2 } },
    .{ "meadow", "grass", .{} },
    .{ "meadow_other", "grass", .{ .seed = 2 } },
    .{ "hay", "grass", .{ .seed = 3, .wilt = 0.85 } },
    .{ "hay_other", "grass", .{ .seed = 4, .wilt = 0.65 } },
    .{ "mustard", "mustard", .{} },
    .{ "mustard_other", "mustard", .{ .seed = 2 } },
};

fn box(comptime half: f32) []const u8 {
    comptime var text: []const u8 = "";
    comptime {
        for (0..8) |i| text = text ++ std.fmt.comptimePrint("v {d} {d} {d}\n", .{ if (i & 1 != 0) 0.5 else -0.5, if (i & 2 != 0) half else -half, if (i & 4 != 0) half else -half });
        text = text ++ "f 1 3 4 2\nf 5 6 8 7\nf 1 2 6 5\nf 3 7 8 4\nf 1 5 7 3\nf 2 4 8 6\n";
    }
    return text;
}
