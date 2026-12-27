//! `board <output folder>`: a surfer's board, white and without a mark, as glTF: its nose at the origin, the rest behind that along z, y up.
//! Varnished, with wax on its deck where he stands, which ends in a ragged line.
const std = @import("std");
const material = @import("material");
const shape = @import("board");
const V = material.space.V;

const across = 144;
const down = 640;
/// Metres that its materials repeat after, both alike.
const tile = 0.4;

/// Round it, `u` 0 to 1 (the upper 0.75 is the deck, from its right to its left), `v` from nose to tail.
fn at(u: f32, v: f32) V {
    const t = shape.long * std.math.pow(f32, std.math.clamp(v, 0, 1), 1.3);
    const w = @mod(u, 1);
    if (w <= 0.75) {
        const x = shape.halfWide(t) * @cos(std.math.pi * w / 0.75);
        return .{ x, shape.deck(x, t), t };
    }
    const x = -shape.halfWide(t) * @cos(std.math.pi * (w - 0.75) / 0.25);
    return .{ x, shape.rises(t) - shape.half(x, t), t };
}

/// Whether wax lies on the deck there: where he stands, to a ragged edge. `wild` is -1 to 1 by chance.
fn waxed(p: V, wild: f32) bool {
    const out = @abs(p[0]) / shape.halfWide(p[2]);
    return p[2] + 0.05 * wild > 0.46 and out + 0.08 * wild < 0.86 and p[1] > shape.rises(p[2]);
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer dir.close(init.io);
    var mesh: material.Mesh = .{ .gpa = arena };
    for (0..down + 1) |y| for (0..across + 1) |x| {
        const u = @as(f32, @floatFromInt(x % across)) / across;
        const v = @as(f32, @floatFromInt(y)) / down;
        const p = at(u, v);
        const low = @max(v, 0.01);
        const n = material.space.cross(at(u + 0.002, low) - at(u - 0.002, low), at(u, low + 0.001) - at(u, low - 0.001));
        _ = try mesh.vertex(p, n, .{ p[0] / tile, p[2] / tile });
    };
    var random: std.Random.DefaultPrng = .init(5);
    // Chance in patches some centimetres wide, and in each cell a little of its own.
    var wild: [64][32]f32 = undefined;
    for (&wild) |*row| for (row) |*w| {
        w.* = 2 * random.random().float(f32) - 1;
    };
    for (0..down) |y| for (0..across) |x| {
        const p = at((@as(f32, @floatFromInt(x)) + 0.5) / across, (@as(f32, @floatFromInt(y)) + 0.5) / down);
        const w = 0.75 * wild[@intFromFloat(p[2] / 0.03)][@intFromFloat((p[0] + 0.3) / 0.03)] + 0.25 * (2 * random.random().float(f32) - 1);
        try mesh.cell(if (waxed(p, w)) "wax" else "varnish", 0, across, @intCast(x), @intCast(y));
    };
    // The strip of wood down its middle, over the deck by more than the baked mesh is off.
    const first: u32 = @intCast(mesh.positions.items.len);
    for (0..201) |y| for ([_]f32{ -0.002, 0.002 }) |x| {
        const t = 0.02 + (shape.long - 0.04) * @as(f32, @floatFromInt(y)) / 200;
        _ = try mesh.vertex(.{ x, shape.deck(x, t) + 0.0015, t }, .{ 0, 1, 0 }, .{ t / tile, x / tile });
    };
    for (0..200) |y| try mesh.cell("stringer", first, 1, 0, @intCast(y));
    try mesh.write(init.io, dir, "board", &.{"stringer"});
}
