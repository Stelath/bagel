//! `material <texels> <output folder>`: makes the material it is built with, the module `recipe`, and writes color.png,
//! normal.png, roughness.png and height.png, metal.png and finish.png where it has some, and material.json, a
//! `baked.Made`. `bagel.makeMaterial` runs it.

const std = @import("std");
const baked = @import("baked");
const material = @import("material");
const recipe = @import("recipe");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) return error.Usage;
    var about: baked.Made = .{ .size = recipe.size, .finish = if (@hasDecl(recipe, "finish")) recipe.finish else .{} };
    if (!about.finish.valid()) return error.InvalidFinish;
    const m: material.Maker = .{ .gpa = arena, .side = try std.fmt.parseInt(u32, args[1], 10), .size = recipe.size };
    const made = try material.images(m, try recipe.make(m));
    about.relief = made.relief;
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[2], .{});
    defer dir.close(init.io);
    try dir.writeFile(init.io, .{ .sub_path = "height.png", .data = try material.png16(arena, made.height) });
    inline for (.{ "color", "normal", "roughness", "metal", "finish" }) |name| {
        if (@as(?[]u8, @field(made, name))) |image| try dir.writeFile(init.io, .{ .sub_path = name ++ ".png", .data = try material.png(arena, image) });
    }
    try dir.writeFile(init.io, .{ .sub_path = "material.json", .data = try std.json.Stringify.valueAlloc(arena, about, .{}) });
}
