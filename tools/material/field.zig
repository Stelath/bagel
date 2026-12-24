//! The steps that look beyond one texel of a field; anything else is a loop over fields in the material itself.

const std = @import("std");

const Maker = @import("maker.zig").Maker;
const Field = @import("maker.zig").Field;

/// How far to move each texel's pattern, in metres.
pub const Bend = struct { x: Field, y: Field };

/// `f` times a number, such as a noise as so many metres of height or of bend.
pub fn scale(m: Maker, f: Field, by: f32) !Field {
    const out = try m.field();
    for (out, f) |*o, v| o.* = v * by;
    return out;
}

/// `f` at `at`, in tiles from the image's left and top as a mesh's texture coordinates are, blended between texels.
pub fn sample(m: Maker, f: Field, at: [2]f32) f32 {
    const side: f32 = @floatFromInt(m.side);
    const x = at[0] * side - 0.5;
    const y = at[1] * side - 0.5;
    const tx = x - @floor(x);
    const ty = y - @floor(y);
    const x0 = wrap(x, m.side);
    const y0 = wrap(y, m.side) * m.side;
    const x1 = (x0 + 1) % m.side;
    const y1 = (y0 + m.side) % f.len;
    return (f[y0 + x0] * (1 - tx) + f[y0 + x1] * tx) * (1 - ty) + (f[y1 + x0] * (1 - tx) + f[y1 + x1] * tx) * ty;
}

/// `f` averaged around each texel, about as far as `reach` metres. `f` less its blur is what stands out or lies deep:
/// where dirt gathers and edges wear.
pub fn blur(m: Maker, f: Field, reach: f32) !Field {
    const out = try m.gpa.dupe(f32, f);
    const line = try m.gpa.alloc(f32, m.side);
    // Three box averages one after the other are close to a Gaussian whose deviation is `reach`.
    for (m.texel(), [2]usize{ 1, m.side }, [2]usize{ m.side, 1 }) |texel, step, next| {
        const half: usize = @intFromFloat(@min(@round(reach / texel), @as(f32, @floatFromInt(m.side / 2 - 1))));
        if (half == 0) continue;
        for (0..3) |_| for (0..m.side) |row| {
            for (line, 0..) |*v, i| v.* = out[row * next + i * step];
            var sum: f64 = 0;
            for (0..2 * half + 1) |i| sum += line[(i + m.side - half) % m.side];
            for (0..m.side) |i| {
                out[row * next + i * step] = @floatCast(sum / @as(f64, @floatFromInt(2 * half + 1)));
                sum += line[(i + half + 1) % m.side] - line[(i + m.side - half) % m.side];
            }
        };
    }
    return out;
}

/// `f` with each texel read from `by` metres away, so that straight lines wander.
pub fn bend(m: Maker, f: Field, by: Bend) !Field {
    const out = try m.field();
    for (out, 0..) |*o, i| {
        const across, const up = m.place(i);
        o.* = sample(m, f, .{ across + by.x[i] / m.size[0], 1 - up + by.y[i] / m.size[1] });
    }
    return out;
}

/// The share of the open sky each texel sees past its surroundings, looking about `reach` metres around: near 1 on a
/// crest, less in a crack. For dirt, moss and a colour that is darker in the depths.
pub fn openness(m: Maker, height: Field, reach: f32) !Field {
    const out = try m.field();
    const texel = m.texel();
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
    const side: i32 = @intCast(m.side);
    for (0..m.side) |y| for (0..m.side) |x| {
        const h = height[y * m.side + x];
        var sum: f32 = 0;
        for (step, per_metre) |line, lengths| {
            var rise: f32 = 0;
            for (line, lengths) |s, l| {
                const at_x: usize = @intCast(@mod(@as(i32, @intCast(x)) + s[0], side));
                const at_y: usize = @intCast(@mod(@as(i32, @intCast(y)) + s[1], side));
                rise = @max(rise, (height[at_y * m.side + at_x] - h) * l);
            }
            // One less the sine squared of the horizon's angle: what a flat surface gets from the sky above it.
            sum += 1 / (1 + rise * rise);
        }
        out[y * m.side + x] = sum / ways;
    };
    return out;
}

/// Metres to the nearest texel where `mask` is over a half; 0 on those. For wear that spreads from an edge, or an outline.
pub fn distance(m: Maker, mask: Field) !Field {
    const out = try m.field();
    for (out, mask) |*o, on| o.* = if (on > 0.5) 0 else std.math.inf(f32);
    // Felzenszwalb and Huttenlocher 2012: squared distances, along the rows and then the columns, each as the lowest of
    // parabolas. Every line is laid out three times over, since the tile repeats.
    const n = m.side * 3;
    const line = try m.gpa.alloc(f32, n);
    const from = try m.gpa.alloc(usize, n);
    const until = try m.gpa.alloc(f32, n + 1);
    for (m.texel(), [2]usize{ 1, m.side }, [2]usize{ m.side, 1 }) |texel, step, next| for (0..m.side) |row| {
        for (line, 0..) |*v, i| v.* = out[row * next + i % m.side * step] / (texel * texel);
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
        for (m.side..2 * m.side) |i| {
            const x: f32 = @floatFromInt(i);
            while (until[k + 1] < x) k += 1;
            const d = x - @as(f32, @floatFromInt(from[k]));
            out[row * next + (i - m.side) * step] = (d * d + line[from[k]]) * texel * texel;
        }
    };
    for (out) |*o| o.* = @sqrt(o.*);
    return out;
}

/// What of `f` is above 0, run down the tile and fading to a third over `length` metres: rust, soot and water under what
/// they come from.
pub fn drip(m: Maker, f: Field, length: f32) !Field {
    const out = try m.field();
    for (out, f) |*o, v| o.* = @max(v, 0);
    const keep = @exp(-m.texel()[1] / length);
    // Twice, so that what leaves at the bottom comes in at the top.
    for (0..2) |_| for (0..m.side) |y| {
        const above = (y + m.side - 1) % m.side * m.side;
        for (out[y * m.side ..][0..m.side], 0..) |*o, x| o.* = @max(o.*, out[above + x] * keep);
    };
    return out;
}

/// The share of the tile that lies lower than each texel of `f`, 0 to 1. `ranked > 0.7` is just three tenths of the tile,
/// whatever `f` is, so rust can cover the share one asks for.
pub fn ranked(m: Maker, f: Field) !Field {
    const order = try m.gpa.alloc(u32, f.len);
    defer m.gpa.free(order);
    for (order, 0..) |*o, i| o.* = @intCast(i);
    std.mem.sortUnstable(u32, order, f, struct {
        fn lower(v: Field, a: u32, b: u32) bool {
            return v[a] < v[b];
        }
    }.lower);
    const out = try m.field();
    var first: usize = 0;
    for (order, 0..) |o, i| {
        if (f[o] != f[order[first]]) first = i;
        out[o] = @as(f32, @floatFromInt(first)) / @as(f32, @floatFromInt(f.len));
    }
    return out;
}

pub fn wrap(x: f32, side: usize) usize {
    return @intCast(@mod(@as(i64, @intFromFloat(@floor(x))), @as(i64, @intCast(side))));
}
