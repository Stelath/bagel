const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const shown = b.option([]const u8, "plant", "What to grow, one or more files of plants/ without .zig: oak,fern (default: oak)") orelse "oak";
    const life: bagel.Life = .{
        .seed = b.option(u64, "seed", "Which of its kind each is (default: 1)") orelse 1,
        .age = b.option(f32, "age", "How old each is: 1 for grown (default), less for young, more for old") orelse 1,
        .wilt = b.option(f32, "wilt", "How far gone each is, from 0 for green (default) to 1 for dead") orelse 0,
    };
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    meshes.append(b.allocator, bagel.makePlant(b, "ground", b.path("ground.zig"), .{})) catch @panic("OOM");
    var names = std.mem.splitScalar(u8, shown, ',');
    while (names.next()) |name| {
        var made = bagel.makePlantWith(b, name, b.path(b.fmt("plants/{s}.zig", .{name})), life, &.{
            .{ "spruce_bark", b.path("../materials/materials/spruce_bark.zig") },
            .{ "rotten_wood", b.path("../materials/materials/rotten_wood.zig") },
        });
        // A needle three pixels wide is a leaf.
        if (std.mem.startsWith(u8, name, "spruce")) made.foliage_error = 0.5;
        meshes.append(b.allocator, made) catch @panic("OOM");
    }
    bagel.addGame(b, .{ .name = "plants", .root = b.path("game.zig"), .use = &.{bagel.varied}, .meshes = meshes.items });
}
