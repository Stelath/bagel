//! Patterns that repeat with the tile: gradient noise and cells. Sizes are in metres, rounded so that a whole number of
//! them fits the tile. Only the seed picks the pattern, so the same call always gives the same one.

const std = @import("std");
const field = @import("field.zig");
const Grid = field.Grid;
const Field = field.Field;

pub const Noise = struct {
    /// Metres from one bump to the next, across the tile and down it. Unequal for streaks and fibres.
    size: [2]f32,
    seed: u32,
    /// How many layers, each twice as fine as the one before. Those too fine for the texels are left out.
    octaves: u32 = 1,
    /// Each layer's strength next to the one before.
    gain: f32 = 0.5,
};

/// Smooth random bumps of mean 0 and standard deviation 1.
pub fn noise(g: Grid, n: Noise) !Field {
    const out = try g.gpa.alloc(f32, g.side * g.side);
    @memset(out, 0);
    var period = [2]u32{ repeats(g.size[0], n.size[0]), repeats(g.size[1], n.size[1]) };
    var strength: f32 = 1;
    for (0..n.octaves) |o| {
        // Below two texels a bump there is nothing left to draw.
        if (o > 0 and @max(period[0], period[1]) * 2 > g.side) break;
        for (0..g.side) |y| for (out[y * g.side ..][0..g.side], 0..) |*t, x| {
            t.* += strength * gradient(.{ at(x, g.side, period[0]), at(y, g.side, period[1]) }, period, n.seed +% @as(u32, @intCast(o)) *% 7919);
        };
        strength *= n.gain;
        period = .{ period[0] * 2, period[1] * 2 };
    }
    field.normalize(out);
    return out;
}

pub const CellShape = struct {
    /// Metres from one cell to the next, across the tile and down it.
    size: [2]f32,
    seed: u32,
    /// 0 for cells all alike in rows, 1 for pieces of every shape.
    jitter: f32 = 1,
    /// Moves the cells' borders, so that they are not straight.
    bend: ?field.Bend = null,
};

/// The tile broken into irregular pieces, as plates, scales, stones or cracked mud. The three fields describe the
/// piece each texel lies in.
pub const Cells = struct {
    /// 0 on the border with the next piece, growing inwards to about 1.
    edge: Field,
    /// A random number for the piece, 0 to 1.
    id: Field,
    /// A flat slope across the piece in a direction of its own, about -1 to 1 and 0 at its middle.
    tilt: Field,
};

pub fn cells(g: Grid, c: CellShape) !Cells {
    const out: Cells = .{ .edge = try g.field(), .id = try g.field(), .tilt = try g.field() };
    const period = [2]u32{ repeats(g.size[0], c.size[0]), repeats(g.size[1], c.size[1]) };
    for (0..g.side) |y| for (0..g.side) |x| {
        const i = y * g.side + x;
        var p = [2]f32{ at(x, g.side, period[0]), at(y, g.side, period[1]) };
        if (c.bend) |b| {
            p[0] += b.x[i] / g.size[0] * @as(f32, @floatFromInt(period[0]));
            p[1] += b.y[i] / g.size[1] * @as(f32, @floatFromInt(period[1]));
        }
        const base = [2]f32{ @floor(p[0]), @floor(p[1]) };
        var near: f32 = std.math.inf(f32);
        var key: u32 = 0;
        var middles: [9][2]f32 = undefined;
        var from: [2]f32 = undefined;
        for (&middles, 0..) |*to, k| {
            const corner = [2]f32{ base[0] + @as(f32, @floatFromInt(k % 3)) - 1, base[1] + @as(f32, @floatFromInt(k / 3)) - 1 };
            const h = hash(wrap(corner[0], period[0]), wrap(corner[1], period[1]), c.seed);
            to.* = .{ corner[0] + 0.5 + 0.8 * c.jitter * (unit(h) - 0.5) - p[0], corner[1] + 0.5 + 0.8 * c.jitter * (unit(scramble(h +% 1)) - 0.5) - p[1] };
            const d = to[0] * to[0] + to[1] * to[1];
            if (d < near) {
                near = d;
                key = h;
                from = to.*;
            }
        }
        // To the line halfway to each other middle: the difference of the two distances would leave pits where middles
        // lie close together.
        var edge: f32 = 1;
        for (middles) |to| {
            const apart = [2]f32{ to[0] - from[0], to[1] - from[1] };
            const d = @sqrt(apart[0] * apart[0] + apart[1] * apart[1]);
            if (d > 1e-5) edge = @min(edge, (to[0] * to[0] + to[1] * to[1] - near) / d);
        }
        const turn = std.math.tau * unit(scramble(key +% 2));
        out.edge[i] = edge;
        out.id[i] = unit(scramble(key +% 3));
        out.tilt[i] = -(from[0] * @cos(turn) + from[1] * @sin(turn));
    };
    return out;
}

pub fn repeats(tile: f32, size: f32) u32 {
    return @intFromFloat(@max(1, @round(tile / size)));
}

/// The middle of texel `i` of `side`, in cells of which `period` make the tile.
pub fn at(i: usize, side: usize, period: u32) f32 {
    return (@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(side)) * @as(f32, @floatFromInt(period));
}

/// Perlin's gradient noise, repeating every `period` cells.
fn gradient(p: [2]f32, period: [2]u32, seed: u32) f32 {
    const x = @floor(p[0]);
    const y = @floor(p[1]);
    const f = [2]f32{ p[0] - x, p[1] - y };
    const s = [2]f32{ fade(f[0]), fade(f[1]) };
    var corners: [4]f32 = undefined;
    for (&corners, 0..) |*c, k| {
        const dx: f32 = @floatFromInt(k % 2);
        const dy: f32 = @floatFromInt(k / 2);
        const way = ways[hash(wrap(x + dx, period[0]), wrap(y + dy, period[1]), seed) >> 26];
        c.* = way[0] * (f[0] - dx) + way[1] * (f[1] - dy);
    }
    const top = corners[0] + (corners[1] - corners[0]) * s[0];
    const bottom = corners[2] + (corners[3] - corners[2]) * s[0];
    return top + (bottom - top) * s[1];
}

const ways = blk: {
    @setEvalBranchQuota(10_000);
    var w: [64][2]f32 = undefined;
    for (&w, 0..) |*v, i| {
        const turn = std.math.tau * @as(f32, i) / 64.0;
        v.* = .{ @cos(turn), @sin(turn) };
    }
    break :blk w;
};

fn fade(t: f32) f32 {
    return t * t * t * (t * (t * 6 - 15) + 10);
}

pub fn wrap(x: f32, period: u32) u32 {
    return @intCast(@mod(@as(i32, @intFromFloat(x)), @as(i32, @intCast(period))));
}

pub fn hash(x: u32, y: u32, seed: u32) u32 {
    return scramble(x *% 0x8da6b343 ^ scramble(y *% 0xd8163841 ^ scramble(seed *% 0xcb1ab31f)));
}

pub fn scramble(x: u32) u32 {
    var h = x;
    h ^= h >> 16;
    h *%= 0x85ebca6b;
    h ^= h >> 13;
    h *%= 0xc2b2ae35;
    return h ^ (h >> 16);
}

/// 0 to 1.
pub fn unit(h: u32) f32 {
    return @as(f32, @floatFromInt(h >> 8)) / (1 << 24);
}
