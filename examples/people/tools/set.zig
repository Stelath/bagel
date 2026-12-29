//! `set <output folder>`: where people stand in the example. set.gltf is a piece of ground, and 40 metres along x a room of 4 by
//! 5 metres with a window on its +x side, and another 40 metres on a studio 4 metres high with one
//! window high on its +x side, before whoever stands there: it shows sky alone, as painters have it, and lies small in their eyes.
//! Another 40 on is a white room with a light grey wall behind and `lamp`, a photographer's soft box: an opening in the wall behind
//! whoever looks at them.
const std = @import("std");
const material = @import("material");
const V = @Vector(3, f32);

/// Metres before the eyes, 1.6 above the floor, degrees over them and to the side, and degrees wide as they see it. The nearer it
/// is, the darker the wall behind them beside their faces; the wider, the broader their skin shines and the softer their shade ends.
/// Its colour and power are the overcast sky's (game.zig).
const lamp = .{ .far = 1.8, .up = 10, .side = 14, .wide = 22.5 };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer dir.close(init.io);
    var m: material.Mesh = .{ .gpa = arena };
    try box(&m, "ground", .{ 0, -0.25, 0 }, .{ 60, 0.5, 60 });
    const c = V{ 40, 0, 0 };
    try box(&m, "boards", c + V{ 0, -0.05, 0 }, .{ 4.4, 0.1, 5.4 });
    for ([_][2]V{
        .{ .{ 0, 2.75, 0 }, .{ 4.6, 0.3, 5.6 } },     .{ .{ -2.1, 1.3, 0 }, .{ 0.2, 2.8, 5.4 } },
        .{ .{ 0, 1.3, -2.6 }, .{ 4.4, 2.8, 0.2 } },   .{ .{ 0, 1.3, 2.6 }, .{ 4.4, 2.8, 0.2 } },
        .{ .{ 2.1, 0.4, 0 }, .{ 0.2, 1.0, 5.4 } },    .{ .{ 2.1, 2.5, 0 }, .{ 0.2, 0.5, 5.4 } },
        .{ .{ 2.1, 1.5, -1.6 }, .{ 0.2, 1.6, 2.2 } }, .{ .{ 2.1, 1.5, 2.2 }, .{ 0.2, 1.6, 1.0 } },
    }) |piece| try box(&m, "plaster", c + piece[0], piece[1]);
    const d = V{ 80, 0, 1 };
    for ([_][2]V{
        .{ .{ 0, -0.05, 0 }, .{ 5.2, 0.1, 6 } },    .{ .{ 0, 4.1, 0 }, .{ 5.4, 0.2, 6 } },       .{ .{ 0, 2, -3.1 }, .{ 5.4, 4.2, 0.2 } },
        .{ .{ -2.7, 2, 0 }, .{ 0.2, 4.2, 6 } },     .{ .{ 2.7, 2, -1.35 }, .{ 0.2, 4.2, 3.3 } }, .{ .{ 2.7, 1.05, 1.3 }, .{ 0.2, 2.3, 2 } },
        .{ .{ 2.7, 2, 2.65 }, .{ 0.2, 4.2, 0.7 } }, .{ .{ 0, 2, 3.1 }, .{ 5.4, 4.2, 0.2 } },     .{ .{ 2.7, 4, 1.3 }, .{ 0.2, 0.2, 2 } },
    }, 0..) |piece, i| try box(&m, if (i == 2 or i == 3) "backdrop" else "plaster", d + piece[0], piece[1]);
    const e = V{ 120, 0, 0 };
    const rad = std.math.rad_per_deg;
    const level = lamp.far * @cos(lamp.up * rad);
    const x = 0.1 + level * @cos(lamp.side * rad);
    const y = 1.6 + lamp.far * @sin(lamp.up * rad);
    const z = level * @sin(lamp.side * rad);
    // Seen aslant it looks narrower.
    const half = lamp.far * @tan(0.5 * lamp.wide * rad) / @sqrt((x - 0.1) / lamp.far);
    for ([_][2]V{
        .{ .{ -1.4, 0, -2.6 }, .{ -1.2, 4.4, 2.6 } },                  .{ .{ -1.4, -0.1, -2.8 }, .{ x, 0, 2.8 } },
        .{ .{ -1.4, 4.4, -2.8 }, .{ x, 4.6, 2.8 } },                   .{ .{ -1.4, -0.1, -2.8 }, .{ x, 4.6, -2.6 } },
        .{ .{ -1.4, -0.1, 2.6 }, .{ x, 4.6, 2.8 } },                   .{ .{ x, -0.1, -2.8 }, .{ x + 0.05, 4.6, z - half } },
        .{ .{ x, -0.1, z + half }, .{ x + 0.05, 4.6, 2.8 } },          .{ .{ x, -0.1, z - half }, .{ x + 0.05, y - half, z + half } },
        .{ .{ x, y + half, z - half }, .{ x + 0.05, 4.6, z + half } },
    }, 0..) |ends, i| try box(&m, if (i == 0) "grey_wall" else "white_wall", e + (ends[0] + ends[1]) * @as(V, @splat(0.5)), ends[1] - ends[0]);
    // Clip the four corners at the diffuser to make an octagonal softbox.
    const cut = (@sqrt(2.0) - 1) * half;
    for ([_]f32{ -1, 1 }) |a| for ([_]f32{ -1, 1 }) |b| {
        const n = V{ -1, 0, 0 };
        const corner = try m.vertex(e + V{ x, y + a * half, z + b * half }, n, .{ 0, 0 });
        const top = try m.vertex(e + V{ x, y + a * cut, z + b * half }, n, .{ half - cut, 0 });
        const side = try m.vertex(e + V{ x, y + a * half, z + b * cut }, n, .{ 0, half - cut });
        try m.triangle("white_wall", if (a == b) .{ corner, side, top } else .{ corner, top, side });
    };
    try m.write(init.io, dir, "set", &.{});
}

/// Its images in metres on every side.
fn box(m: *material.Mesh, name: []const u8, at: V, size: V) !void {
    for (0..6) |f| {
        const k = f / 2;
        const sign: f32 = if (f % 2 == 0) 1 else -1;
        var n: [3]f32 = @splat(0);
        n[k] = sign;
        const u = (k + 1) % 3;
        const v = (k + 2) % 3;
        var c: [4]u32 = undefined;
        for (&c, [_][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } }) |*to, s| {
            var p: [3]f32 = undefined;
            const half: [3]f32 = size * @as(V, @splat(0.5));
            p[k] = sign * half[k];
            p[u] = sign * s[0] * half[u];
            p[v] = s[1] * half[v];
            to.* = try m.vertex(@as(V, p) + at, n, .{ p[u], p[v] });
        }
        try m.triangle(name, .{ c[0], c[1], c[2] });
        try m.triangle(name, .{ c[0], c[2], c[3] });
    }
}
