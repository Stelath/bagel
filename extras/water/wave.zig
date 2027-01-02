const std = @import("std");
const breaker = @import("breaker");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const table = try breaker.Table.make(init.arena.allocator(), .{});
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = std.mem.asBytes(table) });
}
