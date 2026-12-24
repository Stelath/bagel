//! Patterns with an order to them: tiles laid in rows, and pieces strewn about.

const std = @import("std");
const field = @import("field.zig");
const random = @import("noise.zig");
const Maker = @import("maker.zig").Maker;
const Field = @import("maker.zig").Field;

pub const TileShape = struct {
    /// Metres from one tile to the next, across and down, gap and all.
    size: [2]f32,
    seed: u32,
    /// How far each row starts along from the one above, as a share of a tile: 0.5 for a brick wall. In `rows` only; the tile
    /// gets the number of rows near the one asked for that brings the shift round.
    shift: f32 = 0,
    lay: enum {
        rows,
        /// Zigzags of tiles across and down in turn. `size` is one that lies across; its length counts as a whole number of
        /// widths. The tilts then follow the tile.
        herringbone,
        /// Six-sided, every second row half a tile along; regular where a row is 0.866 of a tile down.
        hexagons,
    } = .rows,
    /// Moves the tiles' borders, so that they are not straight.
    bend: ?field.Bend = null,
};

/// Bricks, planks, slabs. The three fields describe the tile each texel lies in.
pub const Tiles = struct {
    /// Metres to the tile's nearest side.
    edge: Field,
    /// A random number for the tile, 0 to 1.
    id: Field,
    /// A flat slope across the tile in a direction of its own, about -1 to 1 and 0 at its middle.
    tilt: Field,
    /// 1 where a herringbone's tile lies down the image, 0 where across, for its grain; 0 in other layouts.
    down: Field,
};

pub fn tiles(m: Maker, t: TileShape) !Tiles {
    const out: Tiles = .{ .edge = try m.field(), .id = try m.field(), .tilt = try m.field(), .down = try m.field() };
    // Only rows shift.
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
        // The row from the tile's top, since the shift only comes back after all of them.
        const turns = @floor(row / @as(f32, @floatFromInt(down))) * round;
        const h = random.hash(random.wrap(column + turns, across), random.wrap(row, down), t.seed);
        out.edge[i] = @min(@min(in[0], 1 - in[0]) * size[0], @min(in[1], 1 - in[1]) * size[1]);
        out.id[i] = random.unit(h);
        out.tilt[i] = slope(h, 2 * in[0] - 1, 2 * in[1] - 1);
    };
    return out;
}

/// The number of rows nearest to `want` over which `shift` a row comes to whole tiles, or as near to it as any.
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

/// On squares a tile's width wide, the tile across in row j begins at each square j + 2nk and is n long; the squares left
/// over are the tiles down.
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
        // The nearest middle, then the nearest border with another.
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
    /// Metres from one thread to the next, across and down.
    size: [2]f32,
    /// The threads that run down go over this many of the others and then under so many, 1 and 1 for plain weave, 3 and
    /// 1 for denim; each starts `step` threads on from the one beside it.
    over: u32 = 1,
    under: u32 = 1,
    step: u32 = 1,
    seed: u32,
    bend: ?field.Bend = null,
};

pub const Weave = struct {
    /// How far the thread on top stands up, 0 to 1 of a thread's thickness.
    crest: Field,
    /// A random number for that thread, 0 to 1.
    id: Field,
    /// 1 where that thread runs down the image, 0 where across.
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
        // Each thread is round, and arches over those it covers.
        const round = [2]f32{ 1 - std.math.pow(f32, 2 * @abs(p[0] - thread[0] - 0.5), 2), 1 - std.math.pow(f32, 2 * @abs(p[1] - thread[1] - 0.5), 2) };
        const down = phase < over;
        const arch = if (down) @sin(std.math.pi * phase / over) else crossing: {
            // Over as many of the others as lie under it side by side.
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
    /// Pieces on each square metre.
    density: f32,
    /// Metres each covers, across and down before it is turned.
    size: [2]f32,
    /// The smallest is this share of that size, and the largest that size.
    smallest: f32 = 1,
    /// The most a piece is turned either way, in radians. All ways by default.
    turn: f32 = std.math.pi,
    seed: u32,
};

/// One texel of one piece.
pub const Spot = struct {
    /// Index into every field.
    texel: usize,
    /// Where in the piece, -1 to 1 across and down it.
    x: f32,
    y: f32,
    /// Random numbers of the piece, 0 to 1.
    random: [4]f32,
    /// The piece's number, from 0; later ones lie on top of earlier ones.
    piece: usize,
    /// The texel under the piece's middle.
    middle: usize,
};

/// Strews pieces over the tile and calls `context.draw(spot)` for each texel under each, piece after piece. `draw` says
/// what shape a piece has within its box and what it does there: raise a leaf, cut a scratch.
pub fn scatter(m: Maker, s: Scatter, context: anytype) void {
    const count: usize = @intFromFloat(@round(s.density * m.size[0] * m.size[1]));
    const texel = m.texel();
    for (0..count) |piece| {
        var h = random.hash(@intCast(piece), 0, s.seed);
        var r: [8]f32 = undefined;
        for (&r) |*v| {
            h = random.scramble(h +% 0x9e3779b9);
            v.* = random.unit(h);
        }
        const middle = [2]f32{ r[0] * m.size[0], r[1] * m.size[1] };
        const scale = 0.5 * (s.smallest + (1 - s.smallest) * r[2]);
        const half = [2]f32{ s.size[0] * scale, s.size[1] * scale };
        const turn = s.turn * (2 * r[3] - 1);
        const cos = @cos(turn);
        const sin = @sin(turn);
        const reach = [2]f32{ @abs(half[0] * cos) + @abs(half[1] * sin), @abs(half[0] * sin) + @abs(half[1] * cos) };
        const first = [2]i64{ @intFromFloat(@floor((middle[0] - reach[0]) / texel[0])), @intFromFloat(@floor((middle[1] - reach[1]) / texel[1])) };
        const last = [2]i64{ @intFromFloat(@ceil((middle[0] + reach[0]) / texel[0])), @intFromFloat(@ceil((middle[1] + reach[1]) / texel[1])) };
        const under = field.wrap(middle[1] / texel[1], m.side) * m.side + field.wrap(middle[0] / texel[0], m.side);
        var y = first[1];
        while (y <= last[1]) : (y += 1) {
            var x = first[0];
            while (x <= last[0]) : (x += 1) {
                const dx = (@as(f32, @floatFromInt(x)) + 0.5) * texel[0] - middle[0];
                const dy = (@as(f32, @floatFromInt(y)) + 0.5) * texel[1] - middle[1];
                const px = (dx * cos + dy * sin) / half[0];
                const py = (dy * cos - dx * sin) / half[1];
                if (@abs(px) > 1 or @abs(py) > 1) continue;
                const side: i64 = @intCast(m.side);
                context.draw(Spot{ .texel = @intCast(@mod(y, side) * side + @mod(x, side)), .x = px, .y = py, .random = r[4..8].*, .piece = piece, .middle = under });
            }
        }
    }
}
