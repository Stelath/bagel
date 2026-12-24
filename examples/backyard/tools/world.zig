//! `world <output folder> [sunk]`: writes the garden's ground as a world of the engine's own (src/world/format.zig): a
//! nearly level lawn behind a house, whose floor is at height 0 and whose back door is at the origin, looking north (-z).
//! With `sunk` it lies a little lower, under a lawn and a patio that are models.

const std = @import("std");
const format = @import("world_format");

const size = 256;
const samples = 512;
const texels = 1024;
const spacing: f32 = @as(f32, size) / samples;
const low = -2;
const scale = 4.0 / 65535.0;

/// The patio's slab ends where the lawn begins, metres north of the door.
const patio = 3.6;
const lawn_level = -0.19;

fn heightAt(x: f32, z: f32, sunk: bool) f32 {
    // Under the house and the patio it keeps clear of what is laid on it.
    if (sunk or (z > -patio - 0.5 and @abs(x) < 8)) return -0.45;
    return lawn_level + 0.02 * @sin(0.6 * x + 1) * @sin(0.5 * z) + 0.012 * @sin(1.5 * x + 0.8 * z);
}

/// How much of the ground is mown grass.
fn lawnAt(x: f32, z: f32) f32 {
    return if (z > -patio and @abs(x) < 8) 0 else 1;
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) {
        std.debug.print("usage: world <output folder> [sunk]\n", .{});
        return 2;
    }
    const sunk = args.len > 2;
    const gpa = init.arena.allocator();
    const io = init.io;
    try std.Io.Dir.cwd().createDirPath(io, args[1]);
    const dir = try std.Io.Dir.cwd().openDir(io, args[1], .{});
    defer dir.close(io);
    const heights = try gpa.alloc(u16, samples * samples);
    var lowest: u16 = 65535;
    var highest: u16 = 0;
    for (0..samples) |k| for (0..samples) |i| {
        const v: u16 = @intFromFloat(@round((heightAt(at(i, spacing), at(k, spacing), sunk) - low) / scale));
        heights[k * samples + i] = v;
        lowest = @min(lowest, v);
        highest = @max(highest, v);
    };
    try dir.writeFile(io, .{ .sub_path = "height.r16", .data = std.mem.sliceAsBytes(heights) });
    const lawn = try gpa.alloc(u8, texels * texels);
    const soil = try gpa.alloc(u8, texels * texels);
    const step = @as(f32, size) / texels;
    for (0..texels) |k| for (0..texels) |i| {
        lawn[k * texels + i] = @intFromFloat(@round(255 * lawnAt(at(i, step), at(k, step))));
        soil[k * texels + i] = 255 - lawn[k * texels + i];
    };
    try dir.writeFile(io, .{ .sub_path = "lawn.r8", .data = lawn });
    try dir.writeFile(io, .{ .sub_path = "soil.r8", .data = soil });
    try dir.writeFile(io, .{ .sub_path = "stream.bin", .data = try format.writeStream(gpa, &.{}, &.{}) });
    // Nothing is placed: the game puts what stands in the garden.
    try dir.createDirPath(io, "regions");
    var name: [64]u8 = undefined;
    const lo = low + scale * @as(f32, @floatFromInt(lowest));
    const hi = low + scale * @as(f32, @floatFromInt(highest));
    try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "regions/{s}", .{try format.regionFileName(&name, 0, 0)}), .data = try format.writeRegion(gpa, .{
        .x = 0,
        .z = 0,
        .min = .{ -size / 2, lo, -size / 2 },
        .max = .{ size / 2, hi, size / 2 },
        .counts = &.{},
        .instances = &.{},
    }) });
    try dir.writeFile(io, .{ .sub_path = "index.bin", .data = try format.writeIndex(gpa, .{
        .seed = 1,
        .size = size,
        .samples = samples,
        .spacing = spacing,
        .scale = scale,
        .offset = low,
        .low = lo,
        .high = hi,
        .texels = texels,
        .map_spacing = step,
        .maps = .of(&.{ "lawn", "soil" }),
        .region_side = 1,
        .region_size = size,
        .densest = 0,
        .kinds = .{ .count = 0, .bytes = &.{} },
        .kind_totals = &.{},
        .region_counts = &.{0},
    }) });
    return 0;
}

fn at(i: usize, step: f32) f32 {
    return -size / 2 + step * @as(f32, @floatFromInt(i));
}

test "the ground keeps under the floor and the patio, and the lawn starts past them" {
    try std.testing.expect(heightAt(0, 2, false) < -0.3);
    try std.testing.expect(heightAt(-3, -2, false) < -0.3);
    try std.testing.expect(@abs(heightAt(0, -8, false) - lawn_level) < 0.05);
    try std.testing.expect(lawnAt(0, -2) == 0 and lawnAt(0, -8) == 1);
}
