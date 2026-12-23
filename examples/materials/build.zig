const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const name = b.option([]const u8, "material", "The material to show: a file in materials/, without .zig (default: oak_bark)") orelse "oak_bark";
    const texels = b.option(u32, "texels", "Texels along each side of its textures, a power of two (default: 2048)") orelse 2048;
    const beside = b.option([]const u8, "beside", "A folder with color.png, normal.png and roughness.png, as a scan's, shown on a second trunk");
    const recipe = b.path(b.fmt("materials/{s}.zig", .{name}));
    const made = bagel.makeMaterial(b, recipe, texels);

    // Both run the recipe too: the shapes for its relief, and `zig build look` for a quick picture of it alone.
    const files = b.addRunArtifact(tool(b, "shapes", recipe)).addOutputDirectoryArg("shapes");
    const picture = b.addRunArtifact(tool(b, "look", recipe)).addOutputFileArg("look.png");
    b.step("look", "Write zig-out/look.png, a quick picture of the material").dependOn(&b.addInstallFile(picture, "look.png").step);

    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    for ([_][]const u8{ "trunk", "ball", "panel" }) |shape| meshes.append(b.allocator, .{
        .name = shape,
        .source = files.path(b, b.fmt("{s}.gltf", .{shape})),
        .materials = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{.{ .material = "shown", .textures = made }}) catch @panic("OOM"),
    }) catch @panic("OOM");
    meshes.append(b.allocator, .{ .name = "smooth_ball", .source = files.path(b, "smooth_ball.gltf") }) catch @panic("OOM");
    if (beside) |folder| meshes.append(b.allocator, .{
        .name = "beside",
        .source = files.path(b, "smooth_trunk.gltf"),
        .materials = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{.{ .material = "shown", .textures = .{ .folder = .{ .cwd_relative = folder } } }}) catch @panic("OOM"),
    }) catch @panic("OOM");
    const options = b.addOptions();
    options.addOption(bool, "beside", beside != null);
    options.addOption([]const u8, "material", name);
    bagel.addGame(b, .{ .name = "materials", .root = b.path("game.zig"), .use = &.{ bagel.layered, bagel.varied }, .meshes = meshes.items, .data = &.{.{ .name = "options", .file = options.getOutput() }} });
}

fn tool(b: *std.Build, name: []const u8, recipe: std.Build.LazyPath) *std.Build.Step.Compile {
    const kit = bagel.materialModule(b);
    return b.addExecutable(.{ .name = name, .root_module = b.createModule(.{
        .root_source_file = b.path(b.fmt("tools/{s}.zig", .{name})),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .imports = &.{
            .{ .name = "material", .module = kit },
            .{ .name = "recipe", .module = b.createModule(.{ .root_source_file = recipe, .imports = &.{.{ .name = "material", .module = kit }} }) },
        },
    }) });
}
