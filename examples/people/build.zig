const std = @import("std");
const bagel = @import("bagel");

pub fn build(b: *std.Build) void {
    const name = b.option([]const u8, "look", "Who to show: a file in looks/, without .zig (default: first)") orelse "first";
    const model = b.option([]const u8, "model", "The folder with the head model's files, an absolute path (docs/people.md)") orelse return b.default_step.dependOn(&b.addFail("say where the head model is with -Dmodel=FOLDER: docs/people.md").step);
    const texels = b.option(u32, "texels", "Texels along each side of the face's textures, a power of two (default: 4096)") orelse 4096;
    const someone = bagel.makePerson(b, "someone", b.path(b.fmt("looks/{s}.zig", .{name})), .{ .cwd_relative = model }, texels);
    bagel.addGame(b, .{ .name = "people", .root = b.path("game.zig"), .use = &.{bagel.layered}, .meshes = &.{someone} });
}
