//! `world-pictures <output folder> [--seed N] [--size metres]`: generates a world like `world` does
//! and draws trial pictures of it as PPM files (relief, slope, flow, every density map, the placement, a
//! close crop and software-rendered views from the ground, a hilltop and the air). For judging the
//! generator by eye; nothing the engine reads. Built only by `zig build world-pictures`.

const std = @import("std");
const world = @import("world.zig");
const check = @import("check.zig");
const views = @import("pictures/views.zig");

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2 or args.len % 2 != 0) {
        std.debug.print("usage: world-pictures <output folder> [--seed N] [--size metres]\n", .{});
        return 2;
    }
    var params: world.Params = .{};
    var i: usize = 2;
    while (i + 1 < args.len) : (i += 2) {
        if (std.mem.eql(u8, args[i], "--seed")) params.seed = try std.fmt.parseInt(u32, args[i + 1], 10);
        if (std.mem.eql(u8, args[i], "--size")) params.size = @floatFromInt(try std.fmt.parseInt(u32, args[i + 1], 10));
    }
    const io = init.io;
    const gpa = std.heap.page_allocator;
    const w = try world.generate(gpa, io, params);
    defer w.deinit(gpa);
    try check.verify(w);
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, args[1]);
    const dir = try cwd.openDir(io, args[1], .{});
    defer dir.close(io);
    try views.all(gpa, io, dir, w);
    return 0;
}
