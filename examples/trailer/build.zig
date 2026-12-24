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

    const world = b.createModule(.{ .root_source_file = b.path("tools/world.zig"), .target = b.graph.host, .imports = &.{.{ .name = "world_format", .module = bagel.worldFormatModule(b) }} });
    const made = b.addRunArtifact(b.addExecutable(.{ .name = "world", .root_module = world })).addOutputDirectoryArg("world");
    const bed = bagel.makeMaterial(b, b.path("../squirrel/materials/humus.zig"), 256);
    const turns: std.Build.LazyPath = if (assets) |root| .{ .cwd_relative = b.pathJoin(&.{ root, "turns.bin" }) } else written.add("none", "");
    bagel.addGame(b, .{
        .name = "trailer",
        .root = b.path("src/game.zig"),
        .use = &.{ bagel.layered, bagel.varied, bagel.lamps, bagel.dust, bagel.haze },
        .clashes = .{ .air = .stack },
        .meshes = meshes.items,
        .ground = &.{bed.ground(b, "bed")},
        .world = made,
        .data = &.{.{ .name = "turns", .file = turns }},
    });

    // The camera needs no more of the engine than its vectors.
    const vectors = b.createModule(.{ .root_source_file = written.add("vectors.zig", "pub const math = @import(\"math\");"), .imports = &.{.{ .name = "math", .module = b.createModule(.{ .root_source_file = b.path("../../src/math/math.zig") }) }} });
    const camera = b.createModule(.{ .root_source_file = b.path("src/camera.zig"), .target = b.graph.host, .imports = &.{.{ .name = "bagel", .module = vectors }} });
    b.step("test", "Test the film's camera and sun").dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = camera })).step);
}

/// A box a metre long and twice `half` the other ways, as an OBJ file.
fn box(comptime half: f32) []const u8 {
    comptime var text: []const u8 = "";
    comptime {
        for (0..8) |i| text = text ++ std.fmt.comptimePrint("v {d} {d} {d}\n", .{ if (i & 1 != 0) 0.5 else -0.5, if (i & 2 != 0) half else -half, if (i & 4 != 0) half else -half });
        text = text ++ "f 1 3 4 2\nf 5 6 8 7\nf 1 2 6 5\nf 3 7 8 4\nf 1 5 7 3\nf 2 4 8 6\n";
    }
    return text;
}
