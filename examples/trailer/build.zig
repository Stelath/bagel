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

    // Every model the scripts in assets/ have made, by its file's name.
    if (assets) |root| {
        const folder = b.pathJoin(&.{ root, "made" });
        b.dependOnDirectoryContents(.{ .cwd_relative = folder });
        const io = b.graph.io;
        if (std.Io.Dir.cwd().openDir(io, folder, .{ .iterate = true })) |dir| {
            var files = dir.iterate();
            while (files.next(io) catch null) |file| if (std.mem.endsWith(u8, file.name, ".glb")) {
                meshes.append(b.allocator, .{ .name = b.dupe(file.name[0 .. file.name.len - 4]), .source = .{ .cwd_relative = b.pathJoin(&.{ folder, file.name }) } }) catch @panic("OOM");
            };
        } else |_| std.debug.print("-Dassets: no {s}, so every shot is plain shapes\n", .{folder});
        for (scans) |scan| {
            const from = b.pathJoin(&.{ root, "polyhaven", scan.folder });
            std.Io.Dir.cwd().access(io, b.pathJoin(&.{ from, scan.file }), .{}) catch continue;
            var mesh: bagel.MeshSource = .{ .name = scan.name, .source = .{ .cwd_relative = b.pathJoin(&.{ from, scan.file }) }, .node = scan.node, .triangle_budget = scan.budget };
            if (scan.leaves.len > 0) mesh.alpha_masks = b.allocator.dupe(@typeInfo(@TypeOf(mesh.alpha_masks)).pointer.child, &.{.{ .material = scan.leaves, .image = .{ .cwd_relative = b.fmt("{s}/textures/{s}_alpha_2k.png", .{ from, scan.leaves }) } }}) catch @panic("OOM");
            meshes.append(b.allocator, mesh) catch @panic("OOM");
        }
        std.mem.sort(bagel.MeshSource, meshes.items, {}, struct {
            fn less(_: void, x: bagel.MeshSource, y: bagel.MeshSource) bool {
                return std.mem.lessThan(u8, x.name, y.name);
            }
        }.less);
    }

    const world = b.createModule(.{ .root_source_file = b.path("tools/world.zig"), .target = b.graph.host, .imports = &.{.{ .name = "world_format", .module = bagel.worldFormatModule(b) }} });
    const made = b.addRunArtifact(b.addExecutable(.{ .name = "world", .root_module = world })).addOutputDirectoryArg("world");
    const bed = bagel.makeMaterial(b, b.path("../squirrel/materials/humus.zig"), 256);
    const turns: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "turns.bin" }) } else written.add("none", "");
    const ground: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "made", "ground.bin" }) } else written.add("bare", "");
    const snow: bagel.Package = .{ .part = .surface, .name = "Snowy", .module = "snow", .file = b.path("snow.slang") };
    bagel.addGame(b, .{
        .name = "trailer",
        .root = b.path("src/game.zig"),
        .use = &.{ snow, bagel.varied, bagel.lamps, bagel.dust, bagel.haze },
        .clashes = .{ .air = .stack },
        .meshes = meshes.items,
        .ground = &.{bed.ground(b, "bed")},
        .world = made,
        .data = &.{ .{ .name = "turns", .file = turns }, .{ .name = "ground", .file = ground } },
    });

    // The camera needs no more of the engine than its vectors.
    const vectors = b.createModule(.{ .root_source_file = written.add("vectors.zig", "pub const math = @import(\"math\");"), .imports = &.{.{ .name = "math", .module = b.createModule(.{ .root_source_file = b.path("../../src/math/math.zig") }) }} });
    const camera = b.createModule(.{ .root_source_file = b.path("src/camera.zig"), .target = b.graph.host, .imports = &.{.{ .name = "bagel", .module = vectors }} });
    b.step("test", "Test the film's camera and sun").dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = camera })).step);
}

/// Models used as they come, where the assets' folder has them.
const Scan = struct { name: []const u8, folder: []const u8, file: []const u8, node: ?[]const u8 = null, leaves: []const u8 = "", budget: ?u32 = null };
const scans = [_]Scan{
    .{ .name = "sapling_a", .folder = "fir_sapling_medium", .file = "fir_sapling_medium_2k.gltf", .node = "fir_sapling_medium_a_LOD0", .leaves = "fir_sapling_medium_twigs" },
    .{ .name = "sapling_b", .folder = "fir_sapling_medium", .file = "fir_sapling_medium_2k.gltf", .node = "fir_sapling_medium_b_LOD0", .leaves = "fir_sapling_medium_twigs" },
    .{ .name = "sapling_c", .folder = "fir_sapling_medium", .file = "fir_sapling_medium_2k.gltf", .node = "fir_sapling_medium_c_LOD0", .leaves = "fir_sapling_medium_twigs" },
    .{ .name = "fir", .folder = "fir_tree_01", .file = "fir_tree_01_2k.gltf", .node = "fir_tree_01_a_LOD0", .leaves = "fir_tree_01_twig", .budget = 1_000_000 },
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
