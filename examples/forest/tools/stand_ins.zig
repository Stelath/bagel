//! Writes the forest's stand-in meshes as glTF, so the sample builds with no download: `stand-ins <output
//! folder>` makes tree, conifer, shrub and rock there, a `.gltf` and a `.bin` each, and the textures they
//! read (bark.png, leaf.png, needles.png, rock.png), all generated in code. Right-handed, Y up, metres, at
//! natural size, standing on y = 0 with the trunk or centre at the origin: a broadleaf tree 12 m tall, a fir
//! 21 m tall, a shrub 2 m tall and a boulder 2 m across sunk 0.2 m into the ground. Wood is closed tubes with
//! shared vertices, except along the bark texture's seam, in a one-sided material, and under a third of each
//! plant's triangles; each leaf, at least 25 cm long, or spray of needles is one flat card in a two-sided,
//! alpha-tested material (the bake drops the leaves' test, which their outline already makes); the rock is one
//! closed, one-sided surface.

const std = @import("std");

const max_levels = 5;
const max_rings = 512;
/// Rings along a branch are this many of its starting radii apart, and no closer than `min_ring_spacing`:
/// a thick trunk is a smooth cylinder over long segments, and a twig's bend needs only a few.
const ring_spacing = 4;
const min_ring_spacing = 0.2;
/// Metres of branch to one repeat of the needle texture's strip half.
const spray_period = 0.3;

/// How a plant grows. Per level: 0 trunk or stems, then branches down to the twigs, which carry the leaves.
const Species = struct {
    seed: u64,
    levels: usize,
    /// Stems from the ground, each leaning out by up to `stem_lean` radians; one stands straight up.
    stems: u32 = 1,
    stem_lean: f32 = 0,
    trunk_length: f32,
    trunk_radius: f32,
    root_flare: f32 = 0,
    /// Branches off the trunk reach for the edge of this, which gives the plant its outline.
    crown: Crown,
    children: [max_levels]u32,
    /// The trunk's branches come in rings of this many at one height, as a fir's whorls.
    whorl: u32 = 1,
    first_child: [max_levels]f32,
    sides: [max_levels]u32,
    tip_radius: [max_levels]f32, // end radius as a fraction of the start
    length_ratio: [max_levels]f32, // of the parent's length; the trunk's branches use the crown
    radius_ratio: [max_levels]f32,
    branch_angle: [max_levels]f32, // radians from the parent
    tropism: [max_levels]f32, // radians per metre, up is positive
    wobble: [max_levels]f32, // curvature in radians per metre
    /// Branches of this level and above grow out to the parent's left and right, level with the ground, as a fir's sprays.
    flat_from: usize = max_levels,
    /// Whether the twigs are drawn as wood; a fir's are part of its needle texture.
    twig_wood: bool = true,
    /// Width of the strips of spray along each branch off the trunk, as a fraction of the branch's length; 0 for none.
    spray: f32 = 0,
    leaf: Leaf,
};

/// An ellipsoid about `centre` on the trunk, or a cone standing on `centre - half_height` with radius `half_width` there.
const Crown = struct { centre: f32, half_width: f32, half_height: f32, cone: bool = false };

const Leaf = struct {
    per_twig: u32,
    length: f32,
    width: f32,
    /// Outline: across from -0.5 to 0.5, along from the stalk at 0 to the tip at 1; and its triangles.
    shape: []const [2]f32,
    triangles: []const [3]u32,
    /// The texture is a grid of this many columns and rows, and each leaf picks one of its first `variants` cells.
    grid: [2]u32 = .{ 1, 1 },
    variants: u32 = 1,
    /// How far leaves turn out from the twig, as a fraction of the broadleaf's.
    spread: f32 = 1,
    /// Turned any way about their own axis, rather than facing the sky.
    any_roll: bool = false,
    /// No longer than half their twig, so sprays shorten towards a fir's point.
    fit: bool = false,
};

const leaf_shape = [_][2]f32{ .{ 0, 0 }, .{ 0.5, 0.3 }, .{ -0.5, 0.3 }, .{ 0.4, 0.7 }, .{ -0.4, 0.7 }, .{ 0, 1 } };
const leaf_triangles = [_][3]u32{ .{ 0, 1, 2 }, .{ 2, 1, 3 }, .{ 2, 3, 4 }, .{ 4, 3, 5 } };
const leaf_outline = [_]usize{ 0, 1, 3, 5, 4, 2 }; // leaf_shape in order around
const card_shape = [_][2]f32{ .{ -0.5, 0 }, .{ 0.5, 0 }, .{ -0.5, 1 }, .{ 0.5, 1 } };
const card_triangles = [_][3]u32{ .{ 0, 1, 2 }, .{ 2, 1, 3 } };

const broadleaf: Species = .{
    .seed = 20261214,
    .levels = 5,
    .trunk_length = 10.5,
    .trunk_radius = 0.28,
    .root_flare = 0.7,
    .crown = .{ .centre = 7.6, .half_width = 5.0, .half_height = 4.3 },
    .children = .{ 12, 6, 4, 3, 0 },
    .first_child = .{ 0.36, 0.15, 0.1, 0.1, 0 },
    .sides = .{ 10, 6, 4, 3, 3 },
    .tip_radius = .{ 0.1, 0.2, 0.25, 0.3, 0.4 },
    .length_ratio = .{ 1, 0, 0.55, 0.5, 0.55 },
    .radius_ratio = .{ 1, 0.5, 0.55, 0.6, 0.6 },
    .branch_angle = .{ 0, 1.0, 0.75, 0.8, 0.85 },
    .tropism = .{ 0, 0.12, 0.05, -0.15, -0.6 },
    .wobble = .{ 0.05, 0.25, 0.5, 0.9, 2.0 },
    .leaf = .{ .per_twig = 20, .length = 0.28, .width = 0.14, .shape = &leaf_shape, .triangles = &leaf_triangles, .grid = .{ 2, 2 }, .variants = 4 },
};

/// A fir: a straight trunk with whorls of branches that droop low down and rise near the top, shortening
/// to the cone's point, each with flat sprays of needle cards to both sides.
const conifer: Species = .{
    .seed = 20261215,
    .levels = 3,
    .trunk_length = 20,
    .trunk_radius = 0.3,
    .root_flare = 0.5,
    .crown = .{ .centre = 11.0, .half_width = 4.2, .half_height = 9.8, .cone = true },
    .children = .{ 240, 24, 0, 0, 0 },
    .whorl = 5,
    .first_child = .{ 0.12, 0.06, 0, 0, 0 },
    .sides = .{ 10, 3, 0, 0, 0 },
    .tip_radius = .{ 0.03, 0.15, 0.3, 0, 0 },
    .length_ratio = .{ 1, 0, 0.3, 0, 0 },
    .radius_ratio = .{ 1, 0.18, 0.4, 0, 0 },
    .branch_angle = .{ 0, 1.45, 0.95, 0, 0 },
    .tropism = .{ 0, -0.12, -0.05, 0, 0 },
    .wobble = .{ 0.01, 0.15, 0.4, 0, 0 },
    .flat_from = 2,
    .twig_wood = false,
    .leaf = .{ .per_twig = 4, .length = 0.3, .width = 0.16, .shape = &card_shape, .triangles = &card_triangles, .spread = 0.3, .any_roll = true, .fit = true, .grid = .{ 2, 1 } },
    .spray = 0.3,
};

/// A shrub: several leaning stems from one root, branching into a rounded crown of leaves.
const shrub: Species = .{
    .seed = 20261216,
    .levels = 3,
    .stems = 7,
    .stem_lean = 0.45,
    .trunk_length = 1.4,
    .trunk_radius = 0.025,
    .crown = .{ .centre = 0.95, .half_width = 0.85, .half_height = 0.75 },
    .children = .{ 7, 4, 0, 0, 0 },
    .first_child = .{ 0.15, 0.15, 0.1, 0, 0 },
    .sides = .{ 5, 3, 3, 3, 0 },
    .tip_radius = .{ 0.3, 0.3, 0.4, 0.4, 0 },
    .length_ratio = .{ 1, 0, 0.55, 0.5, 0 },
    .radius_ratio = .{ 1, 0.6, 0.6, 0.6, 0 },
    .branch_angle = .{ 0, 0.8, 0.8, 0.8, 0 },
    .tropism = .{ 0, 0.1, 0, -0.3, 0 },
    .wobble = .{ 0.4, 0.6, 1.0, 1.5, 0 },
    // Hidden among its leaves, and a third of its triangles at most.
    .twig_wood = false,
    .leaf = .{ .per_twig = 9, .length = 0.25, .width = 0.13, .shape = &leaf_shape, .triangles = &leaf_triangles, .grid = .{ 2, 2 }, .variants = 4 },
};

const V = @Vector(3, f32);
const up = V{ 0, 1, 0 };

fn dot(a: V, b: V) f32 {
    return @reduce(.Add, a * b);
}
fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
fn normalize(a: V) V {
    return a / @as(V, @splat(@sqrt(dot(a, a))));
}
fn s(x: f32) V {
    return @splat(x);
}
fn perpendicular(d: V) V {
    return normalize(cross(d, if (@abs(d[1]) < 0.9) up else V{ 1, 0, 0 }));
}

const Part = struct {
    positions: std.ArrayList(V) = .empty,
    normals: std.ArrayList(V) = .empty,
    uvs: std.ArrayList([2]f32) = .empty,
    triangles: std.ArrayList([3]u32) = .empty,

    fn vertex(p: *Part, gpa: std.mem.Allocator, pos: V, n: V, uv: [2]f32) !u32 {
        try p.positions.append(gpa, pos);
        try p.normals.append(gpa, n);
        try p.uvs.append(gpa, uv);
        return @intCast(p.positions.items.len - 1);
    }
    fn triangle(p: *Part, gpa: std.mem.Allocator, a: u32, b: u32, c: u32) !void {
        try p.triangles.append(gpa, .{ a, b, c });
    }
};

const Ring = struct { c: V, d: V, u: V, r: f32 };

const Plant = struct {
    gpa: std.mem.Allocator,
    rng: std.Random,
    sp: *const Species,
    wood: Part = .{},
    leaves: Part = .{},

    fn rand(t: *Plant, lo: f32, hi: f32) f32 {
        return lo + (hi - lo) * t.rng.float(f32);
    }

    /// Grows one branch from `start` along `dir`, then its children or, on the last level, its leaves.
    fn branch(t: *Plant, level: usize, start: V, dir: V, length: f32, r0: f32) !void {
        const sp = t.sp;
        const segs: usize = std.math.clamp(@as(usize, @intFromFloat(@ceil(length / @max(ring_spacing * r0, min_ring_spacing)))), 2, max_rings - 1);
        const ds = length / @as(f32, @floatFromInt(segs));
        var rings: [max_rings]Ring = undefined;

        // Centre line: a smooth random bend plus a pull up or down, independent of the segment count.
        const bu = perpendicular(dir);
        const bv = cross(dir, bu);
        const w = 2 * std.math.pi * t.rand(0.8, 1.6) / length;
        const p1 = t.rand(0, 2 * std.math.pi);
        const p2 = t.rand(0, 2 * std.math.pi);
        var c = start;
        var d = dir;
        for (0..segs + 1) |i| {
            const f: f32 = @floatFromInt(i);
            const x = f / @as(f32, @floatFromInt(segs));
            var r = r0 * (1 - (1 - sp.tip_radius[level]) * x);
            if (level == 0) r *= 1 + sp.root_flare * @exp(-c[1] / 0.35);
            rings[i] = .{ .c = c, .d = undefined, .u = undefined, .r = r };
            const bend = (bu * s(@sin(w * f * ds + p1)) + bv * s(@sin(1.3 * w * f * ds + p2))) * s(sp.wobble[level]) + up * s(sp.tropism[level]);
            d = normalize(d + bend * s(ds));
            c += d * s(ds);
        }
        // Tangents from the centre line, frames carried along it so rings do not twist.
        // The first ring faces `dir` exactly, so a trunk stands flat on the ground.
        var u = bu;
        for (0..segs + 1) |i| {
            const a = rings[if (i == 0) 0 else i - 1].c;
            const b = rings[@min(i + 1, segs)].c;
            rings[i].d = if (i == 0) dir else normalize(b - a);
            u = normalize(u - rings[i].d * s(dot(u, rings[i].d)));
            rings[i].u = u;
        }
        const last = level == sp.levels - 1;
        if (!last or sp.twig_wood) try t.tube(rings[0 .. segs + 1], sp.sides[level]);
        if (level == 1 and sp.spray > 0) try t.sprays(rings[0 .. segs + 1], length * sp.spray);
        if (last) return t.twigLeaves(rings[0 .. segs + 1]);

        const n = sp.children[level];
        const whorl = if (level == 0) sp.whorl else 1;
        const whorls = n / whorl;
        for (0..n) |j| {
            const at = @as(f32, @floatFromInt(j / whorl)) + if (whorl == 1) t.rand(0.1, 0.9) else t.rand(0.45, 0.55);
            const x = sp.first_child[level] + (1 - sp.first_child[level]) * at / @as(f32, @floatFromInt(whorls));
            const ring = ringAt(rings[0 .. segs + 1], x);
            const az = if (whorl == 1)
                @as(f32, @floatFromInt(j)) * 2.39996 + t.rand(-0.3, 0.3) // golden angle
            else
                (@as(f32, @floatFromInt(j % whorl)) / @as(f32, @floatFromInt(whorl)) + @as(f32, @floatFromInt(j / whorl)) * 0.382) * 2 * std.math.pi + t.rand(-0.2, 0.2);
            const out = if (level + 1 >= sp.flat_from and @abs(ring.d[1]) < 0.95)
                normalize(normalize(cross(ring.d, up)) * s(if (j % 2 == 0) 1 else -1) + up * s(t.rand(-0.25, 0.25)))
            else
                ring.u * s(@cos(az)) + cross(ring.d, ring.u) * s(@sin(az));
            const angle = sp.branch_angle[level + 1] * t.rand(0.8, 1.2) * if (level == 0) 1.15 - 0.5 * x else 1;
            const cd = normalize(ring.d * s(@cos(angle)) + out * s(@sin(angle)));
            var len = if (level == 0)
                crownDistance(sp.crown, ring.c, cd) * t.rand(0.8, 0.95)
            else
                length * sp.length_ratio[level + 1] * (1.2 - 0.7 * x) * t.rand(0.8, 1.2);
            len = @max(@min(len, crownDistance(sp.crown, ring.c, cd) + 0.4), 0.12);
            try t.branch(level + 1, ring.c, cd, len, @min(ring.r * sp.radius_ratio[level + 1], ring.r * 0.8));
        }
    }

    /// A closed tube: a flat cap at the start, rings, and a point at the end. The bark wraps once around,
    /// so each ring repeats its first vertex at the end with u = 1, and repeats every circumference along.
    fn tube(t: *Plant, rings: []const Ring, n: u32) !void {
        const p = &t.wood;
        const first = rings[0];
        const circumference = 2 * std.math.pi * first.r;
        const back = try p.vertex(t.gpa, first.c, -first.d, .{ 0.5, 0 });
        var along: f32 = 0;
        for (rings, 0..) |ring, i| {
            const a = rings[if (i == 0) 0 else i - 1];
            const b = rings[@min(i + 1, rings.len - 1)];
            const slope = (b.r - a.r) / @sqrt(dot(b.c - a.c, b.c - a.c));
            const v = cross(ring.d, ring.u);
            along += @sqrt(dot(ring.c - a.c, ring.c - a.c));
            for (0..n + 1) |k| {
                // k % n, so the seam's two vertices share their position exactly.
                const angle = 2 * std.math.pi * @as(f32, @floatFromInt(k % n)) / @as(f32, @floatFromInt(n));
                const radial = ring.u * s(@cos(angle)) + v * s(@sin(angle));
                const uv = .{ @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n)), along / circumference };
                _ = try p.vertex(t.gpa, ring.c + radial * s(ring.r), normalize(radial - ring.d * s(slope)), uv);
            }
        }
        const last = rings[rings.len - 1];
        const tip = try p.vertex(t.gpa, last.c + last.d * s(last.r), last.d, .{ 0.5, (along + last.r) / circumference });
        const nr: u32 = @intCast(rings.len);
        const stride = n + 1;
        for (0..n) |kk| {
            const k: u32 = @intCast(kk);
            const k1 = k + 1;
            try p.triangle(t.gpa, back, back + 1 + k1, back + 1 + k);
            for (0..nr - 1) |ii| {
                const i: u32 = @intCast(ii);
                const a = back + 1 + i * stride;
                const b = a + stride;
                try p.triangle(t.gpa, a + k, a + k1, b + k);
                try p.triangle(t.gpa, a + k1, b + k1, b + k);
            }
            const l = back + 1 + (nr - 1) * stride;
            try p.triangle(t.gpa, tip, l + k, l + k1);
        }
    }

    /// Two strips along a branch, one level with the ground and one upright, in the repeating right half of
    /// the needle texture. Unlike separate cards, which the cluster hierarchy drops as it simplifies, a strip
    /// simplifies into fewer, longer pieces, so a fir keeps its outline far away.
    fn sprays(t: *Plant, rings: []const Ring, width: f32) !void {
        for (0..2) |k| {
            const first: u32 = @intCast(t.leaves.positions.items.len);
            var along: f32 = 0;
            for (rings, 0..) |ring, i| {
                if (i > 0) along += @sqrt(dot(ring.c - rings[i - 1].c, ring.c - rings[i - 1].c));
                const x = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(rings.len - 1));
                const level_side = if (@abs(ring.d[1]) < 0.95) normalize(cross(ring.d, up)) else ring.u;
                const side = if (k == 0) level_side else cross(ring.d, level_side);
                // Narrow at the trunk, widest a fifth of the way out, narrowing to the tip.
                const half = width / 2 * @min(1, 0.3 + 3.5 * x) * (1 - 0.6 * x);
                const n = cross(side, ring.d);
                for ([_]f32{ -1, 1 }) |e| _ = try t.leaves.vertex(t.gpa, ring.c + side * s(e * half), n, .{ 0.75 + 0.25 * e, along / spray_period });
            }
            for (0..rings.len - 1) |ii| {
                const a = first + 2 * @as(u32, @intCast(ii));
                try t.leaves.triangle(t.gpa, a, a + 1, a + 2);
                try t.leaves.triangle(t.gpa, a + 2, a + 1, a + 3);
            }
        }
    }

    fn twigLeaves(t: *Plant, rings: []const Ring) !void {
        const kind = t.sp.leaf;
        const twig = rings[rings.len - 1].c - rings[0].c;
        const fit = if (kind.fit) std.math.clamp(@sqrt(dot(twig, twig)) / (2 * kind.length), 0.4, 1) else 1;
        for (0..kind.per_twig) |j| {
            const x = 0.2 + 0.8 * @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(kind.per_twig - 1));
            const ring = ringAt(rings, x);
            const az = @as(f32, @floatFromInt(j)) * 2.39996 + t.rand(-0.4, 0.4);
            const out = ring.u * s(@cos(az)) + cross(ring.d, ring.u) * s(@sin(az));
            const spread = kind.spread * if (j == kind.per_twig - 1) 0.1 else t.rand(0.6, 1.1);
            const axis = normalize(ring.d * s(@cos(spread)) + out * s(@sin(spread)) - up * s(t.rand(0, 0.4)));
            var n = if (kind.any_roll) roll: {
                const a = t.rand(0, 2 * std.math.pi);
                const p = perpendicular(axis);
                break :roll p * s(@cos(a)) + cross(axis, p) * s(@sin(a));
            } else
                // Leaves turn their faces to the sky, with some scatter.
                up + V{ t.rand(-0.6, 0.6), 0, t.rand(-0.6, 0.6) };
            n -= axis * s(dot(n, axis));
            if (dot(n, n) < 1e-4) n = perpendicular(axis);
            n = normalize(n);
            const size = t.rand(0.75, 1.25) * fit;
            // A hash, not the random stream, picks the variant, so adding variants moves no leaf.
            const cell = hash(t.leaves.positions.items.len, 7) % kind.variants;
            try t.leaf(ring.c + out * s(ring.r) + axis * s(0.015), axis * s(kind.length * size), cross(axis, n) * s(kind.width * size), n, cell);
        }
    }

    /// The leaf's outline in the plane of `along` and `across`, facing `n` = `across x along`.
    fn leaf(t: *Plant, base: V, along: V, across: V, n: V, cell: u32) !void {
        const kind = t.sp.leaf;
        const first: u32 = @intCast(t.leaves.positions.items.len);
        for (kind.shape) |q| _ = try t.leaves.vertex(t.gpa, base + across * s(q[0]) + along * s(q[1]), n, leafUv(q, cell, kind.grid));
        for (kind.triangles) |tri| try t.leaves.triangle(t.gpa, first + tri[0], first + tri[1], first + tri[2]);
    }
};

/// The branch a fraction `x` of the way along `rings`, between the rings either side, which are far apart.
fn ringAt(rings: []const Ring, x: f32) Ring {
    const f = x * @as(f32, @floatFromInt(rings.len - 1));
    const i: usize = @min(@as(usize, @intFromFloat(f)), rings.len - 2);
    const a = rings[i];
    const b = rings[i + 1];
    const w = f - @as(f32, @floatFromInt(i));
    const d = normalize(a.d * s(1 - w) + b.d * s(w));
    const u = a.u * s(1 - w) + b.u * s(w);
    return .{ .c = a.c * s(1 - w) + b.c * s(w), .d = d, .u = normalize(u - d * s(dot(u, d))), .r = std.math.lerp(a.r, b.r, w) };
}

/// A leaf texture holds the leaf upright: stalk at the bottom, tip at the top (v grows downwards), variant
/// `cell` in its own cell of a grid of `grid[0]` columns and `grid[1]` rows.
fn leafUv(q: [2]f32, cell: u32, grid: [2]u32) [2]f32 {
    const columns: f32 = @floatFromInt(grid[0]);
    const rows: f32 = @floatFromInt(grid[1]);
    return .{ (@as(f32, @floatFromInt(cell % grid[0])) + q[0] + 0.5) / columns, (@as(f32, @floatFromInt(cell / grid[0])) + 1 - q[1]) / rows };
}

/// Distance from `p` along unit `d` to the crown's edge; 0 when `p` is outside it. For a cone, measured
/// level with the ground, which is how a conifer's near-level branches meet its outline.
fn crownDistance(crown: Crown, p: V, d: V) f32 {
    if (crown.cone) {
        const base = crown.centre - crown.half_height;
        const room = crown.half_width * (crown.centre + crown.half_height - p[1]) / (2 * crown.half_height) - @sqrt(p[0] * p[0] + p[2] * p[2]);
        if (p[1] < base or room <= 0) return 0;
        return room / @max(@sqrt(d[0] * d[0] + d[2] * d[2]), 0.3);
    }
    const scale = V{ 1.0 / crown.half_width, 1.0 / crown.half_height, 1.0 / crown.half_width };
    const q = (p - V{ 0, crown.centre, 0 }) * scale;
    const e = d * scale;
    const a = dot(e, e);
    const b = dot(q, e);
    const c = dot(q, q) - 1;
    const disc = b * b - a * c;
    if (c > 0 or disc < 0) return 0;
    return (-b + @sqrt(disc)) / a;
}

/// Grows `sp`: its stems, then everything on them.
fn grow(gpa: std.mem.Allocator, sp: *const Species) !struct { Part, Part } {
    var prng = std.Random.DefaultPrng.init(sp.seed);
    var plant: Plant = .{ .gpa = gpa, .rng = prng.random(), .sp = sp };
    if (sp.stems == 1) {
        try plant.branch(0, .{ 0, 0, 0 }, up, sp.trunk_length, sp.trunk_radius);
    } else for (0..sp.stems) |k| {
        const az = @as(f32, @floatFromInt(k)) * 2.39996 + plant.rand(-0.3, 0.3);
        const out = V{ @cos(az), 0, @sin(az) };
        const lean = sp.stem_lean * plant.rand(0.3, 1);
        try plant.branch(0, out * s(0.04), normalize(up * s(@cos(lean)) + out * s(@sin(lean))), sp.trunk_length * plant.rand(0.7, 1.05), sp.trunk_radius * plant.rand(0.8, 1.2));
    }
    return .{ plant.wood, plant.leaves };
}

// The boulder: a cube's six faces, each a grid, pushed out to a shape of direction, so every face has its
// own texture coordinates in [0, 1] and the rock needs no projection.
const rock_grid = 48;
const rock_seed = 20261217;
const rock_sink = 0.2;
/// Half extents of the ellipsoid the cuts are made in.
const rock_size = V{ 1.2, 0.85, 1.0 };

const Rock = struct {
    /// Planes that cut facets: unit normal and distance from the centre.
    planes: [plane_count]struct { n: V, h: f32 },
    /// Dents and grain: amplitude, frequency, direction, phase.
    bumps: [16]struct { a: f32, f: f32, w: V, phase: f32 },

    fn init() Rock {
        var prng = std.Random.DefaultPrng.init(rock_seed);
        const r = prng.random();
        var shape: Rock = undefined;
        for (&shape.planes, 0..) |*p, i| {
            var n = V{ r.float(f32) * 2 - 1, r.float(f32) * 1.4 - 0.4, r.float(f32) * 2 - 1 };
            if (i == 0) n = .{ 0, -1, 0 }; // a flat underside
            n = normalize(n);
            p.* = .{ .n = n, .h = if (i == 0) 0.45 else ellipsoid(n) * (0.6 + 0.25 * r.float(f32)) };
        }
        for (&shape.bumps, 0..) |*b, i| {
            const fi: f32 = @floatFromInt(i);
            b.* = .{ .a = 0.025 / (1 + fi * 0.5), .f = 2.5 + fi * 1.7, .w = normalize(V{ r.float(f32) - 0.5, r.float(f32) - 0.5, r.float(f32) - 0.5 }), .phase = r.float(f32) * 6.28 };
        }
        return shape;
    }

    const plane_count = 12;

    /// The surface point in direction `q` from the centre.
    fn surface(shape: Rock, q: V) V {
        const d = normalize(q);
        // A smooth minimum of the ellipsoid and the cuts, so facets meet at rounded edges.
        var dist: [plane_count + 1]f32 = undefined;
        dist[0] = ellipsoid(d);
        for (shape.planes, dist[1..]) |p, *x| {
            const c = dot(d, p.n);
            x.* = if (c > 0.02) p.h / c else 1e3;
        }
        const m = std.mem.min(f32, &dist);
        var sum: f32 = 0;
        for (dist) |x| sum += @exp(-(x - m) / 0.04);
        var r = m - 0.04 * @log(sum);
        for (shape.bumps) |b| r += b.a * @sin(b.f * dot(d, b.w) + b.phase);
        return d * s(r);
    }

    /// The surface point at (a, b) on the cube face `face`, whose grid runs along `across` and `down`.
    fn at(shape: Rock, face: V, across: V, down: V, a: f32, b: f32) V {
        return shape.surface(face + across * s(a) + down * s(b));
    }

    fn ellipsoid(d: V) f32 {
        return 1 / @sqrt(dot(d / rock_size, d / rock_size));
    }
};

fn rock(gpa: std.mem.Allocator) !Part {
    const shape: Rock = .init();
    var p: Part = .{};
    const n = rock_grid;
    for (0..6) |f| {
        const axis = f / 2;
        const e: [3]V = .{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } };
        const face = e[axis] * s(if (f % 2 == 0) 1 else -1);
        // across x down = face, so triangles wind counter-clockwise seen from outside.
        const across = if (f % 2 == 0) e[(axis + 1) % 3] else e[(axis + 2) % 3];
        const down = if (f % 2 == 0) e[(axis + 2) % 3] else e[(axis + 1) % 3];
        const first: u32 = @intCast(p.positions.items.len);
        for (0..n + 1) |j| for (0..n + 1) |i| {
            const a = 2 * @as(f32, @floatFromInt(i)) / n - 1;
            const b = 2 * @as(f32, @floatFromInt(j)) / n - 1;
            const h = 1e-3;
            const du = shape.at(face, across, down, a + h, b) - shape.at(face, across, down, a - h, b);
            const dv = shape.at(face, across, down, a, b + h) - shape.at(face, across, down, a, b - h);
            const uv = .{ @as(f32, @floatFromInt(i)) / n, @as(f32, @floatFromInt(j)) / n };
            _ = try p.vertex(gpa, shape.at(face, across, down, a, b), normalize(cross(du, dv)), uv);
        };
        for (0..n) |j| for (0..n) |i| {
            const k: u32 = first + @as(u32, @intCast(j * (n + 1) + i));
            try p.triangle(gpa, k, k + 1, k + n + 2);
            try p.triangle(gpa, k, k + n + 2, k + n + 1);
        };
    }
    var lowest: f32 = std.math.inf(f32);
    for (p.positions.items) |v| lowest = @min(lowest, v[1]);
    for (p.positions.items) |*v| v[1] -= lowest + rock_sink;
    return p;
}

const texture_size = 512;
const Pixels = [texture_size * texture_size * 4]u8;

/// Value noise over the unit square, `cx` by `cy` cells, repeating at its edges so a texture made of it tiles.
fn noise(u: f32, v: f32, cx: u32, cy: u32, salt: u32) f32 {
    const x = u * @as(f32, @floatFromInt(cx));
    const y = v * @as(f32, @floatFromInt(cy));
    const fx = @floor(x);
    const fy = @floor(y);
    const tx = x - fx;
    const ty = y - fy;
    const sx = tx * tx * (3 - 2 * tx);
    const sy = ty * ty * (3 - 2 * ty);
    const ix: i64 = @intFromFloat(fx);
    const iy: i64 = @intFromFloat(fy);
    var corner: [4]f32 = undefined;
    for (&corner, 0..) |*c, k| {
        const wx: usize = @intCast(@mod(ix + @as(i64, @intCast(k % 2)), cx));
        const wy: usize = @intCast(@mod(iy + @as(i64, @intCast(k / 2)), cy));
        c.* = @as(f32, @floatFromInt(hash(wx, wy ^ salt *% 7919) % 1024)) / 1023;
    }
    return std.math.lerp(std.math.lerp(corner[0], corner[1], sx), std.math.lerp(corner[2], corner[3], sx), sy);
}

/// Octaves of `noise` over the unit square, from `cells` cells across, about 0 to 1.
fn fbm(u: f32, v: f32, cells: u32, octaves: u32, salt: u32) f32 {
    var sum: f32 = 0;
    var weight: f32 = 0;
    var amplitude: f32 = 1;
    var n = cells;
    for (0..octaves) |o| {
        sum += amplitude * noise(u, v, n, n, salt + @as(u32, @intCast(o)));
        weight += amplitude;
        amplitude *= 0.5;
        n *= 2;
    }
    return sum / weight;
}

fn texel(pixels: *Pixels, x: usize, y: usize, rgb: [3]f32, alpha: bool) void {
    pixels[(y * texture_size + x) * 4 ..][0..4].* = .{ shade(rgb[0]), shade(rgb[1]), shade(rgb[2]), if (alpha) 255 else 0 };
}

fn shade(c: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(c, 0, 255)));
}

fn mix(a: [3]f32, b: [3]f32, t: f32) [3]f32 {
    return .{ std.math.lerp(a[0], b[0], t), std.math.lerp(a[1], b[1], t), std.math.lerp(a[2], b[2], t) };
}

fn scaled(c: [3]f32, light: f32) [3]f32 {
    return .{ c[0] * light, c[1] * light, c[2] * light };
}

/// Bark: plates between dark furrows running up the trunk, wandering, broken by cracks across, with grain
/// and patches of grey. Tiles both ways.
fn bark(pixels: *Pixels) void {
    for (0..texture_size) |y| for (0..texture_size) |x| {
        const u = (@as(f32, @floatFromInt(x)) + 0.5) / texture_size;
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / texture_size;
        const furrow = @abs(@sin(std.math.pi * (9 * u + 1.5 * fbm(u, v, 3, 3, 1))));
        const plate = @sqrt(furrow);
        const crack = std.math.clamp((noise(u, v, 9, 20, 2) - 0.72) * 6, 0, 1) * plate;
        const grain = noise(u, v, 128, 16, 3);
        const light = (0.3 + 0.75 * plate * (1 - 0.6 * crack)) * (0.85 + 0.3 * grain);
        const grey = std.math.clamp((fbm(u, v, 4, 3, 4) - 0.5) * 3, 0, 0.6);
        texel(pixels, x, y, scaled(mix(.{ 120, 90, 66 }, .{ 128, 126, 114 }, grey), light), true);
    };
}

/// Four leaves in a 2 by 2 grid, each its own shade of green, with a midrib and side veins, opaque inside
/// the outline the geometry has and clear outside it.
fn leafTexture(pixels: *Pixels) void {
    const greens = [4][3]f32{ .{ 82, 140, 52 }, .{ 64, 118, 44 }, .{ 104, 146, 54 }, .{ 70, 128, 66 } };
    const half = texture_size / 2;
    for (0..texture_size) |y| for (0..texture_size) |x| {
        const cell = (y / half) * 2 + x / half;
        const p: [2]f32 = .{ (@as(f32, @floatFromInt(x % half)) + 0.5) / half, (@as(f32, @floatFromInt(y % half)) + 0.5) / half };
        var inside = true;
        for (leaf_outline, 0..) |a, k| {
            const e0 = leafUv(leaf_shape[a], 0, .{ 1, 1 });
            const e1 = leafUv(leaf_shape[leaf_outline[(k + 1) % leaf_outline.len]], 0, .{ 1, 1 });
            // Counter-clockwise on screen with v down, so the inside is to the right of each edge.
            inside = inside and (e1[0] - e0[0]) * (p[1] - e0[1]) - (e1[1] - e0[1]) * (p[0] - e0[0]) <= 0;
        }
        const along = 1 - p[1];
        const off = @abs(p[0] - 0.5);
        const midrib = @max(0, 1 - off * 60);
        // Side veins leave the midrib towards the tip, eight a side.
        const phase = (along - off * 0.8) * 8;
        const side = @max(0, 1 - @abs(phase - @round(phase)) * 14) * @min(1, off * 30);
        const blotch = fbm(p[0], p[1], 4, 2, @intCast(10 + cell));
        const light = 0.8 + 0.2 * @max(midrib, side * 0.6) + 0.25 * (blotch - 0.5) - 0.08 * @as(f32, @floatFromInt(hash(x, y) % 16)) / 16 - 0.12 * along * along;
        texel(pixels, x, y, scaled(greens[cell], light), inside);
    };
}

/// Fir sprays. The left half is one card's spray, 0.16 m across and 0.3 m long: a twig up the middle and
/// side twigs leaning to the tip. The right half repeats along v for the strips along branches: 0.7 m
/// across, 0.3 m a repeat. Every twig is brushed with short needles in two layers, densely, so the
/// texture's mean alpha, which its coarsest mip levels reach, stays above the alpha cutoff.
fn needles(pixels: *Pixels) void {
    var card: [13]Twig = undefined;
    card[0] = .{ .a = .{ 0, 0 }, .d = .{ 0, 1 }, .len = 0.29, .salt = 0 };
    for (0..6) |k| for (0..2) |side| {
        const at = 0.01 + 0.042 * @as(f32, @floatFromInt(k));
        card[1 + 2 * k + side] = .{ .a = .{ 0, at }, .d = .{ if (side == 0) -0.74 else 0.74, 0.67 }, .len = 0.085 * (1 - 0.6 * at / 0.3), .salt = 1 + 2 * k + side };
    };
    // Five side twigs a repeat, and those of the repeats either side that reach into this one.
    var strip: [1 + 2 * 15]Twig = undefined;
    strip[0] = .{ .a = .{ 0, -0.3 }, .d = .{ 0, 1 }, .len = 0.9, .salt = 0 };
    for (0..15) |k| for (0..2) |side| {
        const salt = 1 + 2 * (k % 5) + side;
        // Short of the strip's edge by varying amounts, so its outline is ragged rather than straight.
        const len = 0.28 + 0.1 * @as(f32, @floatFromInt(hash(salt, 9) % 8)) / 7;
        strip[1 + 2 * k + side] = .{ .a = .{ 0, 0.06 * (@as(f32, @floatFromInt(k)) - 5) }, .d = .{ if (side == 0) -0.74 else 0.74, 0.67 }, .len = len, .salt = salt };
    };
    const half = texture_size / 2;
    for (0..texture_size) |y| for (0..texture_size) |x| {
        const u = (@as(f32, @floatFromInt(x % half)) + 0.5) / half - 0.5;
        const along = (1 - (@as(f32, @floatFromInt(y)) + 0.5) / texture_size) * 0.3;
        const colour = if (x < half)
            spray(.{ u * 0.16, along }, &card, .{ .length = 0.025, .spacing = 0.003, .thickness = 0.001, .twig = 0.0013 })
        else
            spray(.{ u * 0.7, along }, &strip, .{ .length = 0.03, .spacing = 0.008, .thickness = 0.0025, .twig = 0.004 });
        // Clear texels hold the needles' colour too, so mip levels keep it.
        texel(pixels, x, y, colour orelse .{ 34, 60, 34 }, colour != null);
    };
}

const Twig = struct { a: [2]f32, d: [2]f32, len: f32, salt: usize };

/// The colour at `p`, in metres, of the first of `twigs` or their needles to cover it; null where none does.
fn spray(p: [2]f32, twigs: []const Twig, n: struct { length: f32, spacing: f32, thickness: f32, twig: f32 }) ?[3]f32 {
    for (twigs) |tw| {
        const along = (p[0] - tw.a[0]) * tw.d[0] + (p[1] - tw.a[1]) * tw.d[1];
        const off = @abs((p[0] - tw.a[0]) * tw.d[1] - (p[1] - tw.a[1]) * tw.d[0]);
        if (off < n.twig and along >= 0 and along <= tw.len) return .{ 82, 62, 40 };
        for ([_]f32{ 0.55, 1.1 }, 0..) |slope, layer| {
            // The needle through this point leaves the twig at `root`, nearer the twig's base.
            const root = along - off * slope;
            const i = @round(root / n.spacing + 0.5 * @as(f32, @floatFromInt(layer)));
            const at = (i - 0.5 * @as(f32, @floatFromInt(layer))) * n.spacing;
            if (at < 0 or at > tw.len) continue;
            const h = hash(@intFromFloat(i), tw.salt * 2 + layer);
            const reach = n.length * (1 - 0.45 * at / tw.len) * (0.8 + 0.2 * @as(f32, @floatFromInt(h % 64)) / 63);
            if (@abs(root - at) * 0.75 < n.thickness and off < reach) {
                const light = (if (layer == 0) @as(f32, 1) else 0.75) * (0.8 + 0.35 * off / reach) * (0.9 + 0.2 * @as(f32, @floatFromInt(h / 64 % 16)) / 15);
                return scaled(.{ 36, 66, 38 }, light);
            }
        }
    }
    return null;
}

/// Stone: grey with darker cracks and pits, crusts of pale grey-green lichen and a few spots of yellow. Tiles both ways.
fn rockTexture(pixels: *Pixels) void {
    for (0..texture_size) |y| for (0..texture_size) |x| {
        const u = (@as(f32, @floatFromInt(x)) + 0.5) / texture_size;
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / texture_size;
        const tone = fbm(u, v, 8, 5, 20);
        const fine = noise(u, v, 256, 256, 21);
        // Level lines of one noise, cut into pieces by another, so cracks run and stop rather than close into loops.
        const crack = std.math.clamp(1 - @abs(fbm(u, v, 4, 4, 22) - 0.5) * 60, 0, 1) * std.math.clamp((noise(u, v, 6, 6, 25) - 0.45) * 5, 0, 1);
        var c = scaled(.{ 118, 114, 106 }, 0.75 + 0.4 * tone + 0.15 * fine - 0.25 * crack);
        const lichen = std.math.clamp((fbm(u, v, 6, 4, 23) - 0.55) * 8, 0, 1) * (0.6 + 0.4 * fine);
        c = mix(c, .{ 150, 156, 122 }, lichen * 0.8);
        const spot = std.math.clamp((noise(u, v, 64, 64, 24) - 0.75) * 6, 0, 1) * lichen;
        c = mix(c, .{ 176, 146, 62 }, spot * 0.7);
        texel(pixels, x, y, c, true);
    };
}

fn hash(x: usize, y: usize) u32 {
    var h: u32 = @truncate(x *% 73856093 ^ y *% 19349663);
    h ^= h >> 13;
    h *%= 0x5bd1e995;
    return h ^ (h >> 15);
}

/// A PNG of 8-bit RGBA, unfiltered, in stored (uncompressed) deflate blocks: no compressor needed.
fn png(gpa: std.mem.Allocator, width: u32, height: u32, rgba: []const u8) ![]const u8 {
    var raw: std.ArrayList(u8) = .empty;
    for (0..height) |y| {
        try raw.append(gpa, 0);
        try raw.appendSlice(gpa, rgba[y * width * 4 ..][0 .. width * 4]);
    }
    var z: std.ArrayList(u8) = .empty;
    try z.appendSlice(gpa, &.{ 0x78, 0x01 });
    var rest = raw.items;
    while (true) {
        const n: u16 = @intCast(@min(rest.len, 65535));
        try z.append(gpa, @intFromBool(n == rest.len));
        try z.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(u16, n)));
        try z.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(u16, ~n)));
        try z.appendSlice(gpa, rest[0..n]);
        rest = rest[n..];
        if (rest.len == 0) break;
    }
    try z.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Adler32.hash(raw.items))));

    var file: std.ArrayList(u8) = .empty;
    try file.appendSlice(gpa, "\x89PNG\r\n\x1a\n");
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], width, .big);
    std.mem.writeInt(u32, ihdr[4..8], height, .big);
    ihdr[8..].* = .{ 8, 6, 0, 0, 0 };
    for ([_]struct { []const u8, []const u8 }{ .{ "IHDR", &ihdr }, .{ "IDAT", z.items }, .{ "IEND", "" } }) |c| {
        try file.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, @intCast(c[1].len))));
        const start = file.items.len;
        try file.appendSlice(gpa, c[0]);
        try file.appendSlice(gpa, c[1]);
        try file.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToBig(u32, std.hash.Crc32.hash(file.items[start..]))));
    }
    return file.items;
}

/// `vs` as 12-byte elements: a `V` in memory is 16 bytes, the last 4 undefined.
fn packed3(gpa: std.mem.Allocator, vs: []const V) ![]const u8 {
    const out = try gpa.alloc([3]f32, vs.len);
    for (vs, out) |v, *o| o.* = v;
    return std.mem.sliceAsBytes(out);
}

const Material = struct {
    name: []const u8,
    image: []const u8,
    roughness: f32,
    /// Two-sided and alpha-tested, as leaves are; otherwise one-sided and opaque.
    foliage: bool = false,
    factor: [3]f32 = .{ 1, 1, 1 },
};

/// One mesh: each part a primitive in the material of the same index.
const Model = struct { name: []const u8, parts: []const Part, materials: []const Material };

const Encoded = struct { gltf: []const u8, bin: []const u8, lo: V, hi: V };

/// The glTF document and its buffer: per part, positions, normals, texture coordinates and indices, each a
/// buffer view and accessor.
fn encode(gpa: std.mem.Allocator, m: Model) !Encoded {
    var bin: std.ArrayList(u8) = .empty;
    var json: std.Io.Writer.Allocating = .init(gpa);
    const j = &json.writer;
    var views: std.Io.Writer.Allocating = .init(gpa);
    var accessors: std.Io.Writer.Allocating = .init(gpa);
    var primitives: std.Io.Writer.Allocating = .init(gpa);
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for (m.parts, 0..) |*p, part| {
        var plo: V = @splat(std.math.inf(f32));
        var phi: V = @splat(-std.math.inf(f32));
        for (p.positions.items) |v| {
            plo = @min(plo, v);
            phi = @max(phi, v);
        }
        lo = @min(lo, plo);
        hi = @max(hi, phi);
        const count = p.positions.items.len;
        const arrays = [_]struct { []const u8, []const u8, usize, u32 }{
            .{ try packed3(gpa, p.positions.items), "VEC3", count, 5126 },
            .{ try packed3(gpa, p.normals.items), "VEC3", count, 5126 },
            .{ std.mem.sliceAsBytes(p.uvs.items), "VEC2", count, 5126 },
            .{ std.mem.sliceAsBytes(p.triangles.items), "SCALAR", p.triangles.items.len * 3, 5125 },
        };
        const base = part * arrays.len;
        for (arrays, base..) |a, index| {
            if (index > 0) {
                try views.writer.writeAll(", ");
                try accessors.writer.writeAll(", ");
            }
            try views.writer.print("{{\"buffer\": 0, \"byteOffset\": {d}, \"byteLength\": {d}}}", .{ bin.items.len, a[0].len });
            try accessors.writer.print("{{\"bufferView\": {d}, \"componentType\": {d}, \"count\": {d}, \"type\": \"{s}\"", .{ index, a[3], a[2], a[1] });
            if (index == base) try accessors.writer.print(", \"min\": [{d}, {d}, {d}], \"max\": [{d}, {d}, {d}]", .{ plo[0], plo[1], plo[2], phi[0], phi[1], phi[2] });
            try accessors.writer.writeAll("}");
            try bin.appendSlice(gpa, a[0]);
        }
        try primitives.writer.print("{s}\n   {{\"attributes\": {{\"POSITION\": {d}, \"NORMAL\": {d}, \"TEXCOORD_0\": {d}}}, \"indices\": {d}, \"material\": {d}}}", .{
            if (part > 0) "," else "", base, base + 1, base + 2, base + 3, part,
        });
    }
    var materials: std.Io.Writer.Allocating = .init(gpa);
    var textures: std.Io.Writer.Allocating = .init(gpa);
    var images: std.Io.Writer.Allocating = .init(gpa);
    for (m.materials, 0..) |mat, i| {
        const comma = if (i > 0) ", " else "";
        try materials.writer.print("{s}\n   {{\"name\": \"{s}\", \"pbrMetallicRoughness\": {{\"baseColorTexture\": {{\"index\": {d}}}, \"baseColorFactor\": [{d}, {d}, {d}, 1], \"metallicFactor\": 0, \"roughnessFactor\": {d}}}", .{
            comma, mat.name, i, mat.factor[0], mat.factor[1], mat.factor[2], mat.roughness,
        });
        if (mat.foliage) try materials.writer.writeAll(", \"alphaMode\": \"MASK\", \"alphaCutoff\": 0.5, \"doubleSided\": true");
        try materials.writer.writeAll("}");
        try textures.writer.print("{s}{{\"source\": {d}}}", .{ comma, i });
        try images.writer.print("{s}{{\"uri\": \"{s}\"}}", .{ comma, mat.image });
    }
    try j.print(
        \\{{"asset": {{"version": "2.0", "generator": "examples/forest/tools/stand_ins.zig"}},
        \\ "scene": 0, "scenes": [{{"nodes": [0]}}], "nodes": [{{"mesh": 0}}],
        \\ "meshes": [{{"primitives": [{s}]}}],
        \\ "materials": [{s}],
        \\ "textures": [{s}],
        \\ "images": [{s}],
        \\ "buffers": [{{"uri": "{s}.bin", "byteLength": {d}}}],
        \\ "bufferViews": [{s}],
        \\ "accessors": [{s}]}}
        \\
    , .{ primitives.written(), materials.written(), textures.written(), images.written(), m.name, bin.items.len, views.written(), accessors.written() });
    return .{ .gltf = json.written(), .bin = bin.items, .lo = lo, .hi = hi };
}

const bark_material: Material = .{ .name = "bark", .image = "bark.png", .roughness = 0.9 };
const leaf_material: Material = .{ .name = "leaf", .image = "leaf.png", .roughness = 0.6, .foliage = true };

/// The four meshes, by the names the game adds them under.
fn model(gpa: std.mem.Allocator, name: []const u8) !Model {
    const parts = try gpa.alloc(Part, 2);
    if (std.mem.eql(u8, name, "rock")) {
        parts[0] = try rock(gpa);
        return .{ .name = name, .parts = parts[0..1], .materials = &.{.{ .name = "stone", .image = "rock.png", .roughness = 0.85 }} };
    }
    const sp: *const Species = if (std.mem.eql(u8, name, "tree")) &broadleaf else if (std.mem.eql(u8, name, "conifer")) &conifer else &shrub;
    parts[0], parts[1] = try grow(gpa, sp);
    const materials: []const Material = if (sp == &broadleaf)
        &.{ bark_material, leaf_material }
    else if (sp == &conifer)
        &.{ .{ .name = "bark", .image = "bark.png", .roughness = 0.9, .factor = .{ 0.75, 0.72, 0.72 } }, .{ .name = "needles", .image = "needles.png", .roughness = 0.7, .foliage = true } }
    else
        &.{ bark_material, .{ .name = "leaf", .image = "leaf.png", .roughness = 0.6, .foliage = true, .factor = .{ 0.8, 0.85, 0.75 } } };
    return .{ .name = name, .parts = parts, .materials = materials };
}

pub const names = [_][]const u8{ "tree", "conifer", "shrub", "rock" };
const texture_files = [_]struct { []const u8, *const fn (*Pixels) void }{ .{ "bark.png", bark }, .{ "leaf.png", leafTexture }, .{ "needles.png", needles }, .{ "rock.png", rockTexture } };

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) {
        std.debug.print("usage: stand-ins <output folder>\n", .{});
        return 1;
    }
    const gpa = init.arena.allocator();
    const io = init.io;
    const dir = try std.Io.Dir.cwd().createDirPathOpen(io, args[1], .{});
    defer dir.close(io);

    const pixels = try gpa.create(Pixels);
    for (texture_files) |t| {
        t[1](pixels);
        try dir.writeFile(io, .{ .sub_path = t[0], .data = try png(gpa, texture_size, texture_size, pixels) });
    }

    var line: [256]u8 = undefined;
    // Streaming, so it appends when redirected; stdout, because a build reports any stderr output as a failed command.
    var sw = std.Io.File.stdout().writerStreaming(io, &line);
    for (names) |name| {
        const m = try model(gpa, name);
        const e = try encode(gpa, m);
        try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "{s}.gltf", .{name}), .data = e.gltf });
        try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "{s}.bin", .{name}), .data = e.bin });
        var vertices: usize = 0;
        try sw.interface.print("{s}:", .{name});
        for (m.parts, m.materials) |p, mat| {
            vertices += p.positions.items.len;
            try sw.interface.print(" {d} {s} triangles,", .{ p.triangles.items.len, mat.name });
        }
        try sw.interface.print(" {d} vertices, bounds ({d:.2} {d:.2} {d:.2}) to ({d:.2} {d:.2} {d:.2})\n", .{ vertices, e.lo[0], e.lo[1], e.lo[2], e.hi[0], e.hi[1], e.hi[2] });
    }
    try sw.interface.flush();
    return 0;
}

const testing = std.testing;

test "the same bytes every time, standing at the origin at their stated size, texture coordinates as intended" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // Least and most of: width across x and z, height, lowest point.
    const sizes = [names.len]struct { width: [2]f32, height: [2]f32, base: f32 }{
        .{ .width = .{ 7, 11 }, .height = .{ 11, 13 }, .base = 0 },
        .{ .width = .{ 5, 8 }, .height = .{ 15, 25 }, .base = 0 },
        .{ .width = .{ 1, 2.5 }, .height = .{ 1, 2.5 }, .base = 0 },
        .{ .width = .{ 1, 3 }, .height = .{ 0.5, 2 }, .base = -rock_sink },
    };
    for (names, sizes) |name, size| {
        const m = try model(gpa, name);
        const a = try encode(gpa, m);
        const b = try encode(gpa, try model(gpa, name));
        try testing.expectEqualStrings(a.gltf, b.gltf);
        try testing.expectEqualSlices(u8, a.bin, b.bin);

        const extent = a.hi - a.lo;
        for ([_]f32{ extent[0], extent[2] }) |w| try testing.expect(w >= size.width[0] and w <= size.width[1]);
        try testing.expect(a.hi[1] >= size.height[0] and a.hi[1] <= size.height[1]);
        // Leaning stems tilt their flat end caps by a centimetre or so.
        try testing.expectApproxEqAbs(size.base, a.lo[1], 0.02);
        // The trunk or centre is at the origin.
        try testing.expect(@abs(a.lo[0] + a.hi[0]) < 0.3 * extent[0] and @abs(a.lo[2] + a.hi[2]) < 0.3 * extent[2]);

        for (m.parts, m.materials) |p, mat| for (p.triangles.items) |tri| for (tri) |i| {
            const uv = p.uvs.items[i];
            // Bark and the fir's spray strips repeat along a branch; everything else maps once into the texture.
            const v_max: f32 = if (std.mem.eql(u8, mat.name, "bark") or std.mem.eql(u8, mat.name, "needles")) std.math.inf(f32) else 1;
            try testing.expect(uv[0] >= 0 and uv[0] <= 1 and uv[1] >= 0 and uv[1] <= v_max);
        };
    }
}

test "the rock is closed and faces outwards" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const p = try rock(arena.allocator());
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for (p.positions.items) |v| {
        lo = @min(lo, v);
        hi = @max(hi, v);
    }
    const centre = (lo + hi) * s(0.5);
    for (p.triangles.items) |t| {
        const a = p.positions.items[t[0]];
        const b = p.positions.items[t[1]];
        const c = p.positions.items[t[2]];
        try testing.expect(dot(cross(b - a, c - a), (a + b + c) / s(3) - centre) > 0);
    }
    // Every edge of the grid is shared by two triangles, counting the faces' shared borders by position.
    var edges: std.AutoHashMapUnmanaged([2][3]i32, u32) = .empty;
    for (p.triangles.items) |t| for (0..3) |k| {
        var e: [2][3]i32 = undefined;
        for ([_]u32{ t[k], t[(k + 1) % 3] }, &e) |i, *q| {
            const v = p.positions.items[i];
            q.* = .{ @intFromFloat(@round(v[0] * 1e4)), @intFromFloat(@round(v[1] * 1e4)), @intFromFloat(@round(v[2] * 1e4)) };
        }
        if (std.mem.lessThan(i32, &e[1], &e[0])) std.mem.swap([3]i32, &e[0], &e[1]);
        const entry = try edges.getOrPut(arena.allocator(), e);
        entry.value_ptr.* = if (entry.found_existing) entry.value_ptr.* + 1 else 1;
    };
    var it = edges.valueIterator();
    while (it.next()) |n| try testing.expectEqual(@as(u32, 2), n.*);
}

test "textures are generated the same every time, and foliage keeps above the alpha cutoff in its coarsest mip levels" {
    const a = try testing.allocator.create(Pixels);
    defer testing.allocator.destroy(a);
    const b = try testing.allocator.create(Pixels);
    defer testing.allocator.destroy(b);
    for (texture_files) |t| {
        t[1](a);
        t[1](b);
        try testing.expectEqualSlices(u8, a, b);
        var alpha: u64 = 0;
        for (0..texture_size * texture_size) |i| alpha += a[i * 4 + 3];
        try testing.expect(alpha > texture_size * texture_size * 255 * 55 / 100);
    }
}
