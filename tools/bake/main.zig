//! `bake <input.obj> <output>`: bakes an OBJ mesh into the engine's clustered LOD format
//! (src/render/baked.zig). Runs on the build machine, called by a project's build.

const std = @import("std");
const baked = @import("baked");
const bake = @import("bake.zig");
const obj = @import("obj.zig");

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) {
        std.debug.print("usage: bake <input.obj> <output>\n", .{});
        return 2;
    }
    const io = init.io;
    const gpa = init.gpa;
    const start = std.Io.Timestamp.now(io, .awake);

    const text = std.Io.Dir.cwd().readFileAlloc(io, args[1], gpa, .unlimited) catch |err| {
        std.debug.print("bake: cannot read {s}: {t}\n", .{ args[1], err });
        return 1;
    };
    defer gpa.free(text);
    var line: usize = 0;
    const mesh = obj.parse(gpa, text, &line) catch |err| {
        std.debug.print("{s}:{d}: {t}\n", .{ args[1], line, err });
        return 1;
    };
    defer gpa.free(mesh.vertices);
    defer gpa.free(mesh.indices);

    const result = try bake.bake(gpa, .{ .vertices = mesh.vertices, .indices = mesh.indices });
    defer gpa.free(result.blob);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = args[2], .data = result.blob });

    const m = try baked.read(result.blob);
    var coarsest_clusters: usize = 0;
    var coarsest_triangles: usize = 0;
    for (m.clusters) |c| if (c.parent_error == std.math.floatMax(f32)) {
        coarsest_clusters += 1;
        coarsest_triangles += c.triangleCount();
    };
    const seconds = @as(f64, @floatFromInt(start.untilNow(io, .awake).toNanoseconds())) / 1e9;
    // To stdout, which a build keeps quiet; stderr output makes zig build report the step as a failed command.
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    try stdout.interface.print("bake {s}: {d} triangles in, {d} clusters, {d} levels, coarsest form {d} clusters with {d} triangles, {d:.2} s\n", .{
        std.fs.path.basename(args[1]), mesh.indices.len / 3, m.clusters.len, result.levels, coarsest_clusters, coarsest_triangles, seconds,
    });
    try stdout.interface.flush();
    return 0;
}

test {
    _ = bake;
    _ = obj;
    _ = @import("png.zig");
}
