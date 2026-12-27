//! Oak leaves in winter, dry and brown, curled and torn, one autumn's on the crumbs of the last, with a few twigs between.
//! Every leaf is a bent sheet that fell on those before it.

const std = @import("std");
const material = @import("material");
const space = material.space;
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const lerp = material.lerp;
const Color = material.Color;
const V = space.V;

pub const size = .{ 2, 2 };
pub const finish: material.Finish = .{ .vary = 0.8, .specular = 0.7 };

pub fn make(m: material.Maker) !material.Surface {
    const out = try soil(m);
    try leaves(m, out, &.{
        .{ .count = 16000, .long = .{ 0.018, 0.045 }, .age = .{ 0.4, 0.9 }, .torn = 1, .drape = 0.6, .curl = 0.7 },
        .{ .count = 12000, .long = .{ 0.030, 0.060 }, .age = .{ 0.2, 0.7 }, .torn = 0.7, .drape = 0.5 },
        .{ .count = 15000, .long = .{ 0.030, 0.066 }, .age = .{ 0, 0.45 }, .torn = 0.45, .drape = 0.45, .twigs = 160 },
        .{ .count = 620, .long = .{ 0.050, 0.095 }, .age = .{ 0, 0.2 }, .torn = 0.2, .drape = 0.35, .twigs = 12, .curl = 1.1, .colors = .{ .{ 0.320, 0.222, 0.158 }, .{ 0.190, 0.124, 0.086 } } },
    }, 1);
    // Rain and their own weight laid them down.
    const broad = try m.blur(out.height, 0.026);
    for (out.height, broad) |*h, b| h.* = 0.84 * (h.* - 0.88 * b);
    // Little light gets down between them, and dust and rot stay there.
    const open = try m.openness(out.height, 0.012);
    for (out.color, open) |*c, o| c.* = shade(c.*, 0.58 + 0.42 * smooth(0.25, 0.85, o));
    return out;
}

/// Soil in crumbs, half of it last year's leaves.
pub fn soil(m: material.Maker) !material.Surface {
    const swell = try m.noise(.{ .size = .{ 0.5, 0.5 }, .seed = 1, .octaves = 4 });
    const crumb = try m.noise(.{ .size = .{ 0.012, 0.012 }, .seed = 2, .octaves = 5, .gain = 0.75 });
    const out = try m.surface();
    for (out.height, out.color, out.roughness, swell, crumb) |*h, *c, *r, s, g| {
        h.* = 0.010 * s + 0.0014 * g;
        c.* = shade(.{ 0.086, 0.057, 0.040 }, 1 + 0.25 * g);
        r.* = 0.92;
    }
    return out;
}

/// One fall of leaves.
pub const Falls = struct {
    /// On the tile, and metres the smallest and the largest are long.
    count: u32,
    long: [2]f32,
    /// 0 fallen today, 1 rotten.
    age: [2]f32 = .{ 0, 0.5 },
    /// The share of them that lost pieces, and how much of them.
    torn: f32 = 0.3,
    drape: f32 = 0.4,
    /// How much they curl.
    curl: f32 = 1,
    /// Twigs that fall with them.
    twigs: u32 = 0,
    /// The chance of each kind: lobed as an oak's, oval as a beech's, with fingers as a maple's.
    kinds: [3]f32 = .{ 0.84, 0.08, 0.08 },
    /// Dry from the palest to the darkest, for `age` 0; the old go black.
    colors: [2]Color = .{ .{ 0.246, 0.162, 0.114 }, .{ 0.158, 0.101, 0.071 } },
};

const Kind = enum { oak, beech, maple, twig };
const Leaf = struct {
    kind: Kind,
    /// Metres from its stalk to its tip, and half its width.
    long: f32,
    wide: f32,
    color: Color,
    age: f32,
    torn: f32,
    /// Where it is in the noise, so that no two are alike.
    own: V,
    /// Lobes on each side, how deep the bays between them go, and how far they lean to the tip.
    lobes: f32,
    deep: f32,
    lean: f32,

    /// Whether there is any of it `on[0]` of the way from its stalk to its tip and `on[1]` of the way to its side.
    pub fn has(l: Leaf, on: V) bool {
        if (l.kind == .twig) return true;
        const u = on[0];
        const v = on[1];
        const side = @abs(v) * l.wide;
        if (u < 0.02) return side < 0.00065 + 0.0006 * smooth(-0.16, -0.22, u) and u > -0.22 + 0.2 * l.torn;
        const q = V{ u * l.long, v * l.wide, 0 };
        const ragged = 0.024 * space.layers(q * space.splat(260) + l.own, 5, 3);
        if (l.outline(u, v) + ragged * (0.4 + l.age + l.torn) < 0) return false;
        // What was eaten and broken off.
        const gone = space.layers(q * space.splat(34) + l.own, 6, 5) + 0.35 * smooth(0.35, 1, @abs(v)) + 0.3 * smooth(0.6, 1, u);
        return gone < 1.55 - 1.25 * l.torn;
    }

    /// How far inside its edge a point is, as a share of its half width.
    fn outline(l: Leaf, u: f32, v: f32) f32 {
        const a = @abs(v);
        switch (l.kind) {
            .maple => {
                const p = [2]f32{ u - 0.24, v * l.wide / l.long };
                const far = @sqrt(p[0] * p[0] + p[1] * p[1]);
                const turn = @abs(std.math.atan2(p[1], p[0]));
                var reach: f32 = 0.10;
                for ([_]f32{ 0, 0.98, 2.0 }, [_]f32{ 0.76, 0.62, 0.36 }) |way, long| {
                    const off = @abs(turn - way) / 0.52;
                    reach = @max(reach, long * (1 - 0.62 * std.math.pow(f32, off, 0.75)) * (1 - 0.10 * tri(off * 2.2)));
                }
                return (reach - far) * 1.6;
            },
            .beech => return @sqrt(@max(0, 1 - std.math.pow(f32, @abs(2 * u - 0.92) / 1.08, 2.3))) * (1 - 0.03 * tri(9 * u - 1.2 * a)) - a,
            else => {
                // Widest past its middle, each lobe with bays of its own depth.
                const body = std.math.pow(f32, smooth(-0.12, 0.68, u), 0.8) * @sqrt(@max(0, 1 - std.math.pow(f32, @max(0, u - 0.45) / 0.55, 2.4)));
                const s: f32 = if (v < 0) 0.37 else 0;
                const along = l.lobes * (u - l.lean * 0.5 * a) + s;
                const own = space.noise(.{ @floor(along) * 7.3, s * 31, l.own[2] }, 7);
                const bay = std.math.pow(f32, tri(along), 1.3) * l.deep * (0.8 + 0.5 * own) * smooth(1.02, 0.80, u);
                return body * (1 - bay) - a;
            },
        }
    }

    /// How near a vein is: 1 on the rib, less on the lesser ones, and how far between two of them.
    fn veins(l: Leaf, u: f32, v: f32) [2]f32 {
        const side = @abs(v) * l.wide;
        const rib = smooth(0.0011 * (1.25 - u), 0.0003, side);
        if (l.kind == .maple) {
            const p = [2]f32{ u - 0.24, v * l.wide / l.long };
            const turn = @abs(std.math.atan2(p[1], p[0]));
            var near: f32 = 1;
            for ([_]f32{ 0, 0.98, 2.0 }) |way| near = @min(near, @abs(turn - way) * @sqrt(p[0] * p[0] + p[1] * p[1]) * l.long);
            return .{ @max(rib, smooth(0.0009, 0.0002, near)), smooth(0, 0.008, near) };
        }
        const s: f32 = if (v < 0) 0.37 else 0;
        const many: f32 = if (l.kind == .oak) l.lobes else 8;
        const along = many * (u - l.lean * 0.5 * @abs(v)) + s + 0.03 * space.noise(.{ 6 * u, 4 * v, l.own[0] }, 8);
        const off = @abs(along - @round(along)) * l.long / many;
        return .{ @max(rib, 0.65 * smooth(0.0007, 0.0002, off) * smooth(1.1, 0.7, @abs(v))), smooth(0, 0.5, off * many / l.long) };
    }

    fn paint(l: Leaf, on: V) Look {
        if (l.kind == .twig) {
            const n = space.layers(V{ on[0] * 6, on[1] * 160, 0 } + l.own, 9, 4);
            const ring = smooth(0.12, 0.02, tri(on[1] * 9 + 0.1 * n));
            return .{ .color = shade(l.color, 1 + 0.25 * n - 0.25 * ring), .roughness = 0.85, .height = 0.00008 * n };
        }
        const u = on[0];
        const v = on[1];
        if (u < 0.02) return .{ .color = shade(l.color, 0.80), .roughness = 0.6, .height = 0.0004 };
        const q = V{ u * l.long, v * l.wide, 0 };
        const cell = space.cells(q * space.splat(620) + l.own, 10);
        const net = cell.next - cell.near;
        const fine = space.layers(q * space.splat(900) + l.own, 11, 2);
        const blot = space.layers(q * space.splat(45) + l.own, 12, 5);
        const slow = space.layers(q * space.splat(16) + l.own, 13, 3);
        const vein = l.veins(u, v);
        const edge = smooth(0.22, 0.0, l.outline(u, v));
        // Its back is paler and dull, with the veins standing out; its face has them sunk.
        const back = on[2] < 0;
        var c = if (back) mix(l.color, .{ 0.235, 0.165, 0.115 }, 0.30) else l.color;
        c = shade(c, 1 + 0.15 * slow + 0.08 * blot + 0.04 * fine - 0.10 * smooth(0.12, 0, net));
        c = mix(c, shade(c, 0.45), (0.12 + 0.5 * l.age) * smooth(0.55, 1.4, blot + 0.4 * edge));
        c = mix(c, shade(c * Color{ 0.95, 1, 1.05 }, 1.35), 0.5 * smooth(0.6, 1.4, slow - 0.3 * blot));
        c = mix(c, shade(c, if (back) 1.35 else 1.18), 0.7 * vein[0]);
        const face: f32 = if (back) 1 else -1;
        return .{
            .color = c,
            .roughness = std.math.clamp((if (back) @as(f32, 0.68) else 0.52) + 0.05 * blot + 0.12 * l.age, 0.35, 0.95),
            .height = face * (0.00026 * vein[0] - 0.00012 * vein[1]) + 0.00005 * smooth(0, 0.2, net) + 0.00005 * fine,
        };
    }
};

pub fn leaves(m: material.Maker, out: material.Surface, falls: []const Falls, seed: u32) !void {
    var prng: std.Random.DefaultPrng = .init(seed);
    const r = prng.random();
    var pile: material.Pile = try .init(m, out.height);
    var all: std.ArrayList(Leaf) = .empty;
    for (falls) |f| for (0..f.count + f.twigs) |k| {
        const fall: material.Fall = .{ .at = .{ r.float(f32) * m.size[0], r.float(f32) * m.size[1] }, .turn = std.math.tau * r.float(f32), .roam = 0.03, .tries = 6, .sunk = 0.33 + 0.2 * r.float(f32), .drape = f.drape * (0.4 + 1.2 * r.float(f32)) };
        // Twigs come between the leaves, not after them.
        if (r.float(f32) * @as(f32, @floatFromInt(f.count + f.twigs)) < @as(f32, @floatFromInt(f.twigs)) and k > 0) {
            const long = 0.06 * @exp(0.6 * r.floatNorm(f32));
            const leaf: Leaf = .{ .kind = .twig, .long = long, .wide = 0.0009 + 0.012 * long * r.float(f32), .color = shade(mix(.{ 0.060, 0.042, 0.030 }, .{ 0.180, 0.140, 0.105 }, r.float(f32)), 1), .age = r.float(f32), .torn = 0, .own = at(r), .lobes = 0, .deep = 0, .lean = 0 };
            const mesh = try twig(m.gpa, leaf, r);
            _ = try pile.lay(mesh, .{ .at = fall.at, .turn = fall.turn, .sunk = 0.2 }, leaf);
            try all.append(m.gpa, leaf);
            continue;
        }
        const x = r.float(f32) * (f.kinds[0] + f.kinds[1] + f.kinds[2]);
        const kind: Kind = if (x < f.kinds[0]) .oak else if (x < f.kinds[0] + f.kinds[1]) .beech else .maple;
        const long = f.long[0] + (f.long[1] - f.long[0]) * r.float(f32);
        const age = std.math.clamp(f.age[0] + (f.age[1] - f.age[0]) * r.float(f32), 0, 1);
        const warm = 0.065 * r.floatNorm(f32);
        const leaf: Leaf = .{
            .kind = kind,
            .long = long,
            .wide = long * switch (kind) {
                .oak => 0.23 + 0.11 * r.float(f32),
                .beech => 0.24 + 0.08 * r.float(f32),
                else => 0.52,
            },
            .color = shade(mix(f.colors[0], f.colors[1], std.math.pow(f32, r.float(f32), 0.9)) * Color{ 1 + warm, 1, 1 - warm + 0.06 * r.floatNorm(f32) }, @exp(0.11 * r.floatNorm(f32) - 0.7 * age * age)),
            .age = age,
            .torn = if (r.float(f32) < 0.35 + f.torn) f.torn * (0.3 + 0.7 * r.float(f32)) else 0.06,
            .own = at(r),
            .lobes = 2.6 + 1.2 * r.float(f32),
            .deep = 0.78 + 0.32 * r.float(f32),
            .lean = 0.35 + 0.3 * r.float(f32),
        };
        const mesh = try sheet(m.gpa, leaf, f.curl * (0.5 + 0.8 * r.float(f32)), r);
        _ = try pile.lay(mesh, fall, leaf);
        try all.append(m.gpa, leaf);
    };
    for (pile.piece, pile.on, out.height, out.color, out.roughness) |id, on, *h, *c, *rough| {
        if (id == material.Pile.none) continue;
        const look = all.items[id].paint(on);
        c.* = look.color;
        rough.* = look.roughness;
        h.* += look.height;
    }
}

fn at(r: std.Random) V {
    return .{ 90 * r.float(f32), 90 * r.float(f32), 90 * r.float(f32) };
}

/// A leaf as it dried: bent along its rib, rolled across it, and buckled between its veins.
fn sheet(gpa: std.mem.Allocator, leaf: Leaf, curl: f32, r: std.Random) !material.Mesh {
    const rows = 40;
    const columns = 26;
    var mesh: material.Mesh = .{ .gpa = gpa };
    const up: f32 = if (r.float(f32) < 0.72) 1 else -1;
    const roll = up * curl * (0.45 + 1.4 * r.float(f32)) / leaf.wide;
    const tight = curl * 1.2 * r.float(f32);
    const bow = curl * 1.1 * r.floatNorm(f32) / leaf.long;
    const hook = up * curl * 1.6 * r.float(f32) / leaf.long;
    const twist = curl * 0.7 * r.floatNorm(f32);
    const buckle = 0.24 * leaf.wide * curl * (0.4 + r.float(f32));
    var x: f32 = 0;
    var y: f32 = 0;
    for (0..rows + 1) |i| {
        // The first of it is its stalk.
        const u = -0.22 + 1.22 * @as(f32, @floatFromInt(i)) / rows;
        const way = leaf.long * (bow * u + hook * u * @abs(u) * @max(0, u));
        const step = leaf.long * 1.22 / rows;
        if (i > 0) {
            x += step * @cos(way);
            y += step * @sin(way);
        }
        for (0..columns + 1) |j| {
            const v = 2 * @as(f32, @floatFromInt(j)) / columns - 1;
            const w = v * leaf.wide;
            const bend = roll * (1 + tight * @max(0, u));
            const turn = std.math.clamp(bend * w, -2.4, 2.4);
            const k = if (@abs(bend) < 1e-3) 1e-3 else bend;
            const wave = buckle * space.layers(V{ 3.4 * u, 1.7 * v, 0 } + leaf.own, 3, 2) * smooth(0, 0.35, @abs(v));
            const side = @sin(turn) / k;
            const rise = (1 - @cos(turn)) / k + wave;
            const lean = twist * u;
            _ = try mesh.vertex(.{ x - rise * @sin(way), y + rise * @cos(way) * @cos(lean) + side * @sin(lean), side * @cos(lean) }, .{ 0, 1, 0 }, .{ u, v });
        }
    }
    for (0..rows) |i| for (0..columns) |j| try mesh.cell("leaf", 0, columns, @intCast(j), @intCast(i));
    return mesh;
}

fn twig(gpa: std.mem.Allocator, leaf: Leaf, r: std.Random) !material.Mesh {
    var mesh: material.Mesh = .{ .gpa = gpa };
    var points: [9]V = undefined;
    var radii: [9]f32 = undefined;
    var turn: f32 = 0;
    var p: V = .{ -0.5 * leaf.long, 0, 0 };
    for (&points, &radii, 0..) |*q, *b, i| {
        q.* = p;
        b.* = leaf.wide * (1 - 0.05 * @as(f32, @floatFromInt(i)) + 0.25 * r.float(f32));
        turn += 0.22 * r.floatNorm(f32);
        p += V{ @cos(turn), 0.1 * r.floatNorm(f32), @sin(turn) } * space.splat(leaf.long / 8);
    }
    try mesh.tube("twig", &points, &radii, 7, 1);
    return mesh;
}

const Look = struct { color: Color, roughness: f32, height: f32 };

fn tri(x: f32) f32 {
    return @abs(2 * (x - @floor(x)) - 1);
}
