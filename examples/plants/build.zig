const std = @import("std");
const bagel = @import("bagel");
const ground = @import("clearing_ground.zig");

pub fn build(b: *std.Build) void {
    const shown = b.option([]const u8, "plant", "What to grow, one or more files of plants/ without .zig, in a row: oak,fern (default: a clearing with many)");
    const gale = b.option(bool, "gale", "Two trees in a gale before a house, instead of the clearing") orelse false;
    const life: bagel.Life = .{
        .seed = b.option(u64, "seed", "Which of its kind each is (default: 1)") orelse 1,
        .age = b.option(f32, "age", "How old each is: 1 for grown (default), less for young, more for old") orelse 1,
        .wilt = b.option(f32, "wilt", "How far gone each is, from 0 for green (default) to 1 for dead") orelse 0,
    };
    var meshes: std.ArrayList(bagel.MeshSource) = .empty;
    if (gale) {
        for ([_][]const u8{ "lawn", "hill", "house", "walls" }, 1..) |name, i| meshes.append(b.allocator, bagel.makePlant(b, name, b.path("gale_still.zig"), .{ .age = @floatFromInt(i) })) catch @panic("OOM");
        for ([_]struct { []const u8, []const u8, bagel.Life }{ .{ "lime", "lime", .{} }, .{ "birch", "birch", .{} }, .{ "birch_other", "birch", .{ .seed = 2 } }, .{ "shrub", "willow", .{} }, .{ "round", "oak_young", .{} }, .{ "turf", "turf", .{} }, .{ "turf_long", "turf", .{ .seed = 2, .age = 3, .wilt = 0.35 } } }) |k| meshes.append(b.allocator, grown(b, k[0], k[1], k[2])) catch @panic("OOM");
        meshes.append(b.allocator, bagel.makePlant(b, "far_tree", b.path("gale_tree.zig"), .{})) catch @panic("OOM");
    } else if (shown) |list| {
        meshes.append(b.allocator, bagel.makePlant(b, "ground", b.path("ground.zig"), .{})) catch @panic("OOM");
        var names = std.mem.splitScalar(u8, list, ',');
        while (names.next()) |name| meshes.append(b.allocator, grown(b, name, name, life)) catch @panic("OOM");
    } else {
        const floor = b.allocator.dupe(bagel.MeshSource.MaterialUse, &.{.{ .material = "floor", .textures = bagel.makeMaterial(b, b.path("../materials/materials/litter_floor.zig"), 2048) }}) catch @panic("OOM");
        for (0..ground.across * ground.across + 1) |i| {
            var piece = bagel.makePlant(b, b.fmt("floor_{d}", .{i}), b.path("clearing_floor.zig"), .{ .age = @floatFromInt(i) });
            piece.materials = floor;
            meshes.append(b.allocator, piece) catch @panic("OOM");
        }
        for (clearing) |k| meshes.append(b.allocator, grown(b, k[0], k[1], k[2])) catch @panic("OOM");
    }
    bagel.addGame(b, .{ .name = "plants", .root = b.path(if (gale) "gale.zig" else if (shown == null) "clearing.zig" else "game.zig"), .use = &.{ bagel.layered, bagel.varied }, .meshes = meshes.items });
}

fn grown(b: *std.Build, name: []const u8, recipe: []const u8, life: bagel.Life) bagel.MeshSource {
    return bagel.makePlantWith(b, name, b.path(b.fmt("plants/{s}.zig", .{recipe})), life, &.{
        .{ "spruce_bark", b.path("../materials/materials/spruce_bark.zig") },
        .{ "rotten_wood", b.path("../materials/materials/rotten_wood.zig") },
    });
}

/// What grows in the clearing (clearing.zig): its name, its recipe and how it does.
const clearing = [_]struct { []const u8, []const u8, bagel.Life }{
    .{ "oak", "oak", .{} },
    .{ "oak_other", "oak", .{ .seed = 2 } },
    .{ "pole", "pole", .{} },
    .{ "spruce", "spruce", .{} },
    .{ "hazel", "hazel", .{} },
    .{ "hazel_other", "hazel", .{ .seed = 2, .age = 0.8 } },
    .{ "snag", "snag", .{ .age = 0.8, .wilt = 0.5 } },
    .{ "log", "log", .{ .age = 1.5, .wilt = 0.7 } },
    .{ "mossy_stone", "mossy_stone", .{} },
    .{ "cut_log", "cut_log", .{} },
    .{ "cut_log_other", "cut_log", .{ .seed = 2 } },
    .{ "split_log", "split_log", .{ .seed = 3, .age = 1.2 } },
    .{ "windfall", "windfall", .{} },
    .{ "fern", "fern", .{} },
    .{ "fern_other", "fern", .{ .seed = 2, .wilt = 0.2 } },
    .{ "archangel", "archangel", .{ .wilt = 0.08 } },
    .{ "ground_ivy", "ground_ivy", .{} },
    .{ "grass", "grass", .{ .age = 1.3, .wilt = 0.1 } },
    .{ "grass_dry", "grass", .{ .seed = 2, .wilt = 0.5 } },
    .{ "sticks", "sticks", .{} },
    .{ "litter", "litter", .{} },
};
