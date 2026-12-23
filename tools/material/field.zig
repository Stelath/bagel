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

fn wrap(x: f32, side: usize) usize {
    return @intCast(@mod(@as(i64, @intFromFloat(@floor(x))), @as(i64, @intCast(side))));
}
