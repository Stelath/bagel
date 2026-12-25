//! `world <output folder>`: a level bed far below for the film's seas to lie over, as a world of the engine's own
//! (src/world/format.zig). It is not drawn: each shot brings its own ground.
const std = @import("std");
const format = @import("world_format");

const size = 1024;
const samples = 256;
const texels = 256;
const depth = 2500;
/// How high the shots build: what is above casts no shadow.
const high = 1500;

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) {
        std.debug.print("usage: world <output folder>\n", .{});
        return 2;
    }
    const gpa = init.arena.allocator();
    const io = init.io;
    try std.Io.Dir.cwd().createDirPath(io, args[1]);
    const dir = try std.Io.Dir.cwd().openDir(io, args[1], .{});
    defer dir.close(io);
    const heights = try gpa.alloc(u16, samples * samples);
    @memset(heights, 0);
    try dir.writeFile(io, .{ .sub_path = "height.r16", .data = std.mem.sliceAsBytes(heights) });
    const bed = try gpa.alloc(u8, texels * texels);
    @memset(bed, 255);
    try dir.writeFile(io, .{ .sub_path = "bed.r8", .data = bed });
    try dir.writeFile(io, .{ .sub_path = "stream.bin", .data = try format.writeStream(gpa, &.{}, &.{}) });
    try dir.createDirPath(io, "regions");
    var name: [64]u8 = undefined;
    try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "regions/{s}", .{try format.regionFileName(&name, 0, 0)}), .data = try format.writeRegion(gpa, .{
        .x = 0,
        .z = 0,
        .min = .{ -size / 2, -depth, -size / 2 },
        .max = .{ size / 2, -depth, size / 2 },
        .counts = &.{},
        .instances = &.{},
    }) });
    try dir.writeFile(io, .{ .sub_path = "index.bin", .data = try format.writeIndex(gpa, .{
        .seed = 1,
        .size = size,
        .samples = samples,
        .spacing = @as(f32, size) / samples,
        .scale = 1.0 / 65535.0,
        .offset = -depth,
        .low = -depth,
        .high = high,
        .texels = texels,
        .map_spacing = @as(f32, size) / texels,
        .maps = .of(&.{"bed"}),
        .region_side = 1,
        .region_size = size,
        .densest = 0,
        .kinds = .{ .count = 0, .bytes = &.{} },
        .kind_totals = &.{},
        .region_counts = &.{0},
    }) });
    return 0;
}
