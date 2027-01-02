const std = @import("std");
const field = @import("field.zig");
const random = @import("noise.zig");
const Maker = @import("maker.zig").Maker;
const Field = @import("maker.zig").Field;

pub const TileShape = struct {
    size: [2]f32,
    seed: u32,
    shift: f32 = 0,
    lay: enum {
        rows,
        herringbone,
        hexagons,
    } = .rows,
    bend: ?field.Bend = null,
};

pub const Tiles = struct {
    edge: Field,
    id: Field,
    tilt: Field,
    down: Field,
};

pub fn tiles(m: Maker, t: TileShape) !Tiles {
    const out: Tiles = .{ .edge = try m.field(), .id = try m.field(), .tilt = try m.field(), .down = try m.field() };
    std.debug.assert(t.shift == 0 or t.lay == .rows);
    switch (t.lay) {
        .rows => {},
        .herringbone => return herringbone(m, t, out),
        .hexagons => return hexagons(m, t, out),
    }
    @memset(out.down, 0);
    const across = random.repeats(m.size[0], t.size[0]);
    const down = rows(random.repeats(m.size[1], t.size[1]), t.shift);
    const size = [2]f32{ m.size[0] / @as(f32, @floatFromInt(across)), m.size[1] / @as(f32, @floatFromInt(down)) };
    const round = @round(t.shift * @as(f32, @floatFromInt(down)));
    const shift = round / @as(f32, @floatFromInt(down));
    for (0..m.side) |y| for (0..m.side) |x| {
        const i = y * m.side + x;
        var p = [2]f32{ random.at(x, m.side, across), random.at(y, m.side, down) };
        if (t.bend) |b| {
            p[0] += b.x[i] / size[0];
            p[1] += b.y[i] / size[1];
        }
        const row = @floor(p[1]);
        const along = p[0] - shift * row;
        const column = @floor(along);
        const in = [2]f32{ along - column, p[1] - row };
        const turns = @floor(row / @as(f32, @floatFromInt(down))) * round;
        const h = random.hash(random.wrap(column + turns, across), random.wrap(row, down), t.seed);
        out.edge[i] = @min(@min(in[0], 1 - in[0]) * size[0], @min(in[1], 1 - in[1]) * size[1]);
        out.id[i] = random.unit(h);
        out.tilt[i] = slope(h, 2 * in[0] - 1, 2 * in[1] - 1);
    };
    return out;
}

fn rows(want: u32, shift: f32) u32 {
    var best = want;
    var least = std.math.inf(f32);
    for (@max(want / 2, 1)..2 * want + 1) |n| {
        const all = shift * @as(f32, @floatFromInt(n));
        const off = @abs(all - @round(all)) + 0.1 * @abs(@log(@as(f32, @floatFromInt(n)) / @as(f32, @floatFromInt(want))));
        if (off < least) {
            least = off;
            best = @intCast(n);
        }
    }
    return best;
}

fn slope(h: u32, x: f32, y: f32) f32 {
    const turn = std.math.tau * random.unit(random.scramble(h +% 1));
    return x * @cos(turn) + y * @sin(turn);
}

fn herringbone(m: Maker, t: TileShape, out: Tiles) Tiles {
    const n = @max(@round(t.size[0] / t.size[1]), 1);
    const whole: u32 = @intFromFloat(2 * n);
    const count = [2]u32{ random.repeats(m.size[0], 2 * n * t.size[1]) * whole, random.repeats(m.size[1], 2 * n * t.size[1]) * whole };
    const size = [2]f32{ m.size[0] / @as(f32, @floatFromInt(count[0])), m.size[1] / @as(f32, @floatFromInt(count[1])) };
    for (0..m.side) |y| for (0..m.side) |x| {
        const i = y * m.side + x;
        var p = [2]f32{ random.at(x, m.side, count[0]), random.at(y, m.side, count[1]) };
        if (t.bend) |b| {
            p[0] += b.x[i] / size[0];
            p[1] += b.y[i] / size[1];
        }
        var first = [2]f32{ @floor(p[0]), @floor(p[1]) };
        const k = @mod(first[0] - first[1], 2 * n);
        const down = k >= n;
        if (down) first[1] -= 2 * n - 1 - k else first[0] -= k;
        const long = [2]f32{ if (down) 1 else n, if (down) n else 1 };
        const in = [2]f32{ p[0] - first[0], p[1] - first[1] };
        const h = random.hash(random.wrap(first[0], count[0]), random.wrap(first[1], count[1]), t.seed +% @intFromBool(down));
        out.edge[i] = @min(@min(in[0], long[0] - in[0]) * size[0], @min(in[1], long[1] - in[1]) * size[1]);
        out.id[i] = random.unit(h);
        out.tilt[i] = slope(h, 2 * in[0] / long[0] - 1, 2 * in[1] / long[1] - 1);
        out.down[i] = @floatFromInt(@intFromBool(down));
    };
    return out;
}

fn hexagons(m: Maker, t: TileShape, out: Tiles) Tiles {
    const across = random.repeats(m.size[0], t.size[0]);
    const down = random.repeats(m.size[1], t.size[1] * 2) * 2;
    const size = [2]f32{ m.size[0] / @as(f32, @floatFromInt(across)), m.size[1] / @as(f32, @floatFromInt(down)) };
    @memset(out.down, 0);
    for (0..m.side) |y| for (0..m.side) |x| {
        const i = y * m.side + x;
        var p = [2]f32{ random.at(x, m.side, across), random.at(y, m.side, down) };
        if (t.bend) |b| {
            p[0] += b.x[i] / size[0];
            p[1] += b.y[i] / size[1];
        }
        var near: [2]f32 = undefined;
        var from: [2]f32 = undefined;
        var least = std.math.inf(f32);
        var edge = std.math.inf(f32);
        for (0..2) |pass| for (0..5) |a| for (0..5) |b| {
            const row = @floor(p[1]) + @as(f32, @floatFromInt(a)) - 2;
            const middle = [2]f32{ @floor(p[0]) + @as(f32, @floatFromInt(b)) - 2 + 0.5 * @mod(row, 2), row };
            const to = [2]f32{ (middle[0] - p[0]) * size[0], (middle[1] - p[1]) * size[1] };
            if (pass == 0) {
                const d = to[0] * to[0] + to[1] * to[1];
                if (d < least) {
                    least = d;
                    near = middle;
                    from = to;
                }
            } else {
                const way = [2]f32{ to[0] - from[0], to[1] - from[1] };
                const length = @sqrt(way[0] * way[0] + way[1] * way[1]);
                if (length > 1e-6) edge = @min(edge, 0.5 * ((to[0] + from[0]) * way[0] + (to[1] + from[1]) * way[1]) / length);
            }
        };
        const h = random.hash(random.wrap(@floor(near[0]), across), random.wrap(near[1], down), t.seed);
        out.edge[i] = edge;
        out.id[i] = random.unit(h);
        out.tilt[i] = slope(h, -2 * from[0] / size[0], -1.5 * from[1] / size[1]);
    };
    return out;
}

pub const Cloth = struct {
    size: [2]f32,
    over: u32 = 1,
    under: u32 = 1,
    step: u32 = 1,
    seed: u32,
    bend: ?field.Bend = null,
};

pub const Weave = struct {
    crest: Field,
    id: Field,
    down: Field,
};

pub fn weave(m: Maker, c: Cloth) !Weave {
    const out: Weave = .{ .crest = try m.field(), .id = try m.field(), .down = try m.field() };
    const cycle = c.over + c.under;
    const count = [2]u32{ random.repeats(m.size[0], c.size[0] * @as(f32, @floatFromInt(cycle))) * cycle, random.repeats(m.size[1], c.size[1] * @as(f32, @floatFromInt(cycle))) * cycle };
    for (0..m.side) |y| for (0..m.side) |x| {
        const i = y * m.side + x;
        var p = [2]f32{ random.at(x, m.side, count[0]), random.at(y, m.side, count[1]) };
        if (c.bend) |b| {
            p[0] += b.x[i] / m.size[0] * @as(f32, @floatFromInt(count[0]));
            p[1] += b.y[i] / m.size[1] * @as(f32, @floatFromInt(count[1]));
        }
        const thread = [2]f32{ @floor(p[0]), @floor(p[1]) };
        const turns: f32 = @floatFromInt(cycle);
        const over: f32 = @floatFromInt(c.over);
        const step: f32 = @floatFromInt(c.step);
        const phase = @mod(p[1] - thread[0] * step, turns);
        const round = [2]f32{ 1 - std.math.pow(f32, 2 * @abs(p[0] - thread[0] - 0.5), 2), 1 - std.math.pow(f32, 2 * @abs(p[1] - thread[1] - 0.5), 2) };
        const down = phase < over;
        const arch = if (down) @sin(std.math.pi * phase / over) else crossing: {
            var first = thread[0];
            var last = first + 1;
            while (last - first < turns and @mod(thread[1] - (first - 1) * step, turns) >= over) first -= 1;
            while (last - first < turns and @mod(thread[1] - last * step, turns) >= over) last += 1;
            break :crossing @sin(std.math.pi * (p[0] - first) / (last - first));
        };
        const k: usize = if (down) 0 else 1;
        out.crest[i] = @sqrt(@max(round[k], 0)) * (0.55 + 0.45 * @max(arch, 0));
        out.down[i] = @floatFromInt(@intFromBool(down));
        out.id[i] = random.unit(random.hash(random.wrap(thread[k], count[k]), @intCast(k), c.seed));
    };
    return out;
}

pub const Scatter = struct {
    density: f32,
    size: [2]f32,
    smallest: f32 = 1,
    fine: f32 = 1,
    turn: f32 = std.math.pi,
    where: ?Field = null,
    seed: u32,
};

pub const Spot = struct {
    texel: usize,
    x: f32,
    y: f32,
    random: [4]f32,
    piece: usize,
    middle: usize,
    half: [2]f32,
};

pub fn scatter(m: Maker, s: Scatter, context: anytype) void {
    const count: usize = @intFromFloat(@round(s.density * m.size[0] * m.size[1]));
    for (0..count) |piece| {
        const r = draws(9, piece, s.seed);
        const scale = 0.5 * (s.smallest + (1 - s.smallest) * std.math.pow(f32, r[2], s.fine));
        const lie: Lie = .init(m, .{ r[0], r[1] }, .{ s.size[0] * scale, s.size[1] * scale }, s.turn * (2 * r[3] - 1));
        const under = lie.under(m);
        if (s.where) |w| if (w[under] <= r[8]) continue;
        const first, const last = lie.box(m, 0);
        var y = first[1];
        while (y <= last[1]) : (y += 1) {
            var x = first[0];
            while (x <= last[0]) : (x += 1) {
                const p = lie.within(lie.off(m, x, y));
                if (@abs(p[0]) > 1 or @abs(p[1]) > 1) continue;
                context.draw(Spot{ .texel = texelAt(m, x, y), .x = p[0], .y = p[1], .random = r[4..8].*, .piece = piece, .middle = under, .half = lie.half });
            }
        }
    }
}

pub const PatchShape = struct {
    density: f32,
    size: [2]f32,
    smallest: f32 = 0.2,
    fine: f32 = 1,
    corners: f32 = 0,
    turn: f32 = std.math.pi,
    over: f32 = 0,
    room: f32 = 0,
    where: ?Field = null,
    bend: ?field.Bend = null,
    seed: u32,
};

pub const Patches = struct {
    inside: Field,
    id: Field,
    x: Field,
    y: Field,
    half: Field,
};

pub fn patches(m: Maker, s: PatchShape) !Patches {
    const out: Patches = .{ .inside = try m.field(), .id = try m.field(), .x = try m.field(), .y = try m.field(), .half = try m.field() };
    for ([_]Field{ out.id, out.x, out.y, out.half }) |f| @memset(f, 0);
    @memset(out.inside, -m.size[0]);
    const mine = try m.field();
    const next = try m.field();
    for ([_]Field{ mine, next }) |f| @memset(f, std.math.inf(f32));
    var loose: f32 = 0;
    if (s.bend) |b| for (b.x, b.y) |x, y| {
        loose = @max(loose, @max(@abs(x), @abs(y)));
    };
    const count: usize = @intFromFloat(@round(s.density * m.size[0] * m.size[1]));
    piece: for (0..count) |piece| {
        const r = draws(25, piece, s.seed);
        const share = 1 - (@as(f32, @floatFromInt(piece)) + 0.5) / @as(f32, @floatFromInt(count));
        const scale = 0.5 * (s.smallest + (1 - s.smallest) * std.math.pow(f32, share, s.fine));
        const half = [2]f32{ s.size[0] * scale, s.size[1] * scale };
        const lie = for (0..4) |go| {
            const at: Lie = .init(m, .{ r[3 + 2 * go], r[4 + 2 * go] }, half, s.turn * (2 * r[0] - 1));
            if (s.where) |w| if (w[at.under(m)] <= r[1]) continue;
            if (s.room > 0 and at.taken(m, out.inside, s.room)) continue;
            break at;
        } else continue :piece;
        var sides: [7][2]f32 = undefined;
        for (&sides, 0..) |*side, k| {
            const turn = std.math.tau * (@as(f32, @floatFromInt(k)) + 0.8 * r[11 + 2 * k]) / sides.len;
            const far = 0.6 + 0.4 * r[12 + 2 * k];
            side.* = .{ @cos(turn) / far, @sin(turn) / far };
        }
        const low = @min(half[0], half[1]);
        const first, const last = lie.box(m, loose);
        var y = first[1];
        while (y <= last[1]) : (y += 1) {
            var x = first[0];
            while (x <= last[0]) : (x += 1) {
                const i = texelAt(m, x, y);
                var d = lie.off(m, x, y);
                if (s.bend) |b| {
                    d[0] += b.x[i];
                    d[1] += b.y[i];
                }
                const p = lie.within(d);
                var round = @sqrt(p[0] * p[0] + p[1] * p[1]);
                var flat = round;
                for (sides) |side| flat = @max(flat, p[0] * side[0] + p[1] * side[1]);
                round += s.corners * (flat - round);
                if (round >= 1) continue;
                const deep = low * (round - 1 - s.over);
                if (deep >= mine[i]) {
                    next[i] = @min(next[i], deep);
                    continue;
                }
                next[i] = mine[i];
                mine[i] = deep;
                out.inside[i] = low * (1 - round);
                out.id[i] = r[2];
                out.x[i] = p[0];
                out.y[i] = p[1];
                out.half[i] = low;
            }
        }
    }
    for (out.inside, mine, next) |*in, a, b| {
        if (in.* > 0) in.* = @min(in.*, b - a);
    }
    return out;
}

fn draws(comptime n: usize, piece: usize, seed: u32) [n]f32 {
    var h = random.hash(@intCast(piece), 0, seed);
    var r: [n]f32 = undefined;
    for (&r) |*v| {
        h = random.scramble(h +% 0x9e3779b9);
        v.* = random.unit(h);
    }
    return r;
}

const Lie = struct {
    middle: [2]f32,
    half: [2]f32,
    cos: f32,
    sin: f32,

    fn init(m: Maker, place: [2]f32, half: [2]f32, turn: f32) Lie {
        return .{ .middle = .{ place[0] * m.size[0], place[1] * m.size[1] }, .half = half, .cos = @cos(turn), .sin = @sin(turn) };
    }

    fn under(l: Lie, m: Maker) usize {
        const texel = m.texel();
        return field.wrap(l.middle[1] / texel[1], m.side) * m.side + field.wrap(l.middle[0] / texel[0], m.side);
    }

    fn box(l: Lie, m: Maker, loose: f32) [2][2]i64 {
        const texel = m.texel();
        const reach = [2]f32{ @abs(l.half[0] * l.cos) + @abs(l.half[1] * l.sin) + loose, @abs(l.half[0] * l.sin) + @abs(l.half[1] * l.cos) + loose };
        return .{
            .{ @intFromFloat(@floor((l.middle[0] - reach[0]) / texel[0])), @intFromFloat(@floor((l.middle[1] - reach[1]) / texel[1])) },
            .{ @intFromFloat(@ceil((l.middle[0] + reach[0]) / texel[0])), @intFromFloat(@ceil((l.middle[1] + reach[1]) / texel[1])) },
        };
    }

    fn off(l: Lie, m: Maker, x: i64, y: i64) [2]f32 {
        const texel = m.texel();
        return .{ (@as(f32, @floatFromInt(x)) + 0.5) * texel[0] - l.middle[0], (@as(f32, @floatFromInt(y)) + 0.5) * texel[1] - l.middle[1] };
    }

    fn within(l: Lie, d: [2]f32) [2]f32 {
        return .{ (d[0] * l.cos + d[1] * l.sin) / l.half[0], (d[1] * l.cos - d[0] * l.sin) / l.half[1] };
    }

    fn taken(l: Lie, m: Maker, inside: Field, room: f32) bool {
        const texel = m.texel();
        for (0..9) |k| {
            const turn = std.math.tau * @as(f32, @floatFromInt(k)) / 8;
            const far: f32 = if (k == 8) 0 else room;
            const d = [2]f32{ @cos(turn) * far * l.half[0], @sin(turn) * far * l.half[1] };
            const x = l.middle[0] + d[0] * l.cos - d[1] * l.sin;
            const y = l.middle[1] + d[0] * l.sin + d[1] * l.cos;
            if (inside[field.wrap(y / texel[1], m.side) * m.side + field.wrap(x / texel[0], m.side)] > 0) return true;
        }
        return false;
    }
};

fn texelAt(m: Maker, x: i64, y: i64) usize {
    const side: i64 = @intCast(m.side);
    return @intCast(@mod(y, side) * side + @mod(x, side));
}
