const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const look = b.option([]const u8, "look", "Who to show: a file in looks/, without .zig (default: first)");
    const seed = b.option(u64, "seed", "Draw a new portrait from this seed");
    if (look != null and seed != null) std.process.fatal("choose -Dseed or -Dlook", .{});
    const name = look orelse "first";
    const model = b.option([]const u8, "model", "The folder with the head model's files, an absolute path (docs/people.md)") orelse return b.default_step.dependOn(&b.addFail("say where the head model is with -Dmodel=FOLDER: docs/people.md").step);
    const texels = b.option(u32, "texels", "Texels along each side of the face's textures, a power of two (default: 4096)") orelse 4096;
    const folder: std.Build.LazyPath = .{ .cwd_relative = model };
    var someone = if (seed) |n|
        bagel.makePortrait(b, "someone", n, folder, texels)
    else
        bagel.makePerson(b, "someone", b.path(b.fmt("looks/{s}.zig", .{name})), folder, texels);
    const made = "../materials/materials/";
    someone.materials = std.mem.concat(b.allocator, bagel.MeshSource.MaterialUse, &.{ someone.materials, &.{
        if (std.mem.eql(u8, name, "rider")) .{ .material = "jacket", .textures = bagel.makeMaterial(b, b.path(made ++ "shirt_cotton.zig"), 4096) } else .{ .material = "jacket", .textures = bagel.makeMaterial(b, b.path(made ++ "shell_cloth.zig"), 2048) },
        .{ .material = "gloves", .textures = bagel.makeMaterial(b, b.path(made ++ "glove_leather.zig"), 2048) },
        .{ .material = "trousers", .textures = if (std.mem.eql(u8, name, "rider")) bagel.makeMaterial(b, b.path(made ++ "work_trousers.zig"), 2048) else bagel.makeMaterial(b, b.path(made ++ "denim.zig"), 1024) },
        .{ .material = "gaiter", .textures = bagel.makeMaterial(b, b.path(made ++ "gaiter_jersey.zig"), 1024) },
        .{ .material = "shoes", .textures = bagel.makeMaterial(b, b.path(made ++ "shoe_leather.zig"), 1024) },
        .{ .material = "cap", .textures = bagel.makeMaterial(b, b.path(made ++ "cap_twill.zig"), 2048) },
        .{ .material = "badge", .textures = bagel.makeMaterial(b, b.path("materials/plaster.zig"), 256) },
        .{ .material = "buttons", .textures = bagel.makeMaterial(b, b.path(made ++ "sole_rubber.zig"), 256) },
        .{ .material = "soles", .textures = bagel.makeMaterial(b, b.path(made ++ "sole_rubber.zig"), 1024) },
    } }) catch @panic("OOM");

    const tool = b.addExecutable(.{ .name = "set", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/set.zig"),
        .target = b.graph.host,
        .imports = &.{.{ .name = "material", .module = bagel.materialModule(b) }},
    }) });
    const set: bagel.MeshSource = .{
        .name = "set",
        .source = b.addRunArtifact(tool).addOutputDirectoryArg("set").path(b, "set.gltf"),
        .materials = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{
            .{ .material = "ground", .textures = bagel.makeMaterial(b, b.path("materials/paving.zig"), 1024) },
            .{ .material = "boards", .textures = bagel.makeMaterial(b, b.path("../materials/materials/varnished_wood.zig"), 1024) },
            .{ .material = "backdrop", .textures = bagel.makeMaterial(b, b.path("materials/backdrop.zig"), 1024) },
            .{ .material = "grey_wall", .textures = bagel.makeMaterial(b, b.path("materials/grey_wall.zig"), 1024) },
            .{ .material = "plaster", .textures = bagel.makeMaterial(b, b.path("materials/plaster.zig"), 1024) },
            .{ .material = "white_wall", .textures = bagel.makeMaterial(b, b.path("materials/white_wall.zig"), 256) },
        }) catch @panic("OOM"),
    };
    bagel.addGame(b, .{ .name = "people", .root = b.path("game.zig"), .use = &.{ bagel.people, bagel.varied }, .meshes = &.{ someone, set } });
}
