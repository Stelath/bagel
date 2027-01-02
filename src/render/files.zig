const std = @import("std");
const baked = @import("baked");
const unsupportedTexture = @import("mesh.zig").unsupportedTexture;
const list = @import("baked_meshes");

pub const names: []const []const u8 = list.names;

pub var elsewhere: []const [:0]const u8 = &.{};

pub fn loadLight(io: std.Io, allocator: std.mem.Allocator) ![]const u8 {
    return beside(io, allocator, @import("build_options").name, "light");
}

pub fn loadRig(io: std.Io, allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    return beside(io, allocator, name, "rig");
}

fn beside(io: std.Io, allocator: std.mem.Allocator, name: []const u8, extension: []const u8) ![]const u8 {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const dir = try std.process.executableDirPath(io, &buffer);
    const file = std.fmt.bufPrint(buffer[dir..], "{c}{s}.{s}", .{ std.fs.path.sep, name, extension }) catch return error.NameTooLong;
    return std.Io.Dir.cwd().readFileAlloc(io, buffer[0 .. dir + file.len], allocator, .unlimited);
}

pub fn load(io: std.Io, allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    return loadFrom(io, allocator, name, list.names, list.blobs, "", "baked mesh", ".meshes");
}

pub fn loadGround(io: std.Io, allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    return loadFrom(io, allocator, name, list.ground_names, list.ground_blobs, "ground" ++ std.fs.path.sep_str, "ground set", ".ground");
}

fn loadFrom(io: std.Io, allocator: std.mem.Allocator, name: []const u8, all: []const []const u8, blobs: []const []const u8, folder: []const u8, what: []const u8, field: []const u8) ![]const u8 {
    if (list.embedded) {
        for (all, blobs) |n, blob| if (std.mem.eql(u8, n, name)) {
            try check(name, blob);
            return blob;
        };
        std.log.err("no {s} named '{s}': list it in {s} of addGame", .{ what, name, field });
        return error.UnknownBakedMesh;
    } else {
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const dir = std.process.executableDirPath(io, &buffer) catch |err| {
            std.log.err("{s} '{s}': cannot find the executable's folder: {t}", .{ what, name, err });
            return err;
        };
        const file = std.fmt.bufPrint(buffer[dir..], "{c}{s}{s}.bglm", .{ std.fs.path.sep, folder, name }) catch return error.NameTooLong;
        const path = for (elsewhere) |e| {
            if (e.len > name.len and e[name.len] == '=' and std.mem.startsWith(u8, e, name)) break e[name.len + 1 ..];
        } else buffer[0 .. dir + file.len];
        const blob = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .unlimited) catch |err| {
            std.log.err("{s} '{s}': cannot read {s}: {t}", .{ what, name, path, err });
            return err;
        };
        errdefer allocator.free(blob);
        try check(path, blob);
        return blob;
    }
}

pub fn free(allocator: std.mem.Allocator, blob: []const u8) void {
    if (!list.embedded) allocator.free(blob);
}

fn check(file: []const u8, blob: []const u8) !void {
    const mesh = baked.read(blob) catch |err| {
        switch (err) {
            error.UnsupportedBakedVersion => std.log.err("{s}: baked mesh format version {d}, but this engine reads version {d}: bake it again", .{ file, std.mem.readInt(u32, blob[4..8], .little), baked.version }),
            error.InvalidBakedMesh => std.log.err("{s}: not a baked mesh, or truncated or corrupt", .{file}),
        }
        return err;
    };
    if (unsupportedTexture(mesh)) |i| {
        const t = mesh.textures[i];
        std.log.err("{s}: texture {d} is {d}x{d}, but material textures must be square with a power-of-two side", .{ file, i, t.width, t.height });
        return error.TextureNotSquarePowerOfTwo;
    }
}
