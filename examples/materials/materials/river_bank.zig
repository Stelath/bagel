//! The same river's gravel with its larger stones as shapes of their own, whole and undercut, half in the small ones: here is
//! the small gravel they lie on, and how they lie. Their own image is river_bank_stones.zig.

const std = @import("std");
const material = @import("material");
const gravel = @import("river_gravel.zig");

pub const size = gravel.size;
pub const finish = gravel.finish;

pub fn make(m: material.Maker) !material.Surface {
    const out = try gravel.bed(m);
    try gravel.stones(m, out, &.{
        .{ .count = 6000, .long = .{ 0.016, 0.036 }, .sunk = 0.8, .worn = .{ 0.15, 0.9 }, .perch = 0.01 },
        .{ .count = 26000, .long = .{ 0.007, 0.017 }, .sunk = 0.45, .perch = 0.002 },
        .{ .count = 70000, .long = .{ 0.0028, 0.0070 }, .sunk = 0.3, .perch = 0.0005 },
    }, 1);
    try gravel.silt(m, out, 0.3);
    return out;
}

/// The stones with a shape of their own, as many as their image has room for: the large ones in half of it, some in a
/// quarter and many in the last.
pub const count = large + middling + 64;
const large = 8;
const middling = 16;

/// The square of the image that is stone `k`'s: its left, its top and its side.
pub fn cell(k: u32) [3]f32 {
    // In sixteenths of the image: its left, its top and its side.
    const at: [3]u32 = if (k < large) .{ 4 * (k % 4), 4 * (k / 4), 4 } else if (k < large + middling) .{ 2 * ((k - large) % 8), 8 + 2 * ((k - large) / 8), 2 } else .{ (k - large - middling) % 16, 12 + (k - large - middling) / 16, 1 };
    return .{ @as(f32, @floatFromInt(at[0])) / 16, @as(f32, @floatFromInt(at[1])) / 16, @as(f32, @floatFromInt(at[2])) / 16 };
}

pub fn stone(k: u32) struct { material.Body, gravel.Stone } {
    var random: std.Random.DefaultPrng = .init(700 + k);
    const long: [2]f32 = if (k < large) .{ 0.15, 0.38 } else if (k < large + middling) .{ 0.07, 0.16 } else .{ 0.032, 0.080 };
    const both = gravel.form(random.random(), .{ .count = 1, .long = long, .worn = .{ 0.05, 0.88 } });
    return .{ both[0], both[1] };
}

/// Lets them fall on the finished ground, large before small, and adds them to `mesh`, once for each place `by` of the tile's
/// corner, where they lie `within` metres of the mesh's middle.
pub fn strew(m: material.Maker, height: material.Field, mesh: *material.Mesh, by: []const material.space.V, within: f32) !void {
    var pile: material.Pile = try .init(m, try m.gpa.dupe(f32, height));
    var random: std.Random.DefaultPrng = .init(77);
    const r = random.random();
    // A flood sorts them: here they lie close, there the grit shows.
    const close = try m.noise(.{ .size = .{ 0.55, 0.40 }, .seed = 78, .octaves = 2 });
    // How many, and which of them: from, and up to.
    for ([_][3]u32{ .{ 26, 0, large }, .{ 420, large, large + middling }, .{ 2300, large + middling, count }, .{ 170, large, count } }, 0..) |fall, k| for (0..fall[0]) |_| {
        const which = r.intRangeLessThan(u32, fall[1], fall[2]);
        const body = stone(which)[0];
        const long = 2 * body.half[0];
        const at: [2]f32 = .{ r.float(f32) * m.size[0], r.float(f32) * m.size[1] };
        if (k != 0 and r.float(f32) > material.smooth(-1.3, 0.7, m.sample(close, at))) continue;
        // The last lie as they were thrown up, on the others.
        const id = try pile.stone(body, .{
            .at = at,
            .turn = std.math.tau * r.float(f32),
            .roam = 0.8 * long,
            .tries = 8,
            .sunk = if (k == 3) 0.25 * r.float(f32) else if (k == 0) 0.9 + 0.7 * r.float(f32) else 0.85 + 0.75 * r.float(f32),
            .perch = if (k == 3) 0.5 else 0.06,
        }) orelse continue;
        const lie = pile.lies.items[id];
        for (by) |to| if (@max(@abs(lie.at[0] + to[0]), @abs(lie.at[1] + to[2])) < within - body.half[0]) {
            try material.Solid.init(body).raise(mesh, "stones", lie, to, cell(which), if (long > 0.12) 96 else if (long > 0.06) 40 else 28);
        };
    };
}
