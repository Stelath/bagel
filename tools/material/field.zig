const std = @import("std");

const Maker = @import("maker.zig").Maker;
const Field = @import("maker.zig").Field;

pub const Bend = struct { x: Field, y: Field };

pub fn scale(m: Maker, f: Field, by: f32) !Field {
    const out = try m.field();
    for (out, f) |*o, v| o.* = v * by;
    return out;
}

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

pub fn blur(m: Maker, f: Field, reach: f32) !Field {
    const out = try m.gpa.dupe(f32, f);
    const line = try m.gpa.alloc(f32, m.side);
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

pub fn bend(m: Maker, f: Field, by: Bend) !Field {
    const out = try m.field();
    for (out, 0..) |*o, i| {
        const across, const up = m.place(i);
        o.* = sample(m, f, .{ across + by.x[i] / m.size[0], 1 - up + by.y[i] / m.size[1] });
    }
    return out;
}

pub fn openness(m: Maker, height: Field, reach: f32) !Field {
    const out = try m.field();
    const texel = m.texel();
    const ways = 8;
    const steps = 6;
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
            sum += 1 / (1 + rise * rise);
        }
        out[y * m.side + x] = sum / ways;
    };
    return out;
}

pub fn distance(m: Maker, mask: Field) !Field {
    const out = try m.field();
    for (out, mask) |*o, on| o.* = if (on > 0.5) 0 else std.math.inf(f32);
    // Felzenszwalb and Huttenlocher 2012.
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

pub fn drip(m: Maker, f: Field, length: f32) !Field {
    const out = try m.field();
    for (out, f) |*o, v| o.* = @max(v, 0);
    const keep = @exp(-m.texel()[1] / length);
    for (0..2) |_| for (0..m.side) |y| {
        const above = (y + m.side - 1) % m.side * m.side;
        for (out[y * m.side ..][0..m.side], 0..) |*o, x| o.* = @max(o.*, out[above + x] * keep);
    };
    return out;
}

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
