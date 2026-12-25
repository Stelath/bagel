const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const kit = bagel.materialModule(b);
    const layout = b.createModule(.{ .root_source_file = b.path("src/layout.zig"), .target = b.graph.host });
    // Every texture is a recipe, two of them the materials example's.
    const shared = "../materials/materials/";
    const recipes = [_]struct { []const u8, []const u8, u32 }{
        .{ "bark", shared ++ "oak_bark.zig", 2048 },
        .{ "litter", shared ++ "forest_floor.zig", 2048 },
        .{ "humus", "materials/humus.zig", 2048 },
        .{ "moss", "materials/moss.zig", 1024 },
        .{ "leaf_green", "materials/leaf_green.zig", 1024 },
        .{ "leaf_deep_green", "materials/leaf_deep_green.zig", 1024 },
        .{ "leaf_turning", "materials/leaf_turning.zig", 1024 },
        .{ "leaf_yellow", "materials/leaf_yellow.zig", 1024 },
        .{ "leaf_orange", "materials/leaf_orange.zig", 1024 },
        .{ "leaf_brown", "materials/leaf_brown.zig", 1024 },
        .{ "leaf_dark", "materials/leaf_dark.zig", 1024 },
        .{ "leaf_tan", "materials/leaf_tan.zig", 1024 },
        .{ "crown", "materials/crown.zig", 1024 },
        .{ "sprig", "materials/sprig.zig", 128 },
        .{ "fern", "materials/fern.zig", 128 },
        .{ "sorrel", "materials/sorrel.zig", 128 },
        .{ "grass", "materials/grass.zig", 128 },
        .{ "mushroom", "materials/mushroom.zig", 512 },
        .{ "hollow", "materials/hollow.zig", 2048 },
        .{ "soil", "materials/soil.zig", 256 },
        .{ "nut", "materials/nut.zig", 1024 },
        .{ "cup", "materials/cup.zig", 256 },
        .{ "fur", "materials/fur.zig", 512 },
        .{ "hide", "materials/hide.zig", 256 },
        .{ "claw", "materials/claw.zig", 128 },
    };
    var uses: [recipes.len]bagel.MeshSource.MaterialUse = undefined;
    for (recipes, &uses) |r, *use| use.* = .{ .material = r[0], .textures = bagel.makeMaterial(b, b.path(r[1]), r[2]) };

    const shapes = b.addExecutable(.{ .name = "shapes", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/shapes.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "material", .module = kit },
            .{ .name = "layout", .module = layout },
            recipe(b, kit, "oak_leaf", "materials/leaf.zig"),
            recipe(b, kit, "mushroom", "materials/mushroom.zig"),
            recipe(b, kit, "humus", "materials/humus.zig"),
            recipe(b, kit, "hollow", "materials/hollow.zig"),
            recipe(b, kit, "bark", recipes[0][1]),
        },
    }) });
    const files = b.addRunArtifact(shapes).addOutputDirectoryArg("shapes");
    // Each mesh of the tool's, by what its name starts with, and which of the materials above it may wear.
    const on_trees = [_][]const u8{ "bark", "leaf_green", "leaf_deep_green", "leaf_turning", "leaf_yellow" };
    const shown = [_]struct { []const u8, []const []const u8 }{
        .{ "home", &.{ "bark", "crown" } },
        .{ "neighbour", &.{ "bark", "crown" } },
        .{ "room", &.{ "bark", "hollow" } },
        .{ "limb", &(on_trees ++ [_][]const u8{"moss"}) },
        .{ "landing", &(on_trees ++ [_][]const u8{"moss"}) },
        .{ "floor", &.{ "humus", "litter" } },
        .{ "log", &.{ "bark", "moss" } },
        .{ "oak_a", &.{ "bark", "crown" } },
        .{ "oak_b", &.{ "bark", "crown" } },
        .{ "oak_c", &.{ "bark", "crown" } },
        .{ "sapling_a", &.{ "bark", "crown" } },
        .{ "sapling_b", &.{ "bark", "crown" } },
        .{ "branch_0", &on_trees },
        .{ "branch_1", &on_trees },
        .{ "branch_2", on_trees[0..4] },
        .{ "shoot_0", &on_trees },
        .{ "shoot_1", &on_trees },
        .{ "shoot_2", &on_trees },
        .{ "shoot_3", &on_trees },
        .{ "moss_0", &.{"sprig"} },
        .{ "moss_1", &.{"sprig"} },
        .{ "moss_2", &.{"sprig"} },
        .{ "moss_3", &.{"sprig"} },
        .{ "frond_0", &.{"fern"} },
        .{ "frond_1", &.{"fern"} },
        .{ "frond_2", &.{"fern"} },
        .{ "frond_3", &.{"fern"} },
        .{ "sorrel_0", &.{"sorrel"} },
        .{ "sorrel_1", &.{"sorrel"} },
        .{ "sorrel_2", &.{"sorrel"} },
        .{ "bonnet_0", &.{"mushroom"} },
        .{ "bonnet_1", &.{"mushroom"} },
        .{ "bolete", &.{"mushroom"} },
        .{ "agaric", &.{"mushroom"} },
        .{ "grass_0", &.{"grass"} },
        .{ "grass_1", &.{"grass"} },
        .{ "stick_0", &.{"bark"} },
        .{ "stick_1", &.{"bark"} },
        .{ "stick_2", &.{"bark"} },
        .{ "stick_3", &.{"bark"} },
        .{ "crumbs_0", &.{ "soil", "leaf_brown", "bark" } },
        .{ "crumbs_1", &.{ "soil", "leaf_brown", "bark" } },
        .{ "crumbs_2", &.{ "soil", "leaf_brown", "bark" } },
        .{ "acorn", &.{ "nut", "cup" } },
        .{ "arm", &.{ "hide", "fur" } },
        .{ "hand_flat", &.{ "hide", "claw", "fur" } },
        .{ "hand_reach", &.{ "hide", "claw", "fur" } },
        .{ "hand_grip", &.{ "hide", "claw", "fur" } },
    };
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    for (shown) |s| add(b, &meshes, files, &uses, s[0], s[1]);
    // The table in materials/oak_leaves.zig, as src/layout.zig hands it out.
    const ages = [_][]const u8{ "leaf_green", "leaf_deep_green", "leaf_turning", "leaf_yellow", "leaf_orange", "leaf_brown", "leaf_dark", "leaf_tan" };
    for (@import("src/layout.zig").fallen, 0..) |age, i| add(b, &meshes, files, &uses, b.fmt("fallen_{d}", .{i}), ages[age..][0..1]);
    for (0..3) |i| add(b, &meshes, files, &uses, b.fmt("carpet_{d}", .{i}), ages[2..]);
    bagel.addGame(b, .{ .name = "squirrel", .root = b.path("src/game.zig"), .use = &.{ bagel.layered, bagel.varied, bagel.lamps, bagel.dust, bagel.haze }, .clashes = .{ .air = .stack }, .meshes = meshes.items, .baked_light = .{ .centre = .{ 4.2, 3.7, -1.0 }, .half = .{ 5.4, 4.2, 3.0 }, .detail = 0.08 } });

    const tests = b.step("test", "Test the wood's shape and how the squirrel climbs it");
    for ([_][]const u8{ "src/layout.zig", "src/squirrel.zig", "src/paws.zig" }) |file| tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path(file), .target = b.graph.host }) })).step);
}

/// The tool's mesh `name`, in those of `uses` that `worn` names.
fn add(b: *std.Build, meshes: *std.ArrayList(bagel.MeshSource), files: std.Build.LazyPath, uses: []const bagel.MeshSource.MaterialUse, name: []const u8, worn: []const []const u8) void {
    var on: std.ArrayList(bagel.MeshSource.MaterialUse) = .empty;
    for (worn) |material| for (uses) |use| {
        if (std.mem.eql(u8, use.material, material)) on.append(b.allocator, use) catch @panic("OOM");
    };
    meshes.append(b.allocator, .{ .name = name, .source = files.path(b, b.fmt("{s}.gltf", .{name})), .materials = on.items }) catch @panic("OOM");
}

/// A material's recipe as a module, for the shapes that need its outline or its relief.
fn recipe(b: *std.Build, kit: *std.Build.Module, name: []const u8, file: []const u8) std.Build.Module.Import {
    return .{ .name = name, .module = b.createModule(.{ .root_source_file = b.path(file), .imports = &.{.{ .name = "material", .module = kit }} }) };
}
