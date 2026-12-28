//! `plant materials <output folder>`: makes the materials of the plant it is built with, the module `recipe`, each in a
//! folder of its name (`material.write`). `plant mesh <seed> <age> <wilt> <output folder>`: grows
//! one and writes plant.gltf, whose materials have those names. `bagel.makePlant` runs both.

const std = @import("std");
const material = @import("material");
const plant = @import("plant");
const recipe = @import("recipe");
const names = @typeInfo(@TypeOf(recipe.materials)).@"struct".field_names;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) return error.Usage;
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[args.len - 1], .{});
    defer dir.close(init.io);
    if (std.mem.eql(u8, args[1], "materials")) {
        inline for (names) |name| {
            var folder = try dir.createDirPathOpen(init.io, name, .{});
            defer folder.close(init.io);
            const M = @field(recipe.materials, name);
            try material.write(arena, init.io, folder, M, if (@hasDecl(M, "texels")) M.texels else 2048);
        }
        return;
    }
    if (args.len != 6 or !std.mem.eql(u8, args[1], "mesh")) return error.Usage;
    var random: std.Random.DefaultPrng = .init(try std.fmt.parseInt(u64, args[2], 10));
    var p: plant.Plant = try .init(arena, random.random(), recipe.materials);
    p.age = try std.fmt.parseFloat(f32, args[3]);
    p.wilt = try std.fmt.parseFloat(f32, args[4]);
    try recipe.make(&p);
    try p.join(false);
    var sheets: std.ArrayList([]const u8) = .empty;
    inline for (names) |name| if (@hasDecl(@field(recipe.materials, name), "shape")) try sheets.append(arena, name);
    p.mesh.pieces = p.pieces;
    try p.mesh.write(init.io, dir, "plant", sheets.items);
}
