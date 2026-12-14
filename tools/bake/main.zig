//! `bake <input> <output> [depfile]`: bakes a mesh into the engine's clustered LOD format
//! (src/render/baked.zig). The input is glTF 2.0 (`.gltf` or `.glb`) with its materials and PNG
//! textures, or OBJ as one untextured material. Runs on the build machine, called by a project's build;
//! the depfile lists every file read, so the build bakes again when any of them changes.

const std = @import("std");
const baked = @import("baked");
const bake = @import("bake.zig");
const gltf = @import("gltf.zig");
const obj = @import("obj.zig");

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3 and args.len != 4) {
        std.debug.print("usage: bake <input.gltf|input.glb|input.obj> <output> [depfile]\n", .{});
        return 2;
    }
    const io = init.io;
    const gpa = init.gpa;
    const start = std.Io.Timestamp.now(io, .awake);
    const path = args[1];
    const cwd = std.Io.Dir.cwd();

    const extension = std.fs.path.extension(path);
    var files: []const []const u8 = &.{path};
    const input: bake.Input = if (std.ascii.eqlIgnoreCase(extension, ".obj")) blk: {
        const text = cwd.readFileAlloc(io, path, arena, .unlimited) catch |err| {
            std.debug.print("bake: cannot read {s}: {t}\n", .{ path, err });
            return 1;
        };
        var line: usize = 0;
        const mesh = obj.parse(arena, text, &line) catch |err| {
            std.debug.print("{s}:{d}: {t}\n", .{ path, line, err });
            return 1;
        };
        break :blk .{ .vertices = mesh.vertices, .indices = mesh.indices };
    } else if (std.ascii.eqlIgnoreCase(extension, ".gltf") or std.ascii.eqlIgnoreCase(extension, ".glb")) blk: {
        var detail: []const u8 = "";
        const model = gltf.load(arena, io, cwd, path, &detail) catch |err| {
            std.debug.print("{s}: {s}: {t}\n", .{ path, detail, err });
            return 1;
        };
        files = model.files;
        break :blk model.input;
    } else {
        std.debug.print("bake: {s}: not .gltf, .glb or .obj\n", .{path});
        return 1;
    };

    const result = try bake.bake(gpa, input);
    defer gpa.free(result.blob);
    try cwd.writeFile(io, .{ .sub_path = args[2], .data = result.blob });
    if (args.len == 4) {
        var depfile: std.Io.Writer.Allocating = .init(arena);
        try depfile.writer.print("{s}:", .{escape(arena, args[2])});
        for (files) |f| try depfile.writer.print(" {s}", .{escape(arena, f)});
        try depfile.writer.writeByte('\n');
        try cwd.writeFile(io, .{ .sub_path = args[3], .data = depfile.written() });
    }

    const m = try baked.read(result.blob);
    var coarsest_clusters: usize = 0;
    var coarsest_triangles: usize = 0;
    for (m.clusters) |c| if (c.parent_error == std.math.floatMax(f32)) {
        coarsest_clusters += 1;
        coarsest_triangles += c.triangleCount();
    };
    const seconds = @as(f64, @floatFromInt(start.untilNow(io, .awake).toNanoseconds())) / 1e9;
    const textures = m.texture_data.len + m.textures.len * @sizeOf(baked.Texture);
    // To stdout, which a build keeps quiet; stderr output makes zig build report the step as a failed command.
    var buffer: [512]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    try stdout.interface.print("bake {s}: {d} triangles in, {d} materials, {d} clusters, {d} levels, coarsest form {d} clusters with {d} triangles, {d} bytes ({d} geometry, {d} textures), {d:.2} s\n", .{
        std.fs.path.basename(path), input.indices.len / 3,          m.materials.len, m.clusters.len, result.levels, coarsest_clusters, coarsest_triangles,
        result.blob.len,            result.blob.len - textures, textures,        seconds,
    });
    try stdout.interface.flush();
    return 0;
}

/// `path` as a make rule writes it: spaces escaped.
fn escape(arena: std.mem.Allocator, path: []const u8) []const u8 {
    return std.mem.replaceOwned(u8, arena, path, " ", "\\ ") catch path;
}

test {
    _ = bake;
    _ = obj;
    _ = gltf;
    _ = @import("png.zig");
}
