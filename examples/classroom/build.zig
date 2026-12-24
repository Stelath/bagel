const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const assets = b.option([]const u8, "assets", "A folder of models (see README.md); without it the room is plain boxes");
    var found: []const bagel.MeshSource = &.{};
    if (assets) |root| {
        const file = b.pathJoin(&.{ root, "converted/rooms/classroom.glb" });
        if (std.Io.Dir.cwd().access(b.graph.io, file, .{})) {
            const source: std.Build.LazyPath = .{ .cwd_relative = file };
            found = b.allocator.dupe(bagel.MeshSource, &.{ .{ .name = "room", .source = source, .node = "room" }, .{ .name = "door", .source = source, .node = "door" } }) catch @panic("OOM");
        } else |_| std.debug.print("-Dassets: no {s}, so the room is plain boxes\n", .{file});
    }
    const reel = b.createModule(.{ .root_source_file = b.path("src/walk.zig"), .target = b.graph.host });
    b.step("test", "Run the walk's test").dependOn(&b.addRunArtifact(b.addTest(.{ .name = "walk-test", .root_module = reel })).step);
    bagel.addGame(b, .{ .name = "classroom", .root = b.path("src/game.zig"), .meshes = found });
}
