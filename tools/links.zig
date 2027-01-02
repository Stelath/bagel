const std = @import("std");

const Folder = struct { name: []const u8, may: []const []const u8 = &.{} };
const folders = [_]Folder{
    .{ .name = "math" },
    .{ .name = "world" },
    .{ .name = "audio" },
    .{ .name = "platform" },
    .{ .name = "entry" },
    .{ .name = "gpu", .may = &.{ "gpu.zig", "steps.zig" } },
    .{ .name = "render", .may = &.{ "world", "gpu.zig", "steps.zig" } },
};

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const args = try init.minimal.args.toSlice(gpa);
    const src = try std.Io.Dir.cwd().openDir(init.io, args[1], .{ .iterate = true });
    var files = try src.walk(gpa);
    var bad: u8 = 0;
    while (try files.next(init.io)) |file| {
        if (file.kind != .file or !std.mem.endsWith(u8, file.path, ".zig")) continue;
        const here = std.fs.path.dirname(file.path) orelse continue;
        const folder = for (folders) |f| {
            if (std.mem.eql(u8, f.name, first(file.path))) break f;
        } else {
            std.debug.print("src/{s} is in a folder that tools/links.zig does not list. Add it there with what it may import.\n", .{file.path});
            bad = 1;
            continue;
        };
        var imports = std.mem.splitSequence(u8, try src.readFileAlloc(init.io, file.path, gpa, .unlimited), "@import(\"");
        _ = imports.next();
        while (imports.next()) |after| {
            const target = std.mem.sliceTo(after, '"');
            if (!std.mem.endsWith(u8, target, ".zig")) continue;
            const to = first(try std.fs.path.resolveAlloc(gpa, &.{ here, target }));
            if (std.mem.eql(u8, to, folder.name)) continue;
            for (folder.may) |m| {
                if (std.mem.eql(u8, to, m)) break;
            } else {
                std.debug.print("src/{s} imports {s}. Files in src/{s} may not: move what both need into {s}, or pass the value in.\n", .{ file.path, target, folder.name, folder.name });
                bad = 1;
            }
        }
    }
    return bad;
}

fn first(path: []const u8) []const u8 {
    return path[0 .. std.mem.indexOfAny(u8, path, "/\\") orelse path.len];
}
