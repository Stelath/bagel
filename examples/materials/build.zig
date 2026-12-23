const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const name = b.option([]const u8, "material", "The material to show: a file in materials/, without .zig (default: oak_bark)") orelse "oak_bark";
    const texels = b.option(u32, "texels", "Texels along each side of its textures, a power of two (default: 2048)") orelse 2048;
    const beside = b.option([]const u8, "beside", "A folder with color.png, normal.png and roughness.png, as a scan's, shown on a second trunk");
    const recipe = b.path(b.fmt("materials/{s}.zig", .{name}));
    const made = bagel.makeMaterial(b, recipe, texels);

    // The shapes run the recipe too, for its relief.
    const kit = bagel.materialModule(b);
    const shapes = b.addExecutable(.{ .name = "shapes", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/shapes.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
        .imports = &.{
            .{ .name = "material", .module = kit },
            .{ .name = "recipe", .module = b.createModule(.{ .root_source_file = recipe, .imports = &.{.{ .name = "material", .module = kit }} }) },
        },
    }) });
    const files = b.addRunArtifact(shapes).addOutputDirectoryArg("shapes");

    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    for ([_][]const u8{ "trunk", "ball", "panel" }) |shape| meshes.append(b.allocator, .{
        .name = shape,
        .source = files.path(b, b.fmt("{s}.gltf", .{shape})),
        .materials = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{.{ .material = "shown", .textures = made }}) catch @panic("OOM"),
    }) catch @panic("OOM");
    if (beside) |folder| meshes.append(b.allocator, .{
        .name = "beside",
        .source = files.path(b, "smooth_trunk.gltf"),
        .materials = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{.{ .material = "shown", .textures = .{ .folder = .{ .cwd_relative = folder } } }}) catch @panic("OOM"),
    }) catch @panic("OOM");
    const options = b.addOptions();
    options.addOption(bool, "beside", beside != null);
    bagel.addGame(b, .{ .name = "materials", .root = b.path("game.zig"), .meshes = meshes.items, .data = &.{.{ .name = "options", .file = options.getOutput() }} });
}
