const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const name = b.option([]const u8, "material", "The material to show: a file in materials/, without .zig (default: oak_bark)") orelse "oak_bark";
    const texels = b.option(u32, "texels", "Texels along each side of its textures, a power of two (default: 2048)") orelse 2048;
    const beside = b.option([]const u8, "beside", "A folder with color.png, normal.png, roughness.png and height.raw, as a scan's, shown on a second trunk and as ground");
    const metres = b.option([]const u8, "metres", "Metres that one covers") orelse "2";
    const relief = b.option([]const u8, "relief", "Metres from its lowest to its highest") orelse "0.1";
    const strewn = b.option([]const u8, "strewn", "The image of what the material strews on its ground as shapes of its own, another file in materials/: river_bank's is river_bank_stones");
    const recipe = b.path(b.fmt("materials/{s}.zig", .{name}));
    const made = bagel.makeMaterial(b, recipe, texels);
    var uses: std.ArrayList(bagel.MeshSource.MaterialUse) = .empty;
    uses.append(b.allocator, .{ .material = "shown", .textures = made }) catch @panic("OOM");
    if (strewn) |other| uses.append(b.allocator, .{ .material = "stones", .textures = bagel.makeMaterial(b, b.path(b.fmt("materials/{s}.zig", .{other})), texels) }) catch @panic("OOM");

    // Both run the recipe too: the shapes for its relief, and `zig build look` for a quick picture of it alone.
    const shapes = b.addRunArtifact(tool(b, "shapes", recipe));
    const files = shapes.addOutputDirectoryArg("shapes");
    if (beside) |folder| {
        shapes.addFileArg(.{ .cwd_relative = b.pathJoin(&.{ folder, "height.raw" }) });
        shapes.addArgs(&.{ metres, relief });
    }
    const picture = b.addRunArtifact(tool(b, "look", recipe)).addOutputFileArg("look.png");
    b.step("look", "Write zig-out/look.png, a quick picture of the material").dependOn(&b.addInstallFile(picture, "look.png").step);

    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    for ([_][]const u8{ "trunk", "ball", "panel", "ground" }) |shape| meshes.append(b.allocator, .{
        .name = shape,
        .source = files.path(b, b.fmt("{s}.gltf", .{shape})),
        .materials = if (std.mem.eql(u8, shape, "ground")) uses.items else uses.items[0..1],
    }) catch @panic("OOM");
    meshes.append(b.allocator, .{ .name = "smooth_ball", .source = files.path(b, "smooth_ball.gltf") }) catch @panic("OOM");
    if (beside) |folder| for ([_][]const u8{ "beside", "beside_ground" }, [_][]const u8{ "smooth_trunk.gltf", "beside_ground.gltf" }) |mesh, file| meshes.append(b.allocator, .{
        .name = mesh,
        .source = files.path(b, file),
        .materials = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{.{ .material = "shown", .textures = .{ .folder = .{ .cwd_relative = folder } } }}) catch @panic("OOM"),
    }) catch @panic("OOM");
    const options = b.addOptions();
    options.addOption(bool, "beside", beside != null);
    bagel.addGame(b, .{ .name = "materials", .root = b.path("game.zig"), .use = &.{ bagel.layered, bagel.varied }, .meshes = meshes.items, .data = &.{.{ .name = "options", .file = options.getOutput() }} });
}

fn tool(b: *std.Build, name: []const u8, recipe: std.Build.LazyPath) *std.Build.Step.Compile {
    const kit = bagel.materialModule(b);
    return b.addExecutable(.{ .name = name, .root_module = b.createModule(.{
        .root_source_file = b.path(b.fmt("tools/{s}.zig", .{name})),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
        .imports = &.{
            .{ .name = "material", .module = kit },
            .{ .name = "recipe", .module = b.createModule(.{ .root_source_file = recipe, .imports = &.{.{ .name = "material", .module = kit }} }) },
        },
    }) });
}
