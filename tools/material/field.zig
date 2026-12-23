//! A field is one number for each texel of a square tile that repeats: a height, a mask, how rough. These are the steps
//! that look beyond one texel; anything else is a loop over fields in the material itself.

const std = @import("std");

/// Row after row from the top, `Grid.side` texels each.
pub const Field = []f32;

/// How far to move each texel's pattern, in metres.
pub const Bend = struct { x: Field, y: Field };

/// The tile: `side` texels a side, covering `size` metres across and down. What it allocates lasts as long as `gpa`,
/// which is an arena.
pub const Grid = struct {
    gpa: std.mem.Allocator,
    side: usize,
    size: [2]f32,

    /// A new field, not yet filled.
    pub fn field(g: Grid) !Field {
        return g.gpa.alloc(f32, g.side * g.side);
    }

    /// Metres from one texel to the next, across and down.
    pub fn texel(g: Grid) [2]f32 {
        const side: f32 = @floatFromInt(g.side);
        return .{ g.size[0] / side, g.size[1] / side };
    }
};

/// `f` averaged around each texel, about as far as `reach` metres. `f` less its blur is what stands out or lies deep:
/// where dirt gathers and edges wear.
pub fn blur(g: Grid, f: Field, reach: f32) !Field {
    const out = try g.gpa.dupe(f32, f);
    const line = try g.gpa.alloc(f32, g.side);
    // Three box averages one after the other are close to a Gaussian whose deviation is `reach`.
    for (g.texel(), [2]usize{ 1, g.side }, [2]usize{ g.side, 1 }) |texel, step, next| {
        const half: usize = @intFromFloat(@min(@round(reach / texel), @as(f32, @floatFromInt(g.side / 2 - 1))));
        if (half == 0) continue;
        for (0..3) |_| for (0..g.side) |row| {
            for (line, 0..) |*v, i| v.* = out[row * next + i * step];
            var sum: f64 = 0;
            for (0..2 * half + 1) |i| sum += line[(i + g.side - half) % g.side];
            for (0..g.side) |i| {
                out[row * next + i * step] = @floatCast(sum / @as(f64, @floatFromInt(2 * half + 1)));
                sum += line[(i + half + 1) % g.side] - line[(i + g.side - half) % g.side];
            }
        };
    }
    return out;
}

/// `f` with each texel read from `by` metres away, so that straight lines wander.
pub fn bend(g: Grid, f: Field, by: Bend) !Field {
    const out = try g.field();
    const texel = g.texel();
    for (0..g.side) |y| for (0..g.side) |x| {
        const i = y * g.side + x;
        const px = @as(f32, @floatFromInt(x)) + by.x[i] / texel[0];
        const py = @as(f32, @floatFromInt(y)) + by.y[i] / texel[1];
        const tx = px - @floor(px);
        const ty = py - @floor(py);
        const x0 = wrap(px, g.side);
        const y0 = wrap(py, g.side) * g.side;
        const x1 = (x0 + 1) % g.side;
        const y1 = (y0 + g.side) % (g.side * g.side);
        out[i] = (f[y0 + x0] * (1 - tx) + f[y0 + x1] * tx) * (1 - ty) + (f[y1 + x0] * (1 - tx) + f[y1 + x1] * tx) * ty;
    };
    return out;
}

/// The share of the open sky each texel sees past its surroundings, looking about `reach` metres around: near 1 on a
/// crest, less in a crack. For dirt, moss and a colour that is darker in the depths.
pub fn openness(g: Grid, height: Field, reach: f32) !Field {
    const out = try g.field();
    const texel = g.texel();
    const ways = 8;
    const steps = 6;
    // Each step in texels, and one over its length; farther apart the farther out.
    var step: [ways][steps][2]i32 = undefined;
    var per_metre: [ways][steps]f32 = undefined;
    for (&step, &per_metre, 0..) |*line, *lengths, w| {
        const turn = std.math.tau * (@as(f32, @floatFromInt(w)) + 0.5) / ways;
        for (line, lengths, 1..) |*s, *l, k| {
            const far = reach * std.math.pow(f32, @as(f32, @floatFromInt(k)) / steps, 2);
            s.* = .{ @intFromFloat(@round(@cos(turn) * far / texel[0])), @intFromFloat(@round(@sin(turn) * far / texel[1])) };
            const across = @as(f32, @floatFromInt(s[0])) * texel[0];
            const down = @as(f32, @floatFromInt(s[1])) * texel[1];
            const length = @sqrt(across * across + down * down);
            l.* = if (length > 0) 1 / length else 0;
        }
    }
    const side: i32 = @intCast(g.side);
    for (0..g.side) |y| for (0..g.side) |x| {
        const h = height[y * g.side + x];
        var sum: f32 = 0;
        for (step, per_metre) |line, lengths| {
            var rise: f32 = 0;
            for (line, lengths) |s, l| {
                const at_x: usize = @intCast(@mod(@as(i32, @intCast(x)) + s[0], side));
                const at_y: usize = @intCast(@mod(@as(i32, @intCast(y)) + s[1], side));
                rise = @max(rise, (height[at_y * g.side + at_x] - h) * l);
            }
            // One less the sine squared of the horizon's angle: what a flat surface gets from the sky above it.
            sum += 1 / (1 + rise * rise);
        }
        out[y * g.side + x] = sum / ways;
    };
    return out;
}

/// Metres to the nearest texel where `mask` is over a half; 0 on those. For wear that spreads from an edge, or an outline.
pub fn distance(g: Grid, mask: Field) !Field {
    const out = try g.field();
    for (out, mask) |*o, m| o.* = if (m > 0.5) 0 else std.math.inf(f32);
    // Felzenszwalb and Huttenlocher 2012: squared distances, along the rows and then the columns, each as the lowest of
    // parabolas. Every line is laid out three times over, since the tile repeats.
    const n = g.side * 3;
    const line = try g.gpa.alloc(f32, n);
    const from = try g.gpa.alloc(usize, n);
    const until = try g.gpa.alloc(f32, n + 1);
    for (g.texel(), [2]usize{ 1, g.side }, [2]usize{ g.side, 1 }) |texel, step, next| for (0..g.side) |row| {
        for (line, 0..) |*v, i| v.* = out[row * next + i % g.side * step] / (texel * texel);
        var count: usize = 0;
        for (line, 0..) |v, i| {
            if (!std.math.isFinite(v)) continue;
            const x: f32 = @floatFromInt(i);
            var meet: f32 = -std.math.inf(f32);
            while (count > 0) : (count -= 1) {
                const o: f32 = @floatFromInt(from[count - 1]);
                meet = ((v + x * x) - (line[from[count - 1]] + o * o)) / (2 * (x - o));
                if (meet > until[count - 1]) break;
                meet = -std.math.inf(f32);
            }
            from[count] = i;
            until[count] = meet;
            count += 1;
        }
        if (count == 0) continue;
        until[count] = std.math.inf(f32);
        var k: usize = 0;
        for (g.side..2 * g.side) |i| {
            const x: f32 = @floatFromInt(i);
            while (until[k + 1] < x) k += 1;
            const d = x - @as(f32, @floatFromInt(from[k]));
            out[row * next + (i - g.side) * step] = (d * d + line[from[k]]) * texel * texel;
        }
    };
    for (out) |*o| o.* = @sqrt(o.*);
    return out;
}

/// `f` run down the tile, fading to a third over `length` metres: rust, soot and water under what they come from.
pub fn drip(g: Grid, f: Field, length: f32) !Field {
    const out = try g.gpa.dupe(f32, f);
    const keep = @exp(-g.texel()[1] / length);
    // Twice, so that what leaves at the bottom comes in at the top.
    for (0..2) |_| for (0..g.side) |y| {
        const above = (y + g.side - 1) % g.side * g.side;
        for (out[y * g.side ..][0..g.side], 0..) |*o, x| o.* = @max(o.*, out[above + x] * keep);
    };
    return out;
}

/// The share of the tile that lies lower than each texel of `f`, 0 to 1. `ranked > 0.7` is just three tenths of the tile,
/// whatever `f` is, so rust can cover the share one asks for.
pub fn ranked(g: Grid, f: Field) !Field {
    const order = try g.gpa.alloc(u32, f.len);
    defer g.gpa.free(order);
    for (order, 0..) |*o, i| o.* = @intCast(i);
    std.mem.sortUnstable(u32, order, f, struct {
        fn lower(v: Field, a: u32, b: u32) bool {
            return v[a] < v[b];
        }
    }.lower);
    const out = try g.field();
    var first: usize = 0;
    for (order, 0..) |o, i| {
        if (f[o] != f[order[first]]) first = i;
        out[o] = @as(f32, @floatFromInt(first)) / @as(f32, @floatFromInt(f.len));
    }
    return out;
}

/// `f` carried down the slopes of `height` over `length` metres, each texel the mean of what lies up its way: dirt washed
/// into streaks, snow slid off, a brush's strokes.
pub fn flow(g: Grid, f: Field, height: Field, length: f32) !Field {
    const out = try g.field();
    const texel = g.texel();
    const step = @min(texel[0], texel[1]);
    const steps: usize = @intFromFloat(@max(@round(length / step), 1));
    for (out, 0..) |*o, i| {
        var p = [2]f32{ @floatFromInt(i % g.side), @floatFromInt(i / g.side) };
        var sum = f[i];
        for (0..steps) |_| {
            const x = wrap(p[0], g.side);
            const y = wrap(p[1], g.side);
            const up = [2]f32{
                (height[y * g.side + (x + 1) % g.side] - height[y * g.side + (x + g.side - 1) % g.side]) / texel[0],
                (height[(y + 1) % g.side * g.side + x] - height[(y + g.side - 1) % g.side * g.side + x]) / texel[1],
            };
            const steep = @sqrt(up[0] * up[0] + up[1] * up[1]);
            if (steep > 1e-6) {
                p[0] += up[0] / steep * step / texel[0];
                p[1] += up[1] / steep * step / texel[1];
            }
            sum += f[wrap(p[1], g.side) * g.side + wrap(p[0], g.side)];
        }
        o.* = sum / @as(f32, @floatFromInt(steps + 1));
    }
    return out;
}

/// Shifts and scales `f` to mean 0 and standard deviation 1; one that is the same everywhere becomes 0.
pub fn normalize(f: Field) void {
    var sum: f64 = 0;
    var squares: f64 = 0;
    for (f) |v| {
        sum += v;
        squares += @as(f64, v) * v;
    }
    const n: f64 = @floatFromInt(f.len);
    const mean: f32 = @floatCast(sum / n);
    const spread: f32 = @floatCast(@sqrt(@max(0, squares / n - (sum / n) * (sum / n))));
    for (f) |*v| v.* = if (spread > 1e-6) (v.* - mean) / spread else 0;
}

pub fn wrap(x: f32, side: usize) usize {
    return @intCast(@mod(@as(i64, @intFromFloat(@floor(x))), @as(i64, @intCast(side))));
}
