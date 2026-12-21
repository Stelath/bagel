//! `world <output folder> [--seed N] [--size metres] [--trees N] [--threads N] [--voxels KIND=FILE]...`: generates the forest
//! sample's world and writes the files the engine reads into the folder (see world.zig and src/world/format.zig in the
//! engine). The full world is 8192 m; the browser's is 2048 m. Threads default to one per core and never change the
//! bytes. With each kind's baked mesh (`--voxels conifer=conifer.bglm`), it writes the canopy maps from their voxel forms.

const std = @import("std");
const world = @import("world.zig");
const check = @import("check.zig");
const pool = @import("pool.zig");
const canopy = @import("canopy.zig");
const placement = @import("placement.zig");
const baked = @import("baked");

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const usage = "usage: world <output folder> [--seed N] [--size metres] [--threads N] [--voxels KIND=FILE]...\n";
    if (args.len < 2) {
        std.debug.print(usage, .{});
        return 2;
    }
    const io = init.io;
    const gpa = std.heap.page_allocator;
    var params: world.Params = .{};
    defer for (params.forms) |f| if (f) |form| form.deinit(gpa);
    var i: usize = 2;
    while (i + 1 < args.len) : (i += 2) {
        const value = args[i + 1];
        if (std.mem.eql(u8, args[i], "--seed")) {
            params.seed = try std.fmt.parseInt(u32, value, 10);
        } else if (std.mem.eql(u8, args[i], "--reference")) {
            if (!std.mem.eql(u8, value, "1")) return error.InvalidReference;
            params.reference = true;
        } else if (std.mem.eql(u8, args[i], "--size")) {
            params.size = @floatFromInt(try std.fmt.parseInt(u32, value, 10));
        } else if (std.mem.eql(u8, args[i], "--trees")) {
            params.trees = try std.fmt.parseInt(u32, value, 10);
            if (params.trees.? == 0) return error.BadTreeCount;
        } else if (std.mem.eql(u8, args[i], "--threads")) {
            pool.threads = try std.fmt.parseInt(usize, value, 10);
        } else if (std.mem.eql(u8, args[i], "--voxels")) {
            const eq = std.mem.indexOfScalar(u8, value, '=') orelse break;
            const kind = std.meta.stringToEnum(placement.Kind, value[0..eq]) orelse break;
            const blob = try std.Io.Dir.cwd().readFileAlloc(io, value[eq + 1 ..], gpa, .unlimited);
            defer gpa.free(blob);
            params.forms[@backingInt(kind)] = try canopy.form(gpa, try baked.read(blob));
        } else break;
    }
    if (i != args.len) {
        std.debug.print(usage, .{});
        return 2;
    }

    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const out = &stdout.interface;

    const w = try world.generate(gpa, io, params);
    defer w.deinit(gpa);
    try check.verify(w);
    const start = std.Io.Timestamp.now(io, .awake);
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, args[1]);
    const dir = try cwd.openDir(io, args[1], .{});
    defer dir.close(io);
    const written = try world.write(gpa, io, w, dir);
    const write_seconds = @as(f64, @floatFromInt(start.untilNow(io, .awake).toNanoseconds())) / 1e9;

    var total: f64 = write_seconds;
    for (world.stages, w.seconds) |name, s| {
        try out.print("stage {s:<10} {d:>6.2} s\n", .{ name, s });
        total += s;
    }
    try out.print("stage {s:<10} {d:>6.2} s\ntotal {d:.2} s\n", .{ "write", write_seconds, total });
    try check.report(gpa, out, w, written);
    try out.flush();
    return 0;
}

test {
    _ = @import("tests.zig");
    _ = @import("overlook.zig");
}
