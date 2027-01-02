const std = @import("std");
const baked = @import("baked");
const light = @import("light");
const bake = @import("bake.zig");

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const args = try init.minimal.args.toSlice(gpa);
    if (args.len < 7) {
        std.debug.print("usage: light X,Y,Z X,Y,Z DETAIL SCENE OUTPUT KEPT NAME=MESH... [--say]\n", .{});
        return 2;
    }
    const say = std.mem.eql(u8, args[args.len - 1], "--say");
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    const start = std.Io.Timestamp.now(io, .awake);
    const written = try cwd.readFileAlloc(io, args[4], gpa, .unlimited);
    const scene: light.Scene = try .read(written);
    var hash: std.crypto.hash.Blake3 = .init(.{});
    hash.update(try cwd.readFileAlloc(io, args[0], gpa, .unlimited));
    for (args[1..4]) |a| hash.update(a);
    hash.update(written);
    var names: std.ArrayList(baked.Mesh) = .empty;
    var all = std.mem.tokenizeScalar(u8, scene.names, 0);
    while (all.next()) |name| {
        const path = for (args[7..]) |a| {
            if (a.len > name.len and a[name.len] == '=' and std.mem.startsWith(u8, a, name)) break a[name.len + 1 ..];
        } else {
            std.debug.print("light: no mesh named {s}\n", .{name});
            return 1;
        };
        const mesh = try cwd.readFileAlloc(io, path, gpa, .unlimited);
        hash.update(mesh);
        try names.append(gpa, try baked.readDetailed(mesh));
    }
    var key: [32]u8 = undefined;
    hash.final(&key);
    if (cwd.readFileAlloc(io, args[6], gpa, .unlimited)) |kept| {
        if (std.mem.cutSuffix(u8, kept, &key)) |whole| {
            try cwd.writeFile(io, .{ .sub_path = args[5], .data = whole });
            return 0;
        }
    } else |_| {}
    const made = try bake.bake(std.heap.smp_allocator, io, scene, names.items, .{ .centre = try vector(args[1]), .half = try vector(args[2]), .detail = try std.fmt.parseFloat(f32, args[3]), .quiet = !say });
    var out: std.Io.Writer.Allocating = .init(gpa);
    try made.write(&out.writer);
    try cwd.writeFile(io, .{ .sub_path = args[5], .data = out.written() });
    try out.writer.writeAll(&key);
    try cwd.writeFile(io, .{ .sub_path = args[6], .data = out.written() });
    if (say) std.debug.print("light: {d:.1} MB in {d:.0} s\n", .{ @as(f64, @floatFromInt(made.points.len * @sizeOf(light.Point) + made.cells.len * 4)) / 1e6, @as(f64, @floatFromInt(start.untilNow(io, .awake).toNanoseconds())) / 1e9 });
    return 0;
}

fn vector(text: []const u8) !light.V {
    var parts = std.mem.splitScalar(u8, text, ',');
    var v: [3]f32 = undefined;
    for (&v) |*x| x.* = try std.fmt.parseFloat(f32, parts.next() orelse return error.InvalidVector);
    return v;
}
