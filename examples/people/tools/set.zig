//! `set <output folder>`: where people stand in the example. set.gltf is a piece of ground, and 40 metres along x a room of 4 by
//! 5 metres with a window on its +x side, and another 40 metres on a studio 4 metres high with one
//! window high on its +x side, before whoever stands there: it shows sky alone, as painters have it, and lies small in their eyes.
//! Another 40 on is a room with a light grey wall, a dark floor and one window before it, 18 degrees wide from where they stand and
//! 31 above their eyes to one side of whoever looks at them: a photographer's soft box, whose light the white walls send back into
//! the shade.
const std = @import("std");
const material = @import("material");
const V = @Vector(3, f32);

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
    for ([_][2]V{
        .{ .{ -1.3, 2.2, 0 }, .{ 0.2, 4.6, 5.6 } },
        .{ .{ 1.1, -0.05, 0 }, .{ 5, 0.1, 5.6 } },
        .{ .{ 1.1, 4.5, 0 }, .{ 5, 0.2, 5.6 } },
        .{ .{ 1.1, 2.2, -2.7 }, .{ 5, 4.6, 0.2 } },
        .{ .{ 1.1, 2.2, 2.7 }, .{ 5, 4.6, 0.2 } },
        .{ .{ 3.5, 2.2, -1.13 }, .{ 0.2, 4.6, 3.34 } },
        .{ .{ 3.5, 2.2, 2.31 }, .{ 0.2, 4.6, 0.98 } },
        .{ .{ 3.5, 1.48, 1.18 }, .{ 0.2, 3.16, 1.28 } },
        .{ .{ 3.5, 4.42, 1.18 }, .{ 0.2, 0.16, 1.28 } },
    }, 0..) |piece, i| try box(&m, switch (i) {
        0 => "grey_wall",
        1 => "backdrop",
        else => "white_wall",
    }, e + piece[0], piece[1]);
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
