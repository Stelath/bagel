//! Blue-noise points with a minimum spacing, by dart throwing on a grid of cells small enough to hold
//! one point each. Cells are visited in nine interleaved phases so that cells handled at the same time
//! never see each other's points (Wei 2008, "Parallel Poisson disk sampling"); every dart comes from a
//! hash of its cell and pass, so the result is the same on any number of threads.

const std = @import("std");
const noise = @import("noise.zig");
const pool = @import("pool.zig");

pub const empty = std.math.inf(f32);

pub const Layer = struct {
    origin: f32,
    radius: f32,
    cell: f32,
    cols: usize,
    /// One slot per cell, x = `empty` when the cell holds no point. World coordinates.
    points: [][2]f32,

    pub fn deinit(l: Layer, gpa: std.mem.Allocator) void {
        gpa.free(l.points);
    }

    /// True when no point of this layer lies closer than `distance` to (x, z).
    pub fn clear(l: Layer, x: f32, z: f32, distance: f32) bool {
        const reach: i32 = @intFromFloat(@ceil(distance / l.cell));
        const cx: i32 = @intFromFloat((x - l.origin) / l.cell);
        const cz: i32 = @intFromFloat((z - l.origin) / l.cell);
        const cols: i32 = @intCast(l.cols);
        var j = @max(cz - reach, 0);
        while (j <= @min(cz + reach, cols - 1)) : (j += 1) {
            var i = @max(cx - reach, 0);
            while (i <= @min(cx + reach, cols - 1)) : (i += 1) {
                const p = l.points[@intCast(j * cols + i)];
                if (p[0] == empty) continue;
                const dx = p[0] - x;
                const dz = p[1] - z;
                if (dx * dx + dz * dz < distance * distance) return false;
            }
        }
        return true;
    }
};

/// Fills the square from `origin` to `origin + size` on both axes. `accept(context, x, z)` rejects
/// darts where the kind may not stand.
pub fn sample(gpa: std.mem.Allocator, origin: f32, size: f32, radius: f32, seed: u32, passes: u32, context: anytype, comptime accept: fn (@TypeOf(context), f32, f32) bool) !Layer {
    const cell = radius / std.math.sqrt2;
    const cols: usize = @intFromFloat(@ceil(size / cell));
    const layer: Layer = .{ .origin = origin, .radius = radius, .cell = cell, .cols = cols, .points = try gpa.alloc([2]f32, cols * cols) };
    @memset(layer.points, .{ empty, empty });
    const C = @TypeOf(context);
    const Ctx = struct { layer: Layer, size: f32, seed: u32, pass: u32, px: usize, py: usize, user: C };
    for (0..passes) |pass| for (0..9) |phase| {
        const ctx: Ctx = .{ .layer = layer, .size = size, .seed = seed, .pass = @intCast(pass), .px = phase % 3, .py = phase / 3, .user = context };
        pool.forRows((cols - ctx.py + 2) / 3, ctx, struct {
            fn row(c: Ctx, r: usize) void {
                const l = c.layer;
                const cz = c.py + 3 * r;
                var cx = c.px;
                while (cx < l.cols) : (cx += 3) {
                    const index = cz * l.cols + cx;
                    if (l.points[index][0] != empty) continue;
                    const h = noise.hash3(@intCast(index), c.pass, c.seed);
                    const fx = (@as(f32, @floatFromInt(cx)) + noise.unit(h)) * l.cell;
                    const fz = (@as(f32, @floatFromInt(cz)) + noise.unit(noise.mix(h))) * l.cell;
                    if (fx >= c.size or fz >= c.size) continue;
                    const x = fx + l.origin;
                    const z = fz + l.origin;
                    if (!l.clear(x, z, l.radius)) continue;
                    if (!accept(c.user, x, z)) continue;
                    l.points[index] = .{ x, z };
                }
            }
        }.row);
    };
    return layer;
}

test sample {
    const l = try sample(std.testing.allocator, -50, 100, 3, 1, 6, {}, struct {
        fn f(_: void, _: f32, _: f32) bool {
            return true;
        }
    }.f);
    defer l.deinit(std.testing.allocator);
    var count: usize = 0;
    for (l.points, 0..) |p, i| if (p[0] != empty) {
        count += 1;
        for (l.points[i + 1 ..]) |q| if (q[0] != empty) {
            const d = (p[0] - q[0]) * (p[0] - q[0]) + (p[1] - q[1]) * (p[1] - q[1]);
            try std.testing.expect(d >= 9);
        };
    };
    // Close to the packing of maximal Poisson disk sampling, about 0.7 / r^2.
    try std.testing.expect(count > 600 and count < 800);
}
