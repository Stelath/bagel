const std = @import("std");
const Source = @import("world.zig").Source;
const list = @import("world_files");

pub fn source(io: std.Io) !Source {
    if (!list.present) {
        std.log.err("this game has no world: name its folder in .world of addGame", .{});
        return error.NoWorld;
    } else if (list.embedded) {
        return .{ .memory = .{ .index = list.index, .height = list.height, .stream = list.stream, .regions = &list.regions, .maps = &list.maps } };
    } else {
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const dir = std.process.executableDirPath(io, &buffer) catch |err| {
            std.log.err("world: cannot find the executable's folder: {t}", .{err});
            return err;
        };
        const sub = std.fmt.bufPrint(buffer[dir..], "{c}world", .{std.fs.path.sep}) catch return error.NameTooLong;
        const path = buffer[0 .. dir + sub.len];
        return .{ .folder = std.Io.Dir.cwd().openDir(io, path, .{}) catch |err| {
            std.log.err("world: cannot open {s}: {t}", .{ path, err });
            return err;
        } };
    }
}
