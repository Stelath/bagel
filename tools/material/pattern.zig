//! Patterns with an order to them: tiles laid in rows, and pieces strewn about.

const std = @import("std");
const field = @import("field.zig");
const random = @import("noise.zig");
const Grid = field.Grid;
const Field = field.Field;

pub const TileShape = struct {
    /// Metres from one tile to the next, across and down, gap and all.
    size: [2]f32,
    seed: u32,
    /// How far each row starts along from the one above, as a share of a tile: 0.5 for a brick wall.
    shift: f32 = 0,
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
};

pub fn tiles(g: Grid, t: TileShape) !Tiles {
    const out: Tiles = .{ .edge = try g.field(), .id = try g.field(), .tilt = try g.field() };
    const across = random.repeats(g.size[0], t.size[0]);
    // As many rows as bring the shift back to where it began.
    const cycle: u32 = if (t.shift == 0) 1 else @intFromFloat(@round(1 / @abs(t.shift)));
    const down = random.repeats(g.size[1], t.size[1] * @as(f32, @floatFromInt(cycle))) * cycle;
    const size = [2]f32{ g.size[0] / @as(f32, @floatFromInt(across)), g.size[1] / @as(f32, @floatFromInt(down)) };
    const shift = std.math.sign(t.shift) / @as(f32, @floatFromInt(cycle));
    for (0..g.side) |y| for (0..g.side) |x| {
        const i = y * g.side + x;
        var p = [2]f32{ random.at(x, g.side, across), random.at(y, g.side, down) };
        if (t.bend) |b| {
            p[0] += b.x[i] / size[0];
            p[1] += b.y[i] / size[1];
        }
        const row = @floor(p[1]);
        const along = p[0] - shift * row;
        const column = @floor(along);
        const in = [2]f32{ along - column, p[1] - row };
        // The row from the tile's top, since the shift only comes back after a whole number of cycles.
        const turns = @floor(row / @as(f32, @floatFromInt(down))) * @round(shift * @as(f32, @floatFromInt(down)));
        const h = random.hash(random.wrap(column + turns, across), random.wrap(row, down), t.seed);
        out.edge[i] = @min(@min(in[0], 1 - in[0]) * size[0], @min(in[1], 1 - in[1]) * size[1]);
        out.id[i] = random.unit(h);
        const turn = std.math.tau * random.unit(random.scramble(h +% 1));
        out.tilt[i] = 2 * (in[0] - 0.5) * @cos(turn) + 2 * (in[1] - 0.5) * @sin(turn);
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
pub fn scatter(g: Grid, s: Scatter, context: anytype) void {
    const count: usize = @intFromFloat(@round(s.density * g.size[0] * g.size[1]));
    const texel = g.texel();
    for (0..count) |piece| {
        var h = random.hash(@intCast(piece), 0, s.seed);
        var r: [8]f32 = undefined;
        for (&r) |*v| {
            h = random.scramble(h +% 0x9e3779b9);
            v.* = random.unit(h);
        }
        const middle = [2]f32{ r[0] * g.size[0], r[1] * g.size[1] };
        const scale = 0.5 * (s.smallest + (1 - s.smallest) * r[2]);
        const half = [2]f32{ s.size[0] * scale, s.size[1] * scale };
        const turn = s.turn * (2 * r[3] - 1);
        const cos = @cos(turn);
        const sin = @sin(turn);
        const reach = [2]f32{ @abs(half[0] * cos) + @abs(half[1] * sin), @abs(half[0] * sin) + @abs(half[1] * cos) };
        const first = [2]i64{ @intFromFloat(@floor((middle[0] - reach[0]) / texel[0])), @intFromFloat(@floor((middle[1] - reach[1]) / texel[1])) };
        const last = [2]i64{ @intFromFloat(@ceil((middle[0] + reach[0]) / texel[0])), @intFromFloat(@ceil((middle[1] + reach[1]) / texel[1])) };
        const under = field.wrap(middle[1] / texel[1], g.side) * g.side + field.wrap(middle[0] / texel[0], g.side);
        var y = first[1];
        while (y <= last[1]) : (y += 1) {
            var x = first[0];
            while (x <= last[0]) : (x += 1) {
                const dx = (@as(f32, @floatFromInt(x)) + 0.5) * texel[0] - middle[0];
                const dy = (@as(f32, @floatFromInt(y)) + 0.5) * texel[1] - middle[1];
                const px = (dx * cos + dy * sin) / half[0];
                const py = (dy * cos - dx * sin) / half[1];
                if (@abs(px) > 1 or @abs(py) > 1) continue;
                const side: i64 = @intCast(g.side);
                context.draw(Spot{ .texel = @intCast(@mod(y, side) * side + @mod(x, side)), .x = px, .y = py, .random = r[4..8].*, .piece = piece, .middle = under });
            }
        }
    }
}
