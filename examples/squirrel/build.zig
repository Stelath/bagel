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
        .{ "moss", "materials/moss.zig", 1024 },
        .{ "leaves", "materials/oak_leaves.zig", 2048 },
        .{ "spray", "materials/spray.zig", 1024 },
        .{ "fern", "materials/fern.zig", 512 },
        .{ "blades", "materials/blades.zig", 256 },
        .{ "sorrel", "materials/sorrel.zig", 256 },
        .{ "rotwood", "materials/rotwood.zig", 2048 },
        .{ "soil", "materials/soil.zig", 256 },
        .{ "nut", "materials/nut.zig", 512 },
        .{ "cup", "materials/cup.zig", 512 },
        .{ "cap", "materials/cap.zig", 512 },
        .{ "stem", "materials/stem.zig", 256 },
        .{ "stalk", "materials/stem.zig", 256 },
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
            recipe(b, kit, "fern_leaf", "materials/fern.zig"),
            recipe(b, kit, "rotwood", "materials/rotwood.zig"),
            recipe(b, kit, "bark", recipes[0][1]),
        },
    }) });
    const files = b.addRunArtifact(shapes).addOutputDirectoryArg("shapes");
    // Each mesh, and which of the materials above it wears, in the order its file names them.
    const shown = [_]struct { []const u8, []const []const u8 }{
        .{ "home", &.{ "bark", "spray" } },
        .{ "neighbour", &.{ "bark", "spray" } },
        .{ "room", &.{ "moss", "rotwood" } },
        .{ "limb", &.{ "bark", "moss", "leaves" } },
        .{ "landing", &.{ "bark", "moss", "leaves" } },
        .{ "floor", &.{"litter"} },
        .{ "log", &.{ "bark", "moss" } },
        .{ "oak_a", &.{ "bark", "spray" } },
        .{ "oak_b", &.{ "bark", "spray" } },
        .{ "oak_c", &.{ "bark", "spray" } },
        .{ "sapling_a", &.{ "bark", "spray" } },
        .{ "sapling_b", &.{ "bark", "spray" } },
        .{ "bush", &.{ "bark", "spray" } },
        .{ "twig_a", &.{ "leaves", "bark" } },
        .{ "twig_b", &.{ "leaves", "bark" } },
        .{ "twig_c", &.{ "leaves", "bark" } },
        .{ "leaf_a", &.{"leaves"} },
        .{ "leaf_b", &.{"leaves"} },
        .{ "leaf_c", &.{"leaves"} },
        .{ "leaf_d", &.{"leaves"} },
        .{ "leaf_e", &.{"leaves"} },
        .{ "leaf_f", &.{"leaves"} },
        .{ "tuft_a", &.{"blades"} },
        .{ "tuft_b", &.{"blades"} },
        .{ "fern_a", &.{ "fern", "stalk" } },
        .{ "fern_b", &.{ "fern", "stalk" } },
        .{ "sorrel", &.{ "stalk", "sorrel" } },
        .{ "crumb_a", &.{"soil"} },
        .{ "crumb_b", &.{"soil"} },
        .{ "crumb_c", &.{"rotwood"} },
        .{ "acorn", &.{ "nut", "cup" } },
        .{ "mushroom", &.{ "stem", "cap" } },
        .{ "grass", &.{"blades"} },
        .{ "stick", &.{"bark"} },
        .{ "arm", &.{ "hide", "fur" } },
        .{ "hand_flat", &.{ "hide", "claw", "fur" } },
        .{ "hand_reach", &.{ "hide", "claw", "fur" } },
        .{ "hand_grip", &.{ "hide", "claw", "fur" } },
    };
    var meshes: [shown.len]bagel.MeshSource = undefined;
    for (shown, &meshes) |s, *mesh| {
        const worn = b.allocator.alloc(bagel.MeshSource.MaterialUse, s[1].len) catch @panic("OOM");
        for (s[1], worn) |name, *to| to.* = for (uses) |use| {
            if (std.mem.eql(u8, use.material, name)) break use;
        } else unreachable;
        mesh.* = .{ .name = s[0], .source = files.path(b, b.fmt("{s}.gltf", .{s[0]})), .materials = worn };
    }
    bagel.addGame(b, .{ .name = "squirrel", .root = b.path("src/game.zig"), .use = &.{ bagel.layered, bagel.varied }, .meshes = &meshes });

    const tests = b.step("test", "Test the wood's shape and how the squirrel climbs it");
    for ([_][]const u8{ "src/layout.zig", "src/squirrel.zig", "src/paws.zig" }) |file| tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path(file), .target = b.graph.host }) })).step);
}

/// A material's recipe as a module, for the shapes that need its outline or its relief.
fn recipe(b: *std.Build, kit: *std.Build.Module, name: []const u8, file: []const u8) std.Build.Module.Import {
    return .{ .name = name, .module = b.createModule(.{ .root_source_file = b.path(file), .imports = &.{.{ .name = "material", .module = kit }} }) };
}
