const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const shown = b.option([]const u8, "plant", "What to grow, one or more files of plants/ without .zig: oak,fern (default: oak)") orelse "oak";
    const seed = b.option(u64, "seed", "Which of its kind each is (default: 1)") orelse 1;
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    var names = std.mem.splitScalar(u8, shown, ',');
    while (names.next()) |name|
        meshes.append(b.allocator, bagel.makePlant(b, name, b.path(b.fmt("plants/{s}.zig", .{name})), seed)) catch @panic("OOM");
    bagel.addGame(b, .{ .name = "plants", .root = b.path("game.zig"), .meshes = meshes.items });
}
