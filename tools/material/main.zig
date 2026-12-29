//! `material <texels> <output folder>`: makes the material it is built with, the module `recipe`, and writes it
//! (`material.write`). `bagel.makeMaterial` runs it.

const std = @import("std");
const material = @import("material");
const recipe = @import("recipe");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) return error.Usage;
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[2], .{});
    defer dir.close(init.io);
    try material.write(arena, init.io, dir, recipe, try std.fmt.parseInt(u32, args[1], 10));
}
