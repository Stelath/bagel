//! `material <texels> <output folder>`: makes the material it is built with, the module `recipe`, and writes color.png,
//! normal.png, roughness.png and height.png, and metal.png where it has some. `bagel.makeMaterial` runs it.

const std = @import("std");
const material = @import("material");
const recipe = @import("recipe");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) return error.Usage;
    const m: material.Maker = .init(arena, try std.fmt.parseInt(u32, args[1], 10), recipe.size);
    const made = try material.images(m.grid, try recipe.make(m));
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[2], .{});
    defer dir.close(init.io);
    inline for (.{ "color", "normal", "roughness", "height" }) |name|
        try dir.writeFile(init.io, .{ .sub_path = name ++ ".png", .data = try material.png(arena, @field(made, name)) });
    if (made.metal) |metal| try dir.writeFile(init.io, .{ .sub_path = "metal.png", .data = try material.png(arena, metal) });
}
