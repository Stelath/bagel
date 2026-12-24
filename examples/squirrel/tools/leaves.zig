//! Oak leaves by the bend they have taken: those on the ground, on the shoots near the eye and in the crowns. After
//! `meshlib.leaf` and `geo_trees.py` of the film (README.md).

const std = @import("std");
const layout = @import("layout");
const outline = @import("oak_leaf");
const Tool = @import("shapes.zig").Tool;
const Mesh = @import("material").Mesh;
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;

/// The ages of oak_leaves.zig, youngest first.
pub const ages = [_][]const u8{ "leaf_green", "leaf_deep_green", "leaf_turning", "leaf_yellow", "leaf_orange", "leaf_brown", "leaf_dark", "leaf_tan" };

pub const Leaf = struct {
    /// Which outline it has.
    kind: usize,
    rows: u32,
    across: u32,
    /// Its sides up from the rib, a share of their width.
    fold: f32 = 0.22,
    /// Radians it bends up from foot to tip, and four times those from side to side, and how far it is wrung.
    curl: f32 = 0.5,
    roll: f32 = 0.25,
    twist: f32 = 0.15,
    /// How wavy its edge is.
    wave: f32 = 0.02,
    phase: [2]f32 = .{ 0, 0 },
    stalk: bool = false,
    /// Shows its underside.
    under: bool = false,

    /// Where it is at `along` and `side`: along x from its foot, across, and up from its face, a leaf long.
    fn at(l: Leaf, along: f32, side: f32) V {
        const x, const y = outline.at(along, side, @floatFromInt(l.kind));
        const edge = @abs(side);
        const up = l.fold * @abs(y) + l.wave * @sin(9 * x + l.phase[0]) * std.math.pow(f32, edge, 1.5) * std.math.sign(side) + 0.8 * l.wave * @cos(13 * x + l.phase[1]) * edge * edge;
        const across = arc(y, up, 4 * l.roll);
        const turn = l.twist * (x - 0.3);
        const wrung = [2]f32{ across[0] * @cos(turn) - across[1] * @sin(turn), across[0] * @sin(turn) + across[1] * @cos(turn) };
        const bent = arc(x, wrung[1], l.curl);
        return .{ bent[0], wrung[0], bent[1] };
    }

    /// `x` along and `up` from a line bent by `by` radians a unit.
    fn arc(x: f32, up: f32, by: f32) [2]f32 {
        const k = if (@abs(by) < 1e-3) 1e-3 else by;
        return .{ @sin(x * k) / k - up * @sin(x * k), (1 - @cos(x * k)) / k + up * @cos(x * k) };
    }

    /// Puts it on `m` in `name`, `long` metres from `foot` along `way`, its face towards `face`.
    pub fn put(l: Leaf, m: *Mesh, name: []const u8, foot: V, way: V, face: V, long: f32) !void {
        const x = unit(way);
        const y = unit(cross(face, x));
        const z = cross(x, y);
        const first: u32 = @intCast(m.positions.items.len);
        for (0..l.rows + 1) |j| for (0..l.across + 1) |i| {
            const along = @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(l.rows));
            const side = 1 - 2 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(l.across));
            const e = 0.02;
            const n = cross(l.at(@min(along + e, 1), side) - l.at(@max(along - e, 0), side), l.at(along, side + e) - l.at(along, side - e));
            const p = l.at(along, side);
            _ = try m.vertex(foot + (x * splat(p[0]) + y * splat(p[1]) + z * splat(p[2])) * splat(long), x * splat(n[0]) + y * splat(n[1]) + z * splat(n[2]), outline.onImage(outline.at(along, side, @floatFromInt(l.kind)), l.under));
        };
        for (0..l.rows) |j| for (0..l.across) |i| try m.cell(name, first, l.across, @intCast(i), @intCast(j));
        if (!l.stalk) return;
        var points: [5]V = undefined;
        for (&points, 0..) |*p, k| {
            const q = -0.13 + 0.0375 * @as(f32, @floatFromInt(k));
            p.* = foot + (x * splat(q) - z * splat(0.25 * q * q + 0.004)) * splat(long);
        }
        const from = m.uvs.items.len;
        try m.tube(name, &points, &.{ 0.011 * long, 0.010 * long, 0.009 * long, 0.008 * long, 0.007 * long }, 5, 1);
        @memset(m.uvs.items[from..], outline.onImage(.{ 0.05, 0 }, l.under));
    }
};

/// The leaves on the ground, most of them dried into their own shape.
pub fn fallen(t: Tool) !void {
    for (layout.fallen, 0..) |age, i| {
        const dry = age >= 4;
        var m = t.mesh();
        const l: Leaf = .{
            .kind = age,
            .rows = 64,
            .across = 10,
            .fold = t.between(0.05, 0.35),
            .curl = if (dry) t.between(-1.3, 1.5) else t.between(-0.4, 0.7),
            .roll = if (dry) t.between(-0.9, 1.25) else t.between(-0.2, 0.5),
            .twist = if (dry) t.between(-1.1, 1.1) else t.between(-0.4, 0.4),
            .wave = if (dry) t.between(0.02, 0.06) else 0.02,
            .phase = .{ t.between(0, 6), t.between(0, 6) },
            .stalk = true,
            .under = i % 4 == 3,
        };
        try l.put(&m, ages[age], .{ -0.045, 0, 0 }, .{ 1, 0, 0 }, .{ 0, 1, 0 }, 0.1);
        try t.write(m, t.numbered("fallen_{d}", i));
    }
}

/// Squares of ground covered in leaves, for where the eye does not come near.
pub fn carpets(t: Tool) !void {
    for (0..3) |i| {
        var m = t.mesh();
        for (0..620) |_| {
            const turn = t.between(0, std.math.tau);
            const age = t.pick(&.{ 0, 0, 0.04, 0.09, 0.25, 0.30, 0.17, 0.15 });
            const l: Leaf = .{ .kind = age, .rows = 8, .across = 2, .fold = 0.2, .curl = t.between(-0.9, 1.3), .roll = t.between(-0.5, 0.9), .twist = 0.4, .wave = 0.03 };
            try l.put(&m, ages[age], .{ t.between(-0.75, 0.75), t.between(0.002, 0.03), t.between(-0.75, 0.75) }, .{ @cos(turn), 0, @sin(turn) }, V{ 0, 1, 0 } + t.gauss(0.38), t.between(0.075, 0.125));
        }
        try t.write(m, t.numbered("carpet_{d}", i));
    }
}

/// Something woody that wanders from `at` along `way` as it grows, drawn towards `pull` a metre.
const Shoot = struct { at: V, way: V, long: f32, from: f32, to: f32, step: f32, wander: f32, pull: V };
const Wood = struct { points: []V, radii: []f32 };

fn grow(t: Tool, s: Shoot) !Wood {
    const n: usize = @max(3, @as(usize, @intFromFloat(s.long / s.step)));
    const w: Wood = .{ .points = try t.gpa.alloc(V, n + 1), .radii = try t.gpa.alloc(f32, n + 1) };
    var way = unit(s.way);
    var p = s.at;
    for (w.points, w.radii, 0..) |*q, *r, i| {
        q.* = p;
        r.* = s.from + (s.to - s.from) * std.math.pow(f32, @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n)), 0.85);
        way = unit(way + t.gauss(s.wander) + s.pull * splat(s.step));
        p += way * splat(s.long / @as(f32, @floatFromInt(n)));
    }
    return w;
}

/// `lean` radians off `way`, `turn` round it.
fn off(way: V, lean: f32, turn: f32) V {
    const a = unit(cross(way, .{ 0.31, 0.93, 0.2 }));
    return unit(unit(way) * splat(@cos(lean)) + (a * splat(@cos(turn)) + cross(unit(way), a) * splat(@sin(turn))) * splat(@sin(lean)));
}

/// How a tree branches: boughs off its stem, branches off those, twigs off those, and leaves.
pub const Crown = struct {
    /// Metres up to the first bough and to the top.
    from: f32,
    top: f32,
    boughs: usize,
    bough: [2]f32,
    branches: f32,
    branch: [2]f32 = .{ 0.7, 1.5 },
    twigs: usize = 8,
    twig: [2]f32 = .{ 0.25, 0.5 },
    leaves: usize = 18,
    leaf: f32 = 0.125,
    rise: f32 = 0.19,
    /// How many leaves there are of each age, next to the others.
    ages: []const f32,
    /// Rows of each leaf, and what it is painted with: the four ages in crown.zig, or each its own.
    rows: u32 = 4,
    near: bool = false,
    /// Where its tree stands, if its leaves must let the sun by (`layout.shade`).
    clear: ?V = null,
};

/// The crown of a stem whose axis is `stem` and radius `thick`, by height.
pub fn crown(t: Tool, m: *Mesh, c: Crown, stem: anytype) !void {
    var turn = t.between(0, std.math.tau);
    const heights = try t.gpa.alloc(f32, c.boughs);
    for (heights) |*h| h.* = std.math.pow(f32, t.between(@sqrt(c.from), @sqrt(c.top * 0.985)), 2);
    std.mem.sort(f32, heights, {}, std.sort.asc(f32));
    for (heights) |y| {
        turn += 2.4 + 0.35 * t.random.floatNorm(f32);
        const q = (y - c.from) / (c.top - c.from);
        const long = t.between(c.bough[0], c.bough[1]) * (1 - 0.62 * std.math.pow(f32, q, 1.6)) * @as(f32, if (q > 0.08) 1 else 0.75);
        const lean = t.between(1.01, 1.43) - 0.49 * q;
        const b = try grow(t, .{ .at = stem.at(y), .way = off(stem.at(y + 0.1) - stem.at(y - 0.1), lean, turn), .long = long, .from = 0.42 * stem.thick(y) + 0.006 * long / 3, .to = 0.002 * long + 0.0004, .step = @min(0.22, long / 8), .wander = 0.10, .pull = .{ 0, c.rise, 0 } });
        try m.tube("bark", b.points, b.radii, if (c.near) 10 else 8, 0.6);
        const count: usize = @intFromFloat(@max(3, c.branches * long / c.bough[1]));
        var around = t.between(0, std.math.tau);
        for (0..count) |k| {
            const f = 0.22 + 0.78 * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(count - 1));
            const j = @max(1, @as(usize, @intFromFloat(f * @as(f32, @floatFromInt(b.points.len - 1)))));
            around += 2.4 + 0.4 * t.random.floatNorm(f32);
            const way = off(b.points[j] - b.points[j - 1], t.between(0.56, 1.08), around) * V{ 1, 0.6, 1 } + V{ 0, 0.05, 0 };
            const branch = try grow(t, .{ .at = b.points[j], .way = way, .long = t.between(c.branch[0], c.branch[1]) * (1.1 - 0.45 * f), .from = 0.55 * b.radii[j] + 0.0015 * c.branch[1] / 1.5, .to = 0.0022 * @min(1, c.branch[1]), .step = 0.09 * c.branch[1], .wander = 0.15, .pull = .{ 0, 0.25, 0 } });
            try m.tube("bark", branch.points, branch.radii, if (c.near) 7 else 5, 0.6);
            var round = t.between(0, std.math.tau);
            for (0..c.twigs) |n| {
                const g = 0.25 + 0.75 * @as(f32, @floatFromInt(n)) / @as(f32, @floatFromInt(c.twigs - 1));
                const i = @max(1, @as(usize, @intFromFloat(g * @as(f32, @floatFromInt(branch.points.len - 1)))));
                round += 2.4;
                const out = unit(off(branch.points[i] - branch.points[i - 1], t.between(0.44, 1.05), round) * V{ 1, 0.55, 1 });
                const twig = try grow(t, .{ .at = branch.points[i], .way = out, .long = t.between(c.twig[0], c.twig[1]), .from = 0.0022 * @min(1, 2 * c.twig[1]), .to = 0.0011 * @min(1, 2 * c.twig[1]), .step = 0.2 * c.twig[1], .wander = 0.16, .pull = .{ 0, 0.2, 0 } });
                try m.tube("bark", twig.points, twig.radii, if (c.near) 5 else 3, 1);
                for (0..c.leaves) |_| {
                    const u = (1 - 0.85 * std.math.pow(f32, t.random.float(f32), 1.7)) * @as(f32, @floatFromInt(twig.points.len - 1));
                    const a: usize = @min(@as(usize, @intFromFloat(u)), twig.points.len - 2);
                    const at = twig.points[a] + (twig.points[a + 1] - twig.points[a]) * splat(u - @as(f32, @floatFromInt(a)));
                    const to = unit(out * splat(0.55) + t.gauss(0.62) - V{ 0, 0.18, 0 });
                    if (c.clear) |stands| {
                        const away = layout.shade(stands + at + to * splat(0.5 * c.leaf));
                        if (away < 0.10 or away < 0.8 and t.random.float(f32) < 0.75) continue;
                    }
                    const age = t.pick(c.ages);
                    const l: Leaf = .{ .kind = age, .rows = c.rows, .across = if (c.near) 4 else 2, .fold = 0.22, .curl = 0.5, .roll = 0.25, .stalk = c.near };
                    try put(m, l, c.near, at + to * splat(0.1 * c.leaf), to, V{ 0, 1, 0 } + t.gauss(0.42), c.leaf * t.between(0.72, 1.2));
                }
            }
        }
    }
}

/// A leaf in its age's own image, or in the four of crown.zig.
fn put(m: *Mesh, l: Leaf, near: bool, at: V, way: V, face: V, long: f32) !void {
    if (near) return l.put(m, ages[l.kind], at, way, face, long);
    const first = m.uvs.items.len;
    try l.put(m, "crown", at, way, face, long);
    for (m.uvs.items[first..]) |*uv| uv.* = .{ 0.5 * uv[0] + 0.5 * @as(f32, @floatFromInt(l.kind % 2)), 0.5 * uv[1] + 0.5 * @as(f32, @floatFromInt(l.kind / 2)) };
}

/// A stem of its own, that has grown from the ground.
pub const Stem = struct {
    wood: Wood,
    high: f32,

    fn index(s: Stem, y: f32) usize {
        return @min(@as(usize, @intFromFloat(@max(y, 0) / s.high * @as(f32, @floatFromInt(s.wood.points.len - 1)))), s.wood.points.len - 1);
    }
    pub fn at(s: Stem, y: f32) V {
        return s.wood.points[s.index(y)];
    }
    pub fn thick(s: Stem, y: f32) f32 {
        return s.wood.radii[s.index(y)];
    }
};

pub fn sapling(t: Tool, m: *Mesh, high: f32, thick: f32, lean: f32, c: Crown) !void {
    const wood = try grow(t, .{ .at = .{ 0, -0.05, 0 }, .way = V{ 0, 1, 0 } + t.gauss(0.03), .long = high, .from = thick, .to = 0.16 * thick, .step = @min(0.4, high / 9), .wander = lean, .pull = .{ 0, 0.06, 0 } });
    try m.tube("bark", wood.points, wood.radii, 12, 0.6);
    try crown(t, m, c, Stem{ .wood = wood, .high = high });
}

/// A leafy shoot along x for close by, its leaves crowded at the tips.
pub fn shoot(t: Tool, m: *Mesh, at: V, way: V, long: f32, weights: []const f32) !void {
    const stem = try grow(t, .{ .at = at, .way = way + V{ 0, 0.15, 0 }, .long = long, .from = 0.0042, .to = 0.0016, .step = 0.02, .wander = 0.05, .pull = .{ 0, 0.36, 0 } });
    try m.tube("bark", stem.points, stem.radii, 7, 6);
    try whorl(t, m, stem, 1, weights);
    var turn = t.between(0, 6);
    const sides = 5 + t.random.uintLessThan(usize, 3);
    for (0..sides) |k| {
        const f = 0.25 + 0.67 * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(sides - 1));
        const j: usize = @intFromFloat(f * @as(f32, @floatFromInt(stem.points.len - 1)));
        turn += 2.4 + 0.3 * t.random.floatNorm(f32);
        const out = off(stem.points[j] - stem.points[j - 1], t.between(0.61, 1.05), turn) * V{ 1, 0.5, 1 };
        const twig = try grow(t, .{ .at = stem.points[j], .way = out, .long = long * t.between(0.25, 0.48) * (1.15 - 0.5 * f), .from = 0.0026, .to = 0.0012, .step = 0.015, .wander = 0.07, .pull = .{ 0, 0.5, 0 } });
        try m.tube("bark", twig.points, twig.radii, 6, 6);
        try whorl(t, m, twig, 0.8, weights);
    }
}

fn whorl(t: Tool, m: *Mesh, w: Wood, scale: f32, weights: []const f32) !void {
    const n = w.points.len;
    const way = unit(w.points[n - 1] - w.points[n -| 4]);
    const a = unit(cross(way, .{ 0, 1, 0 }));
    const b = cross(a, way);
    for (0..6 + t.random.uintLessThan(usize, 3)) |i| {
        const back = 0.30 * @max(0, @as(f32, @floatFromInt(i)) - 4) / 6 * t.between(0.6, 1.2);
        const j = @max(1, @as(usize, @intFromFloat((1 - back) * @as(f32, @floatFromInt(n - 1)))));
        const turn = 2.4 * @as(f32, @floatFromInt(i)) + t.between(-0.3, 0.3);
        const to = unit(way * splat(t.between(0.25, 0.8)) + (a * splat(@cos(turn)) + b * splat(0.55 * @sin(turn))) * splat(0.95) - V{ 0, 0.12, 0 });
        const age = t.pick(weights);
        const l: Leaf = .{ .kind = age, .rows = 44, .across = 8, .fold = t.between(0.10, 0.32), .curl = t.between(-0.15, 0.75), .roll = t.between(-0.1, 0.35), .twist = t.between(-0.4, 0.4), .wave = t.between(0.01, 0.03), .phase = .{ t.between(0, 6), t.between(0, 6) }, .stalk = true };
        try l.put(m, ages[age], w.points[j] + to * splat(0.0126), to, V{ 0, 1, 0 } - way * splat(0.15) + t.gauss(0.28), 0.105 * scale * t.between(0.72, 1.18));
    }
}
