//! An oak leaf at eight ages, from summer's green through yellow and orange to the browns of the forest floor, after the
//! film's `tex_leaf.py` (README.md). Each age is a recipe of its own beside this file, on meshes with a leaf's outline.

const std = @import("std");
const material = @import("material");
const leaf = @import("leaf.zig");
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const Color = material.Color;

/// Metres a leaf is long here.
const long = 0.1;
pub const size = .{ long * (leaf.right - leaf.left), long * 4 * leaf.half };
/// Yellower than what bounces off them. The dead ones let less of it through.
pub const live: material.Finish = .{ .through = .{ 1.95, 1.75, 1.2 }, .specular = 0.5 };
pub const dead: material.Finish = .{ .through = .{ 0.85, 0.72, 0.45 }, .specular = 0.35 };

/// Youngest colour, oldest, its veins', its edge's and how far in that goes, how spotted it is and the spots' colour.
const Age = struct { young: Color, old: Color, vein: Color, edge: Color, spread: f32, spots: f32, spot: Color };
const ages = [_]Age{
    .{ .young = .{ 0.050, 0.110, 0.018 }, .old = .{ 0.085, 0.150, 0.022 }, .vein = .{ 0.170, 0.215, 0.070 }, .edge = .{ 0.120, 0.100, 0.020 }, .spread = 0.012, .spots = 0.05, .spot = .{ 0.070, 0.045, 0.015 } },
    .{ .young = .{ 0.032, 0.078, 0.015 }, .old = .{ 0.055, 0.110, 0.018 }, .vein = .{ 0.130, 0.170, 0.050 }, .edge = .{ 0.100, 0.085, 0.020 }, .spread = 0.010, .spots = 0.15, .spot = .{ 0.060, 0.035, 0.012 } },
    .{ .young = .{ 0.115, 0.165, 0.020 }, .old = .{ 0.235, 0.235, 0.022 }, .vein = .{ 0.270, 0.260, 0.080 }, .edge = .{ 0.200, 0.105, 0.020 }, .spread = 0.022, .spots = 0.30, .spot = .{ 0.110, 0.055, 0.014 } },
    .{ .young = .{ 0.300, 0.230, 0.020 }, .old = .{ 0.460, 0.285, 0.026 }, .vein = .{ 0.380, 0.300, 0.080 }, .edge = .{ 0.230, 0.095, 0.020 }, .spread = 0.030, .spots = 0.45, .spot = .{ 0.130, 0.060, 0.015 } },
    .{ .young = .{ 0.330, 0.135, 0.022 }, .old = .{ 0.250, 0.085, 0.020 }, .vein = .{ 0.310, 0.170, 0.060 }, .edge = .{ 0.120, 0.050, 0.018 }, .spread = 0.040, .spots = 0.55, .spot = .{ 0.070, 0.030, 0.013 } },
    .{ .young = .{ 0.190, 0.092, 0.040 }, .old = .{ 0.140, 0.064, 0.029 }, .vein = .{ 0.215, 0.125, 0.066 }, .edge = .{ 0.080, 0.040, 0.020 }, .spread = 0.035, .spots = 0.50, .spot = .{ 0.045, 0.023, 0.013 } },
    .{ .young = .{ 0.095, 0.052, 0.028 }, .old = .{ 0.062, 0.034, 0.020 }, .vein = .{ 0.130, 0.078, 0.045 }, .edge = .{ 0.040, 0.022, 0.014 }, .spread = 0.040, .spots = 0.65, .spot = .{ 0.024, 0.014, 0.010 } },
    .{ .young = .{ 0.290, 0.185, 0.098 }, .old = .{ 0.215, 0.125, 0.062 }, .vein = .{ 0.310, 0.210, 0.125 }, .edge = .{ 0.130, 0.070, 0.034 }, .spread = 0.030, .spots = 0.40, .spot = .{ 0.075, 0.040, 0.020 } },
};

pub fn paint(m: material.Maker, comptime which: usize) !material.Surface {
    const age = ages[which];
    const slow = try m.noise(.{ .size = .{ 0.035, 0.035 }, .seed = 11, .octaves = 5, .gain = 0.45 });
    const patchy = try m.noise(.{ .size = .{ 0.007, 0.007 }, .seed = 12, .octaves = 4, .gain = 0.5 });
    const grain = try m.noise(.{ .size = .{ 0.0012, 0.0012 }, .seed = 13, .octaves = 3, .gain = 0.7 });
    const blots = try m.noise(.{ .size = .{ 0.0035, 0.0035 }, .seed = 14, .octaves = 4, .gain = 0.55 });
    const wander: material.Bend = .{ .x = try m.scale(patchy, 0.0006), .y = try m.scale(blots, 0.0006) };
    const net = try m.cells(.{ .size = .{ 0.0024, 0.0030 }, .seed = 5, .bend = wander });
    const mesh = try m.cells(.{ .size = .{ 0.00085, 0.00095 }, .seed = 6, .bend = wander });
    const mask = try m.field();
    const main = try m.field();
    const fine = try m.field();
    for ([_]material.Field{ mask, main, fine }) |f| @memset(f, 0);
    try outline(m, mask, which);
    veins(m, main, fine, which);
    const outside = try m.field();
    for (outside, mask) |*o, v| o.* = 1 - v;
    const inside = try m.distance(outside);
    const glow = try m.blur(main, 0.0002);
    for (main, glow) |*v, g| v.* = @max(v.*, 0.55 * g);
    const beside = try m.field();
    for (beside, main, fine, net.inside) |*b, v, f, n| b.* = @max(v, 0.5 * @min(0.62 * f + 0.55 * smooth(0.13, 0.02, n), 1));
    const near = try m.blur(beside, 0.0011);
    const spot = try m.field();
    for (spot, blots, grain) |*s, b, g| s.* = smooth(0, 0.2, b + 0.22 * g - 1.95 + age.spots);
    const halo = try m.blur(spot, 0.0006);

    var out = try m.surface();
    out.finish = try m.field();
    for (out.color, out.height, out.roughness, out.finish.?, 0..) |*c, *h, *r, *lets, i| {
        const under = m.place(i)[1] < 0.5;
        const tertiary = @min(0.62 * fine[i] + 0.55 * smooth(0.13, 0.02, net.inside[i]), 1);
        var tone = mix(age.young, age.old, 0.5 + 0.33 * slow[i] + 0.22 * patchy[i]);
        // It stays green the longest beside its veins.
        tone = mix(tone, age.young, @min(2.4 * near[i], 0.75));
        const thin = smooth(0.30, 0.03, mesh.inside[i]);
        tone = shade(tone, 1 + 0.10 * grain[i] + 0.13 * (mesh.id[i] - 0.5) - 0.10 * thin);
        // Dried from its edge inwards.
        const reach = @max(age.spread * (1 + 0.55 * patchy[i] + 0.4 * slow[i]), 0.004) * long;
        tone = mix(tone, shade(age.edge, 1 + 0.16 * grain[i]), 0.92 * std.math.pow(f32, @max(1 - inside[i] / reach, 0), 0.8));
        tone = mix(tone, shade(age.spot, 1.7), 0.55 * std.math.clamp(1.3 * halo[i] - spot[i], 0, 1));
        tone = mix(tone, age.spot, 0.88 * spot[i]);
        tone = mix(tone, age.vein, @min(0.80 * main[i] + 0.30 * tertiary, 0.85));
        if (under) tone = mix(tone, .{ 0.26, 0.27, 0.19 }, 0.36);
        // What it lets through it does not give back.
        const fallen = which >= 4;
        c.* = @max(shade(tone, if (fallen) 0.75 else 0.55), @as(Color, @splat(0.002)));
        lets.* = 1 - 0.32 * main[i];
        // Sunk above, raised below.
        const vein = std.math.clamp(@max(main[i], 0.55 * tertiary) + 0.22 * thin, 0, 1);
        h.* = 0.00040 * (if (under) vein else -vein) + 0.00004 * grain[i];
        r.* = if (fallen or under) 0.72 else 0.5;
    }
    return out;
}

/// Texels from the image's corner to a place on the leaf.
fn texels(m: material.Maker, p: [2]f32, under: bool) [2]f32 {
    const uv = leaf.onImage(p, under);
    const side: f32 = @floatFromInt(m.side);
    return .{ uv[0] * side, uv[1] * side };
}

/// 1 on the leaf.
fn outline(m: material.Maker, mask: material.Field, kind: usize) !void {
    for ([_]bool{ false, true }) |under| {
        const steps = 400;
        var edge: [2 * steps][2]f32 = undefined;
        for (0..steps) |k| {
            const t = @as(f32, @floatFromInt(k)) / (steps - 1);
            edge[k] = texels(m, leaf.at(t, 1, @floatFromInt(kind)), under);
            edge[2 * steps - 1 - k] = texels(m, leaf.at(t, -1, @floatFromInt(kind)), under);
        }
        for (0..m.side) |y| {
            const row = @as(f32, @floatFromInt(y)) + 0.5;
            var cuts: [32]f32 = undefined;
            var n: usize = 0;
            for (edge, 0..) |a, k| {
                const b = edge[(k + 1) % edge.len];
                if ((a[1] <= row) == (b[1] <= row)) continue;
                cuts[n] = a[0] + (row - a[1]) / (b[1] - a[1]) * (b[0] - a[0]);
                n += 1;
            }
            std.mem.sort(f32, cuts[0..n], {}, std.sort.asc(f32));
            var k: usize = 0;
            while (k + 1 < n) : (k += 2) {
                var x: usize = @intFromFloat(@round(cuts[k]));
                while (x < m.side and @as(f32, @floatFromInt(x)) < cuts[k + 1]) : (x += 1) mask[y * m.side + x] = 1;
            }
        }
    }
}

/// The rib with a vein to each lobe and a lesser one to each gap (`main`), and what leaves those (`fine`).
fn veins(m: material.Maker, main: material.Field, fine: material.Field, kind: usize) void {
    var seed: std.Random.DefaultPrng = .init(100 + kind);
    const random = seed.random();
    stroke(m, main, .{ -0.13, 0 }, .{ 1, 0 }, 0.0100, 0.0018);
    for ([_]f32{ 1, -1 }) |side| for (0..5) |j| for ([_][2]f32{ .{ 0, 1 }, .{ 0.42, 0.62 } }) |to| {
        const end = leaf.lobe(@as(f32, @floatFromInt(j)) + 0.5, side) + to[0] / 4.6;
        if (end >= 0.985 or end <= 0.04) continue;
        const w = leaf.width(end, side, @floatFromInt(kind));
        const tip = [2]f32{ end + 0.42 * w, side * w * 0.97 * @as(f32, if (to[0] == 0) 1 else 0.55) };
        const foot = @max(0.02, end - 0.62 * w - 0.015);
        var before = [2]f32{ foot, 0 };
        for (1..16) |k| {
            const s = @as(f32, @floatFromInt(k)) / 15;
            const p = [2]f32{ foot + (tip[0] - foot) * std.math.pow(f32, s, 0.88), tip[1] * std.math.pow(f32, s, 1.06) };
            const thick = 0.0042 * to[1];
            stroke(m, main, before, p, std.math.lerp(thick, 0.0012, s), std.math.lerp(thick, 0.0012, s));
            if (k > 2 and k % 2 == 1) for ([_]f32{ 1, -1 }) |way| {
                const turn = std.math.atan2(p[1] - before[1], p[0] - before[0]) + way * std.math.lerp(0.7, 1.2, random.float(f32));
                const reach = std.math.lerp(0.03, 0.07, random.float(f32)) * to[1];
                stroke(m, fine, p, .{ p[0] + reach * @cos(turn - 0.17 * way), p[1] + reach * @sin(turn - 0.17 * way) }, 0.0016, 0.0009);
            };
            before = p;
        }
    };
}

/// A line from `a` to `b`, `from` thick narrowing to `to`, all in lengths of a leaf.
fn stroke(m: material.Maker, on: material.Field, a: [2]f32, b: [2]f32, from: f32, to: f32) void {
    for ([_]bool{ false, true }) |under| {
        const p = texels(m, a, under);
        const q = texels(m, b, under);
        const per = [2]f32{ long / m.texel()[0], long / m.texel()[1] };
        const reach = 1.5 + @max(from, to) * @max(per[0], per[1]);
        const lo = [2]f32{ @max(@min(p[0], q[0]) - reach, 0), @max(@min(p[1], q[1]) - reach, 0) };
        const hi = [2]f32{ @min(@max(p[0], q[0]) + reach, @as(f32, @floatFromInt(m.side - 1))), @min(@max(p[1], q[1]) + reach, @as(f32, @floatFromInt(m.side - 1))) };
        const way = [2]f32{ (q[0] - p[0]) / per[0], (q[1] - p[1]) / per[1] };
        const length2 = @max(way[0] * way[0] + way[1] * way[1], 1e-12);
        const soft = 1 / @min(per[0], per[1]);
        for (@intFromFloat(lo[1])..@as(usize, @intFromFloat(hi[1])) + 1) |y| for (@intFromFloat(lo[0])..@as(usize, @intFromFloat(hi[0])) + 1) |x| {
            const d = [2]f32{ (@as(f32, @floatFromInt(x)) + 0.5 - p[0]) / per[0], (@as(f32, @floatFromInt(y)) + 0.5 - p[1]) / per[1] };
            const t = std.math.clamp((d[0] * way[0] + d[1] * way[1]) / length2, 0, 1);
            const off = std.math.hypot(d[0] - t * way[0], d[1] - t * way[1]);
            const v = &on[y * m.side + x];
            // Thinner than a texel, it is as much paler.
            const half = 0.5 * std.math.lerp(from, to, t);
            v.* = @max(v.*, std.math.clamp((half - off) / soft + 0.5, 0, 1) * @min(1, 2 * half / soft + 0.3));
        };
    }
}
