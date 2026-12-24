//! What grows and lies on the forest floor, after `geo_floor.py` of the film (README.md).

const std = @import("std");
const layout = @import("layout");
const Tool = @import("shapes.zig").Tool;
const Mesh = @import("material").Mesh;
const Flesh = @import("mushroom").Flesh;
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;

const golden = 2.39996;

pub fn make(t: Tool) !void {
    for (0..4) |i| try moss(t, i);
    for (0..4) |i| try frond(t, i);
    for (0..3) |i| try sorrel(t, i);
    for (0..2) |i| try bonnet(t, i);
    try bolete(t);
    try agaric(t);
    for (0..2) |i| try grass(t, i);
    for (0..4) |i| try stick(t, i);
    for (0..3) |i| try crumbs(t, i);
    try acorn(t);
}

/// Four corners as a face seen from both sides.
fn quad(m: *Mesh, name: []const u8, corners: [4]V, n: V, uvs: [4][2]f32) !void {
    const first: u32 = @intCast(m.positions.items.len);
    for (corners, uvs) |p, uv| _ = try m.vertex(p, n, uv);
    try m.triangle(name, .{ first, first + 1, first + 2 });
    try m.triangle(name, .{ first, first + 2, first + 3 });
}

/// A tuft 27 mm across: shoots like small firs that lean out from its middle, their leaflets in a spiral.
fn moss(t: Tool, i: usize) !void {
    var m = t.mesh();
    const shoots = 95;
    for (0..shoots) |k| {
        const r = 0.0135 * @sqrt((@as(f32, @floatFromInt(k)) + 0.5) / shoots);
        const a = golden * @as(f32, @floatFromInt(k));
        const root = V{ r * @cos(a), 0, r * @sin(a) } + t.gauss(0.0009) * V{ 1, 0, 1 };
        const long = t.between(0.0065, 0.0125) * (1 - 0.35 * (r / 0.0135) * (r / 0.0135));
        const way = unit(V{ 38 * root[0], 1, 38 * root[2] } + t.gauss(0.22));
        const bend = t.gauss(0.25 * 0.35 * long);
        const side = unit(cross(way, .{ 0.3, 0.1, 0.9 }));
        const turn = t.between(0, 6);
        const plant = t.random.float(f32);
        const leaflets = 20;
        for (0..leaflets) |j| {
            const s = 0.12 + 0.88 * @as(f32, @floatFromInt(j)) / (leaflets - 1);
            const at = root + way * splat(long * s) + bend * splat(s * s);
            const b = turn + golden * @as(f32, @floatFromInt(j));
            // Flat out at the foot, closed into a bud at the tip.
            const out = unit(side * splat(@cos(b)) + cross(way, side) * splat(@sin(b)) + way * splat(0.55 + 1.6 * s * s * s));
            const reach = 0.0021 * (1.15 - 0.45 * s) * t.between(0.8, 1.2);
            const wide = unit(cross(out, way)) * splat(0.165 * reach);
            const middle = at + out * splat(0.45 * reach);
            try quad(&m, "sprig", .{ at, middle + wide, at + out * splat(reach) + way * splat(0.15 * reach), middle - wide }, cross(wide, out), @splat(.{ plant, 1 - s }));
        }
    }
    try t.write(m, t.numbered("moss_{d}", i));
}

/// A fern's frond a metre long that arches over from its foot along x.
fn frond(t: Tool, i: usize) !void {
    var m = t.mesh();
    const n = 40;
    var points: [n]V = undefined;
    var radii: [n]f32 = undefined;
    var p: V = @splat(0);
    for (&points, &radii, 0..) |*q, *r, k| {
        const f = @as(f32, @floatFromInt(k)) / (n - 1);
        const lean = std.math.degreesToRadians(8 + (92 + 14 * @as(f32, @floatFromInt(i))) * std.math.pow(f32, f, 1.25));
        p += V{ @sin(lean), @cos(lean), 0.10 * @sin(3 * f + @as(f32, @floatFromInt(i))) * f } / splat(n);
        q.* = p;
        r.* = 0.0052 - 0.0044 * f;
    }
    const from = m.uvs.items.len;
    try m.tube("fern", &points, &radii, 5, 1);
    @memset(m.uvs.items[from..], .{ 0.6, 0.05 });
    for (0..30) |k| {
        const f = 0.17 + 0.815 * @as(f32, @floatFromInt(k)) / 29;
        const u = (f - 0.17) / 0.83;
        const j: usize = @intFromFloat(f * (n - 1));
        const foot = points[j] + (points[@min(j + 1, n - 1)] - points[j]) * splat(f * (n - 1) - @floor(f * (n - 1)));
        const way = unit(points[@min(j + 1, n - 1)] - points[j -| 1]);
        const long = 0.235 * std.math.pow(f32, @sin(std.math.pi * std.math.pow(f32, 0.17 + 0.83 * u, 0.8)), 0.8) * (1 - 0.18 * u) + 0.004;
        var up = unit(cross(way, .{ 0, 0, -1 }));
        if (up[1] < 0 and way[1] >= 0) up = -up;
        for ([_]f32{ 1, -1 }) |side| {
            const along = unit(V{ 0, 0, side } + way * splat(0.22 + 0.5 * u) + t.gauss(0.05));
            const across = unit(cross(along, up));
            const count: usize = @max(4, @as(usize, @intFromFloat(17 * long / 0.235)));
            const half = along * splat(0.47 * long / @as(f32, @floatFromInt(count)));
            const tint = t.random.float(f32);
            for (0..count) |c| {
                const q = 0.05 + 0.95 * @as(f32, @floatFromInt(c)) / @as(f32, @floatFromInt(count - 1));
                const at = foot + along * splat(q * long) - up * splat(0.22 * long * q * q);
                const wide = 0.185 * long * (1 - 0.85 * std.math.pow(f32, q, 2.2)) + 0.0012;
                for ([_]f32{ 1, -1 }) |s| {
                    const out = unit(across * splat(s) + along * splat(0.32));
                    const tip = at + out * splat(wide) - up * splat(0.18 * wide);
                    const middle = at + out * splat(0.62 * wide);
                    // Each its own colour from rib to tip.
                    try quad(&m, "fern", .{ at - half * splat(0.9), middle - half * splat(1.02), tip + half * splat(0.1), at + half * splat(0.95) + out * splat(0.35 * wide) }, up + out * splat(0.25), .{ .{ tint, 0.9 }, .{ tint, 0.4 }, .{ tint, 0.05 }, .{ tint, 0.6 } });
                }
            }
        }
    }
    try t.write(m, t.numbered("frond_{d}", i));
}

/// Three folded hearts on a stalk.
fn sorrel(t: Tool, i: usize) !void {
    var m = t.mesh();
    const high = t.between(0.045, 0.080);
    const lean = [2]f32{ t.between(-0.02, 0.02), t.between(-0.02, 0.02) };
    var points: [9]V = undefined;
    var radii: [9]f32 = undefined;
    for (&points, &radii, 0..) |*p, *r, k| {
        const s = @as(f32, @floatFromInt(k)) / 8;
        const b = std.math.pow(f32, s, 1.6);
        p.* = .{ lean[0] * b, high * s, lean[1] * b };
        r.* = 0.0009 - 0.0003 * s;
    }
    const from = m.uvs.items.len;
    try m.tube("sorrel", &points, &radii, 5, 1);
    @memset(m.uvs.items[from..], .{ 0.5, 0.9 });
    const turn = t.between(0, 6);
    for (0..3) |k| {
        const a = turn + 2.094 * @as(f32, @floatFromInt(k)) + 0.08 * t.random.floatNorm(f32);
        const r = 0.0135 * t.between(0.85, 1.15);
        const droop = t.between(0.25, 0.75);
        const tint = t.random.float(f32);
        const first: u32 = @intCast(m.positions.items.len);
        const at = struct {
            fn at(along: f32, w: f32, size: f32, falls: f32) V {
                const notch = (1 - @abs(w)) * (1 - @abs(w));
                const half = (0.10 + 0.92 * std.math.pow(f32, along, 0.85)) * @sqrt(@max(1 - std.math.pow(f32, @max(along - 0.55, 0) / 0.62, 2), 0));
                const x = size * (1.18 * along - 0.20 * notch * along * along * along);
                const y = size * w * half;
                return .{ x, 0.42 * @abs(y) - x * falls - 9 * x * x, y };
            }
        }.at;
        const long = 9;
        const wide = 8;
        for (0..long + 1) |j| for (0..wide + 1) |q| {
            const along = @as(f32, @floatFromInt(j)) / long;
            const w = 2 * @as(f32, @floatFromInt(q)) / wide - 1;
            const p = at(along, w, r, droop);
            const n = cross(at(along, w + 0.05, r, droop) - at(along, w - 0.05, r, droop), at(@min(along + 0.05, 1), w, r, droop) - at(@max(along - 0.05, 0), w, r, droop));
            _ = try m.vertex(points[8] + spin(p, a), spin(n, a), .{ tint, 1 - along });
        };
        for (0..long) |j| for (0..wide) |q| try m.cell("sorrel", first, wide, @intCast(q), @intCast(j));
    }
    try t.write(m, t.numbered("sorrel_{d}", i));
}

/// `p` turned by `a` about y.
fn spin(p: V, a: f32) V {
    return .{ p[0] * @cos(a) - p[2] * @sin(a), p[1], p[0] * @sin(a) + p[2] * @cos(a) };
}

/// A turned shape of a mushroom's flesh, `rim` from its middle.
fn turned(t: Tool, m: *Mesh, flesh: Flesh, knots: []const [2]f32, rows: usize, sides: u32, rim: ?f32) !usize {
    const profile = try t.gpa.alloc([2]f32, rows);
    for (profile, 0..) |*p, k| p.* = curve(knots, @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(rows - 1)));
    const first = m.positions.items.len;
    try m.lathe("mushroom", profile, sides, .{ 1, 1 });
    for (m.positions.items[first..], m.uvs.items[first..]) |p, *uv| uv.* = .{ flesh.column(), if (rim) |r| 1 - std.math.clamp(std.math.hypot(p[0], p[2]) / r, 0.02, 0.98) else 0.5 };
    return first;
}

/// Catmull and Rom's curve through `knots` at `f`, 0 to 1.
fn curve(knots: []const [2]f32, f: f32) [2]f32 {
    const at = f * @as(f32, @floatFromInt(knots.len - 1));
    const k: usize = @min(@as(usize, @intFromFloat(at)), knots.len - 2);
    const s = at - @as(f32, @floatFromInt(k));
    var p: [2]f32 = undefined;
    for (&p, knots[k -| 1], knots[k], knots[k + 1], knots[@min(k + 2, knots.len - 1)]) |*o, a, b, c, d| o.* = 0.5 * (2 * b + s * (c - a) + s * s * (2 * a - 5 * b + 4 * c - d) + s * s * s * (3 * b - a - 3 * c + d));
    p[0] = @max(p[0], 1e-5);
    return p;
}

/// `n` gills under a cap, out from `a` to `b` (out and up), `deep` at the most.
fn gills(m: *Mesh, flesh: Flesh, a: [2]f32, b: [2]f32, n: usize, deep: f32) !void {
    for (0..n) |k| {
        const turn = std.math.tau * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n));
        const first: u32 = @intCast(m.positions.items.len);
        for (0..5) |j| {
            const s = @as(f32, @floatFromInt(j)) / 4;
            const r = a[0] + (b[0] - a[0]) * s;
            const y = a[1] + (b[1] - a[1]) * std.math.pow(f32, s, 1.6);
            for ([_]f32{ 0, deep * @sin(std.math.pi * std.math.clamp(0.86 * s + 0.12, 0, 1)) }) |down| _ = try m.vertex(.{ r * @cos(turn), y - down, r * @sin(turn) }, .{ -@sin(turn), 0, @cos(turn) }, .{ flesh.column(), 0.5 });
        }
        for (0..4) |j| {
            const c = first + 2 * @as(u32, @intCast(j));
            for ([_][3]u32{ .{ c, c + 1, c + 3 }, .{ c, c + 3, c + 2 }, .{ c, c + 3, c + 1 }, .{ c, c + 2, c + 3 } }) |face| try m.triangle("mushroom", face);
        }
    }
}

/// A small mushroom with a thin bell of a cap, which the light goes through.
fn bonnet(t: Tool, i: usize) !void {
    var m = t.mesh();
    const r: f32 = if (i == 0) 0.0125 else 0.0100;
    const h = r * @as(f32, if (i == 0) 1.0 else 1.25);
    const high: f32 = if (i == 0) 0.052 else 0.043;
    const cap = try turned(t, &m, .bonnet, &.{ .{ r * 0.1, h * 0.82 }, .{ r * 0.45, h * 0.62 }, .{ r * 0.80, h * 0.27 }, .{ r * 0.965, -0.0002 }, .{ r, 0.0002 }, .{ r * 0.86, h * 0.33 }, .{ r * 0.55, h * 0.74 }, .{ r * 0.20, h }, .{ 1e-5, h * 1.02 } }, 40, 60, r);
    // Creased over each gill.
    for (m.positions.items[cap..]) |*p| p[1] -= 0.00028 * std.math.clamp((std.math.hypot(p[0], p[2]) / r - 0.35) / 0.65, 0, 1) * (0.5 * @cos(30 * std.math.atan2(p[2], p[0])) + 0.5);
    try gills(&m, .bonnet_gill, .{ 0.0009, h * 0.74 }, .{ r * 0.955, h * 0.03 }, 30, h * 0.16);
    var points: [16]V = undefined;
    var radii: [16]f32 = undefined;
    const lean = [2]f32{ t.between(-0.010, 0.010), t.between(-0.010, 0.010) };
    for (&points, &radii, 0..) |*p, *q, k| {
        const s = @as(f32, @floatFromInt(k)) / 15;
        p.* = .{ lean[0] * @sin(2.2 * s), high * s, lean[1] * @sin(2.0 * s) };
        q.* = 0.0010 + 0.0005 * (1 - s) * (1 - s);
    }
    const top = points[15] - V{ 0, 0.72 * h, 0 };
    for (m.positions.items) |*p| p.* = @as(V, p.*) + top;
    const from = m.uvs.items.len;
    try m.tube("mushroom", &points, &radii, 9, 1);
    @memset(m.uvs.items[from..], .{ Flesh.bonnet_stem.column(), 0.5 });
    try t.write(m, t.numbered("bonnet_{d}", i));
}

/// A stout brown one, its cap 92 mm across.
fn bolete(t: Tool) !void {
    var m = t.mesh();
    const r = 0.046;
    const cap = try turned(t, &m, .bun, &.{ .{ r * 0.28, -0.003 }, .{ r * 0.5, -0.006 }, .{ r * 0.9, -0.0045 }, .{ r * 0.985, -0.002 }, .{ r, 0.0035 }, .{ r * 0.82, 0.019 }, .{ r * 0.45, 0.0325 }, .{ 1e-5, 0.036 } }, 60, 90, r);
    wobble(&m, cap, 0.035);
    _ = try turned(t, &m, .bun_stem, &.{ .{ 0.018, -0.074 }, .{ 0.0215, -0.06 }, .{ 0.018, -0.045 }, .{ 0.0140, -0.03 }, .{ 0.0130, 0 } }, 30, 48, null);
    for (m.positions.items) |*p| p[1] += 0.066;
    try t.write(m, "bolete");
}

fn wobble(m: *Mesh, first: usize, by: f32) void {
    for (m.positions.items[first..]) |*p| {
        const a = std.math.atan2(p[2], p[0]);
        const k = 1 + by * (0.6 * @sin(2 * a + 1) + 0.4 * @sin(3 * a + 4) + 0.25 * @sin(5 * a + 2));
        p[0] *= k;
        p[2] *= k;
    }
}

/// The red one with white warts.
fn agaric(t: Tool) !void {
    var m = t.mesh();
    const r = 0.040;
    const over = [_][2]f32{ .{ r * 0.3, 0.010 }, .{ r * 0.8, 0.003 }, .{ r * 0.985, -0.0012 }, .{ r, 0.0005 }, .{ r * 0.85, 0.009 }, .{ r * 0.45, 0.0185 }, .{ 1e-5, 0.021 } };
    const cap = try turned(t, &m, .fly, &over, 50, 90, r);
    wobble(&m, cap, 0.02);
    try gills(&m, .pale, .{ 0.006, 0.0085 }, .{ r * 0.97, 0.0005 }, 90, 0.0055);
    for (0..260) |k| {
        if (t.random.float(f32) < 0.45) continue;
        const f = @sqrt((@as(f32, @floatFromInt(k)) + 0.5) / 260) * 0.97;
        const a = golden * @as(f32, @floatFromInt(k));
        const p = curve(&over, 1 - 0.5 * f);
        const size = t.between(0.0010, 0.0032) * (1.1 - 0.5 * f);
        const from = m.uvs.items.len;
        try ball(&m, "mushroom", .{ p[0] * @cos(a), p[1], p[0] * @sin(a) }, V{ size, 0.55 * size, size }, t.way() * splat(3), 0.12, 6, 7);
        @memset(m.uvs.items[from..], .{ Flesh.pale.column(), 0.5 });
    }
    _ = try turned(t, &m, .pale, &.{ .{ 0.0118, -0.082 }, .{ 0.0095, -0.068 }, .{ 0.0068, -0.05 }, .{ 0.0066, -0.018 }, .{ 0.0140, -0.0155 }, .{ 0.0068, -0.012 }, .{ 0.0066, 0.010 } }, 48, 40, null);
    for (m.positions.items) |*p| p[1] += 0.074;
    try t.write(m, "agaric");
}

/// A ball of radii `size`, dented by up to `dent` of them in a pattern that `phase` picks.
pub fn ball(m: *Mesh, name: []const u8, at: V, size: V, phase: V, dent: f32, rings: u32, sides: u32) !void {
    const first: u32 = @intCast(m.positions.items.len);
    for (0..rings) |j| for (0..sides + 1) |i| {
        const up = std.math.pi * (@as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(rings - 1)) - 0.5);
        const a = -Mesh.around(i, sides);
        const n: V = .{ @cos(up) * @cos(a), @sin(up), @cos(up) * @sin(a) };
        const out = 1 + dent * (@sin(4 * n[0] + phase[0]) + @sin(6 * n[1] + phase[1]) + @sin(6 * n[2] + phase[2]));
        _ = try m.vertex(at + n * size * splat(out), n / size, .{ 20 * at[0] + 0.02 * @as(f32, @floatFromInt(i)), 20 * at[2] + 0.02 * @as(f32, @floatFromInt(j)) });
    };
    for (0..rings - 1) |j| for (0..sides) |i| try m.cell(name, first, sides, @intCast(i), @intCast(j));
}

fn grass(t: Tool, i: usize) !void {
    var m = t.mesh();
    for (0..26) |_| {
        const high = t.between(0.05, 0.17);
        const a = t.between(0, std.math.tau);
        const lean = t.between(0.15, 0.95);
        const out: V = .{ @cos(a), 0, @sin(a) };
        const off = t.between(0, 0.012);
        const tint = t.random.float(f32);
        const first: u32 = @intCast(m.positions.items.len);
        for (0..9) |k| {
            const s = @as(f32, @floatFromInt(k)) / 8;
            const p = out * splat(lean * high * s * s + off) + V{ 0, high * s * (1 - 0.28 * lean * s), 0 };
            const wide = V{ @sin(a), 0, -@cos(a) } * splat(0.0017 * (1 - std.math.pow(f32, s, 2.2)) + 0.00008);
            const n = V{ 0, 1, 0 } - out * splat(0.6);
            for ([_]f32{ -1, 0, 1 }) |x| _ = try m.vertex(p + wide * splat(x) - out * splat(if (x == 0) 0.0004 else 0), n + wide * splat(180 * x), .{ tint, 1 - s });
        }
        for (0..8) |y| for (0..2) |x| try m.cell("grass", first, 2, @intCast(x), @intCast(y));
    }
    try t.write(m, t.numbered("grass_{d}", i));
}

/// A dead twig, crooked and forked.
fn stick(t: Tool, i: usize) !void {
    var m = t.mesh();
    const step = 0.004;
    const long = 0.10 + 0.077 * @as(f32, @floatFromInt(i));
    const n: usize = @intFromFloat(long / step);
    const points = try t.gpa.alloc(V, n);
    const radii = try t.gpa.alloc(f32, n);
    const thick = t.between(0.0018, 0.0044);
    var drift: V = @splat(0);
    var p: V = .{ -0.5 * long, 0, 0 };
    for (points, radii, 0..) |*q, *r, k| {
        q.* = p;
        r.* = thick * (1 - 0.45 * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n - 1))) * (1 + 0.08 * t.random.floatNorm(f32));
        drift += t.gauss(0.033) * V{ 1, 0.5, 1 };
        p += unit(V{ 1, 0, 0 } + drift + t.gauss(0.05)) * splat(step);
    }
    try m.tube("bark", points, radii, 9, 3);
    for (0..2 + i % 3) |_| {
        const j = 4 + t.random.uintLessThan(usize, n - 8);
        var side: [12]V = undefined;
        var thin: [12]f32 = undefined;
        var q = points[j];
        const way = unit(points[j + 1] - points[j - 1] + t.gauss(0.9) * V{ 1, 0.4, 1 });
        for (&side, &thin, 0..) |*o, *r, k| {
            o.* = q;
            r.* = radii[j] * (0.6 - 0.3 * @as(f32, @floatFromInt(k)) / 11);
            q += unit(way + t.gauss(0.12)) * splat(step);
        }
        try m.tube("bark", &side, &thin, 6, 3);
    }
    try t.write(m, t.numbered("stick_{d}", i));
}

/// Bare soil at arm's length, 12 cm square: worn crumbs of every size, torn scraps of leaf and rootlets.
fn crumbs(t: Tool, i: usize) !void {
    var m = t.mesh();
    for (0..1250) |_| {
        const r = std.math.clamp(0.00074 * @exp(0.60 * t.random.floatNorm(f32)), 0.00026, 0.0042);
        const at: V = .{ t.between(-0.06, 0.06), r * t.between(0.05, 0.55), t.between(-0.06, 0.06) };
        const first = m.positions.items.len;
        const rings: u32 = if (r < 0.0006) 4 else if (r < 0.0016) 6 else 11;
        try worn(t, &m, at, V{ r * t.between(0.85, 1.2), r * t.between(0.6, 0.95), r * t.between(0.7, 1.05) }, rings, 2 * rings - 3);
        // Each crumb a column of its own.
        const tint = t.random.float(f32);
        for (m.uvs.items[first..]) |*uv| uv[0] = tint;
    }
    for (0..115) |_| {
        const r = std.math.clamp(0.0021 * @exp(0.45 * t.random.floatNorm(f32)), 0.0009, 0.0062);
        const at: V = .{ t.between(-0.06, 0.06), 0.0004 + r * t.between(0.05, 0.4), t.between(-0.06, 0.06) };
        const n = unit(V{ 0, 1, 0 } + t.gauss(0.3));
        const x = unit(cross(n, t.way()));
        const middle = [2]f32{ t.between(0.35, 0.75), t.between(0.15, 0.35) };
        const bend = [2]f32{ t.between(-0.38, 0.38), t.between(-0.3, 0.3) };
        const first: u32 = @intCast(m.positions.items.len);
        _ = try m.vertex(at, n, middle);
        const sides = 11;
        for (0..sides) |k| {
            const a = Mesh.around(k, sides);
            const out = t.between(0.5, 1.15);
            const u = out * @cos(a);
            const w = out * @sin(a);
            _ = try m.vertex(at + (x * splat(u) + cross(n, x) * splat(w) + n * splat(bend[0] * u * u + bend[1] * w * w)) * splat(r), n - x * splat(2 * bend[0] * u) - cross(n, x) * splat(2 * bend[1] * w), .{ middle[0] + 0.045 * u, middle[1] + 0.045 * w });
        }
        for (0..sides) |k| try m.triangle("leaf_brown", .{ first, first + 1 + @as(u32, @intCast(k)), first + 1 + @as(u32, @intCast((k + 1) % sides)) });
    }
    for (0..12) |_| {
        var points: [9]V = undefined;
        var radii: [9]f32 = undefined;
        var way = unit(t.way() * V{ 1, 0.05, 1 });
        var p: V = .{ t.between(-0.05, 0.05), t.between(0.0004, 0.0022), t.between(-0.05, 0.05) };
        const long = t.between(0.012, 0.035);
        for (&points, &radii, 0..) |*q, *r, k| {
            q.* = p;
            r.* = 0.00028 - 0.00002 * @as(f32, @floatFromInt(k));
            way = unit(way + t.gauss(0.3) * V{ 1, 0.15, 1 });
            p += way * splat(long / 8);
        }
        try m.tube("bark", &points, &radii, 5, 3);
    }
    try t.write(m, t.numbered("crumbs_{d}", i));
}

/// A crumb: a polyhedron with worn edges.
fn worn(t: Tool, m: *Mesh, at: V, size: V, rings: u32, sides: u32) !void {
    var faces: [11]V = undefined;
    for (&faces) |*f| f.* = t.way() / splat(t.between(0.60, 1.0));
    const phase = t.way() * splat(3);
    const first: u32 = @intCast(m.positions.items.len);
    const out = struct {
        fn out(n: V, planes: []const V, ph: V) f32 {
            var sum: f32 = 1e-9;
            for (planes) |f| sum += std.math.pow(f32, @max(layout.dot(n, f), 0), 9);
            return @min(std.math.pow(f32, sum, -1.0 / 9.0), 1.35) * (1 + 0.05 * (@sin(7 * n[0] + ph[0]) + @sin(8 * n[1] + ph[1]) + @sin(9 * n[2] + ph[2])));
        }
    }.out;
    for (0..rings) |j| for (0..sides + 1) |i| {
        const up = std.math.pi * (@as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(rings - 1)) - 0.5);
        const a = -Mesh.around(i, sides);
        const n: V = .{ @cos(up) * @cos(a), @sin(up), @cos(up) * @sin(a) };
        const e = 0.12;
        const east = unit(cross(.{ 0, 1, 0.001 }, n));
        const north = cross(n, east);
        const p = n * splat(out(n, &faces, phase));
        const dx = unit(n + east * splat(e));
        const dy = unit(n + north * splat(e));
        const normal = cross((dx * splat(out(dx, &faces, phase)) - p) * size, (dy * splat(out(dy, &faces, phase)) - p) * size);
        _ = try m.vertex(at + p * size, normal, .{ 0, 30 * at[2] + 12 * p[1] * size[1] + 6 * p[0] * size[0] });
    };
    for (0..rings - 1) |j| for (0..sides) |i| try m.cell("soil", first, sides, @intCast(i), @intCast(j));
}

/// An acorn 26 mm long on its side's axis, its tip up and its middle at the origin: nut, cup and stalk.
fn acorn(t: Tool) !void {
    var m = t.mesh();
    const r = 0.0084;
    const l = 0.0262;
    const shell = [_][2]f32{ .{ 1e-5, -l * 0.43 }, .{ r * 0.4, -l * 0.42 }, .{ r * 0.80, -l * 0.33 }, .{ r * 0.97, -l * 0.16 }, .{ r, 0 }, .{ r * 0.94, l * 0.18 }, .{ r * 0.70, l * 0.36 }, .{ 0.0030, l * 0.470 }, .{ 0.0009, l * 0.505 }, .{ 0.0004, l * 0.538 }, .{ 1e-5, l * 0.545 } };
    var profile: [90][2]f32 = undefined;
    for (&profile, 0..) |*p, k| p.* = curve(&shell, @as(f32, @floatFromInt(k)) / 89);
    const from = m.uvs.items.len;
    try m.lathe("nut", &profile, 72, .{ 1, 1 });
    for (m.uvs.items[from..], m.positions.items[from..]) |*uv, p| uv[1] = std.math.clamp((p[1] + 0.4 * l) / (0.945 * l), 0.01, 0.99);

    // The cup's scales lie in the spiral that a pine cone's do.
    const cup = [_][2]f32{ .{ 1e-5, -0.0110 }, .{ 0.0035, -0.0108 }, .{ 0.0078, -0.0078 }, .{ 0.0098, -0.0022 }, .{ 0.0099, 0.0012 }, .{ 0.0093, 0.0017 }, .{ 0.0086, 0.0010 }, .{ 0.0084, -0.0040 } };
    const rows: usize = 170;
    const sides: usize = 260;
    const points = try t.gpa.alloc(V, (rows + 1) * (sides + 1));
    const relief = try t.gpa.alloc(f32, points.len);
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const f = @as(f32, @floatFromInt(j)) / rows;
        const a = -Mesh.around(i, sides);
        const s = @min(f / 0.72, 1);
        var high: f32 = 0;
        for (0..210) |k| {
            const s0 = @sqrt((@as(f32, @floatFromInt(k)) + 0.5) / 210);
            const ds = 10.5 * (s - s0);
            if (@abs(ds) > 1.2) continue;
            const da = (@mod(a - golden * @as(f32, @floatFromInt(k)) + std.math.pi, std.math.tau) - std.math.pi) * @max(s0, 0.06) * 9;
            const q = ds * ds + da * da * (1 + 0.5 * std.math.clamp(-ds, -1, 1));
            high = @max(high, std.math.pow(f32, std.math.clamp(1 - 0.85 * q, 0, 1), 0.6) * (0.55 + 0.45 * std.math.clamp(0.4 - ds, 0, 1)));
        }
        const rim = std.math.clamp((0.76 - f) / 0.05, 0, 1);
        var p = curve(&cup, f);
        const out = 0.00085 * high * rim / (std.math.hypot(p[0], p[1] + 0.001) + 1e-9);
        p = .{ p[0] * (1 + out), p[1] + (p[1] + 0.001) * out };
        points[j * (sides + 1) + i] = .{ p[0] * @cos(a), p[1], p[0] * @sin(a) };
        relief[j * (sides + 1) + i] = high * rim;
    };
    const first: u32 = @intCast(m.positions.items.len);
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const row = j * (sides + 1);
        const along = points[@min(j + 1, rows) * (sides + 1) + i] - points[(j -| 1) * (sides + 1) + i];
        const round = points[row + (i + 1) % sides] - points[row + (i + sides - 1) % sides];
        _ = try m.vertex(points[row + i], if (j == 0) V{ 0, -1, 0 } else cross(round, along), .{ 3 * @as(f32, @floatFromInt(i)) / sides, 0.98 - 0.96 * relief[row + i] });
    };
    for (0..rows) |j| for (0..sides) |i| try m.cell("cup", first, sides, @intCast(i), @intCast(j));

    var stalk: [15]V = undefined;
    var thick: [15]f32 = undefined;
    for (&stalk, &thick, 0..) |*p, *q, k| {
        const s = @min(@as(f32, @floatFromInt(k)) / 13, 1);
        p.* = .{ 0.0022 * s * s, -0.0104 - 0.0085 * s - @as(f32, if (k == 14) 0.0003 else 0), 0.0010 * s * s };
        q.* = if (k == 14) 1e-5 else 0.00125 + 0.0005 * @exp(-std.math.pow(f32, (1 - s) / 0.12, 2));
    }
    const at = m.uvs.items.len;
    try m.tube("cup", &stalk, &thick, 14, 1);
    for (m.uvs.items[at..]) |*uv| uv[1] = 0.5;
    try t.write(m, "acorn");
}
