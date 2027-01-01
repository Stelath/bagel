const std = @import("std");
const Bend = @import("field.zig").Bend;
const Maker = @import("maker.zig").Maker;
const Field = @import("maker.zig").Field;

pub const Noise = struct {
    size: [2]f32,
    seed: u32,
    octaves: u32 = 1,
    gain: f32 = 0.5,
};

pub fn noise(m: Maker, n: Noise) !Field {
    const out = try m.field();
    @memset(out, 0);
    var period = [2]u32{ repeats(m.size[0], n.size[0]), repeats(m.size[1], n.size[1]) };
    var strength: f32 = 1;
    var drawn: f32 = 0;
    var asked: f32 = 0;
    for (0..n.octaves) |o| {
        asked += strength * strength;
        const fine = @as(f32, @floatFromInt(m.side)) / @as(f32, @floatFromInt(@max(period[0], period[1])));
        const seen = strength * std.math.clamp(fine - 1, 0, 1);
        const seed = n.seed +% @as(u32, @intCast(o)) *% 7919;
        const move = [2]f32{ unit(scramble(seed +% 1)), unit(scramble(seed +% 2)) };
        if (seen > 0) for (0..m.side) |y| for (out[y * m.side ..][0..m.side], 0..) |*t, x| {
            t.* += seen * gradient(.{ at(x, m.side, period[0]) + move[0], at(y, m.side, period[1]) + move[1] }, period, seed);
        };
        drawn += seen * seen;
        strength *= n.gain;
        period = .{ period[0] * 2, period[1] * 2 };
    }
    var sum: f64 = 0;
    var squares: f64 = 0;
    for (out) |v| {
        sum += v;
        squares += @as(f64, v) * v;
    }
    const count: f64 = @floatFromInt(out.len);
    const mean: f32 = @floatCast(sum / count);
    const spread: f32 = @floatCast(@sqrt(@max(squares / count - (sum / count) * (sum / count), 0)));
    const by = if (spread > 1e-6) @sqrt(drawn / asked) / spread else 0;
    for (out) |*v| v.* = (v.* - mean) * by;
    return out;
}

pub const CellShape = struct {
    size: [2]f32,
    seed: u32,
    jitter: f32 = 1,
    bend: ?Bend = null,
};

pub const Cells = struct {
    inside: Field,
    id: Field,
    tilt: Field,
};

pub fn cells(m: Maker, c: CellShape) !Cells {
    const out: Cells = .{ .inside = try m.field(), .id = try m.field(), .tilt = try m.field() };
    const period = [2]u32{ repeats(m.size[0], c.size[0]), repeats(m.size[1], c.size[1]) };
    for (0..m.side) |y| for (0..m.side) |x| {
        const i = y * m.side + x;
        var p = [2]f32{ at(x, m.side, period[0]), at(y, m.side, period[1]) };
        if (c.bend) |b| {
            p[0] += b.x[i] / m.size[0] * @as(f32, @floatFromInt(period[0]));
            p[1] += b.y[i] / m.size[1] * @as(f32, @floatFromInt(period[1]));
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
        var edge: f32 = 1;
        for (middles) |to| {
            const apart = [2]f32{ to[0] - from[0], to[1] - from[1] };
            const d = @sqrt(apart[0] * apart[0] + apart[1] * apart[1]);
            if (d > 1e-5) edge = @min(edge, (to[0] * to[0] + to[1] * to[1] - near) / d);
        }
        const turn = std.math.tau * unit(scramble(key +% 2));
        out.inside[i] = edge;
        out.id[i] = unit(scramble(key +% 3));
        out.tilt[i] = -(from[0] * @cos(turn) + from[1] * @sin(turn));
    };
    return out;
}

pub fn repeats(tile: f32, size: f32) u32 {
    return @intFromFloat(@max(1, @round(tile / size)));
}

pub fn at(i: usize, side: usize, period: u32) f32 {
    return (@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(side)) * @as(f32, @floatFromInt(period));
}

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

pub fn unit(h: u32) f32 {
    return @as(f32, @floatFromInt(h >> 8)) / (1 << 24);
}
