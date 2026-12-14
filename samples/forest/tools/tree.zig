//! Writes a procedural broadleaf tree as an OBJ file: `tree <output.obj>`.
//! The test asset for clustered LOD. Right-handed, Y up, metres, base at the origin, about one million triangles.
//! Wood is closed tubes with shared vertices; each leaf is a flat shape emitted twice, once per side.

const std = @import("std");

const seed = 20261214;

// Trunk and crown. Limbs reach for the edge of an ellipsoid crown, which gives the tree its outline.
const trunk_length = 10.5;
const trunk_radius = 0.28;
const root_flare = 0.7;
const crown_centre = 7.6;
const crown_half_width = 5.0;
const crown_half_height = 4.3;

// Per level: 0 trunk, 1 limbs, 2 branches, 3 small branches, 4 twigs (which carry the leaves).
const levels = 5;
const children = [levels]u32{ 12, 8, 7, 5, 0 };
const first_child = [levels]f32{ 0.36, 0.15, 0.1, 0.1, 0 };
const sides = [levels]u32{ 24, 14, 8, 5, 4 };
const segment_length = [levels]f32{ 0.05, 0.06, 0.07, 0.07, 0.05 };
const tip_radius = [levels]f32{ 0.1, 0.2, 0.25, 0.3, 0.4 }; // end radius as a fraction of the start
const length_ratio = [levels]f32{ 1, 0, 0.55, 0.5, 0.55 }; // of the parent's length; limbs use the crown
const radius_ratio = [levels]f32{ 1, 0.5, 0.55, 0.6, 0.6 };
const branch_angle = [levels]f32{ 0, 1.0, 0.75, 0.8, 0.85 }; // radians from the parent
const tropism = [levels]f32{ 0, 0.12, 0.05, -0.15, -0.6 }; // radians per metre, up is positive
const wobble = [levels]f32{ 0.05, 0.25, 0.5, 0.9, 2.0 }; // curvature in radians per metre

const leaves_per_twig = 22;
const leaf_length = 0.13;
const leaf_width = 0.065;

const max_rings = 512;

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
    triangles: std.ArrayList([3]u32) = .empty,

    fn vertex(p: *Part, gpa: std.mem.Allocator, pos: V, n: V) !u32 {
        try p.positions.append(gpa, pos);
        try p.normals.append(gpa, n);
        return @intCast(p.positions.items.len - 1);
    }
    fn triangle(p: *Part, gpa: std.mem.Allocator, a: u32, b: u32, c: u32) !void {
        try p.triangles.append(gpa, .{ a, b, c });
    }
};

const Ring = struct { c: V, d: V, u: V, r: f32 };

const Tree = struct {
    gpa: std.mem.Allocator,
    rng: std.Random,
    wood: Part = .{},
    leaves: Part = .{},

    fn rand(t: *Tree, lo: f32, hi: f32) f32 {
        return lo + (hi - lo) * t.rng.float(f32);
    }

    /// Grows one branch from `start` along `dir`, then its children or, on the last level, its leaves.
    fn branch(t: *Tree, level: usize, start: V, dir: V, length: f32, r0: f32) !void {
        const segs: usize = std.math.clamp(@as(usize, @intFromFloat(@ceil(length / segment_length[level]))), 3, max_rings - 1);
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
            var r = r0 * (1 - (1 - tip_radius[level]) * x);
            if (level == 0) r *= 1 + root_flare * @exp(-c[1] / 0.35);
            rings[i] = .{ .c = c, .d = undefined, .u = undefined, .r = r };
            const bend = (bu * s(@sin(w * f * ds + p1)) + bv * s(@sin(1.3 * w * f * ds + p2))) * s(wobble[level]) + up * s(tropism[level]);
            d = normalize(d + bend * s(ds));
            c += d * s(ds);
        }
        // Tangents from the centre line, frames carried along it so rings do not twist.
        // The first ring faces `dir` exactly, so the trunk stands flat on the ground.
        var u = bu;
        for (0..segs + 1) |i| {
            const a = rings[if (i == 0) 0 else i - 1].c;
            const b = rings[@min(i + 1, segs)].c;
            rings[i].d = if (i == 0) dir else normalize(b - a);
            u = normalize(u - rings[i].d * s(dot(u, rings[i].d)));
            rings[i].u = u;
        }
        try t.tube(rings[0 .. segs + 1], sides[level]);

        if (level == levels - 1) return t.twigLeaves(rings[0 .. segs + 1]);

        const n = children[level];
        for (0..n) |j| {
            const x = first_child[level] + (1 - first_child[level]) * (@as(f32, @floatFromInt(j)) + t.rand(0.1, 0.9)) / @as(f32, @floatFromInt(n));
            const ring = rings[@intFromFloat(x * @as(f32, @floatFromInt(segs)))];
            const az = @as(f32, @floatFromInt(j)) * 2.39996 + t.rand(-0.3, 0.3); // golden angle
            const out = ring.u * s(@cos(az)) + cross(ring.d, ring.u) * s(@sin(az));
            const angle = branch_angle[level + 1] * t.rand(0.8, 1.2) * if (level == 0) 1.15 - 0.5 * x else 1;
            const cd = normalize(ring.d * s(@cos(angle)) + out * s(@sin(angle)));
            var len = if (level == 0)
                crownDistance(ring.c, cd) * t.rand(0.8, 0.95)
            else
                length * length_ratio[level + 1] * (1.2 - 0.7 * x) * t.rand(0.8, 1.2);
            len = @max(@min(len, crownDistance(ring.c, cd) + 0.4), 0.12);
            try t.branch(level + 1, ring.c, cd, len, @min(ring.r * radius_ratio[level + 1], ring.r * 0.8));
        }
    }

    /// A closed tube: a flat cap at the start, rings, and a point at the end.
    fn tube(t: *Tree, rings: []const Ring, n: u32) !void {
        const p = &t.wood;
        const first = rings[0];
        const back = try p.vertex(t.gpa, first.c, -first.d);
        for (rings, 0..) |ring, i| {
            const a = rings[if (i == 0) 0 else i - 1];
            const b = rings[@min(i + 1, rings.len - 1)];
            const slope = (b.r - a.r) / @sqrt(dot(b.c - a.c, b.c - a.c));
            const v = cross(ring.d, ring.u);
            for (0..n) |k| {
                const angle = 2 * std.math.pi * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(n));
                const radial = ring.u * s(@cos(angle)) + v * s(@sin(angle));
                _ = try p.vertex(t.gpa, ring.c + radial * s(ring.r), normalize(radial - ring.d * s(slope)));
            }
        }
        const last = rings[rings.len - 1];
        const tip = try p.vertex(t.gpa, last.c + last.d * s(last.r), last.d);
        const nr: u32 = @intCast(rings.len);
        for (0..n) |kk| {
            const k: u32 = @intCast(kk);
            const k1 = (k + 1) % n;
            try p.triangle(t.gpa, back, back + 1 + k1, back + 1 + k);
            for (0..nr - 1) |ii| {
                const i: u32 = @intCast(ii);
                const a = back + 1 + i * n;
                const b = a + n;
                try p.triangle(t.gpa, a + k, a + k1, b + k);
                try p.triangle(t.gpa, a + k1, b + k1, b + k);
            }
            const l = back + 1 + (nr - 1) * n;
            try p.triangle(t.gpa, tip, l + k, l + k1);
        }
    }

    fn twigLeaves(t: *Tree, rings: []const Ring) !void {
        for (0..leaves_per_twig) |j| {
            const x = 0.2 + 0.8 * @as(f32, @floatFromInt(j)) / (leaves_per_twig - 1);
            const ring = rings[@intFromFloat(x * @as(f32, @floatFromInt(rings.len - 1)))];
            const az = @as(f32, @floatFromInt(j)) * 2.39996 + t.rand(-0.4, 0.4);
            const out = ring.u * s(@cos(az)) + cross(ring.d, ring.u) * s(@sin(az));
            const spread: f32 = if (j == leaves_per_twig - 1) 0.1 else t.rand(0.6, 1.1);
            const axis = normalize(ring.d * s(@cos(spread)) + out * s(@sin(spread)) - up * s(t.rand(0, 0.4)));
            // Leaves turn their faces to the sky, with some scatter.
            var n = up + V{ t.rand(-0.6, 0.6), 0, t.rand(-0.6, 0.6) };
            n -= axis * s(dot(n, axis));
            if (dot(n, n) < 1e-4) n = perpendicular(axis);
            n = normalize(n);
            const size = t.rand(0.75, 1.25);
            try t.leaf(ring.c + out * s(ring.r) + axis * s(0.015), axis * s(leaf_length * size), cross(axis, n) * s(leaf_width * size), n);
        }
    }

    /// A pointed oval in the plane of `along` and `across`, with `across x along` along `n`; the back is the same shape reversed.
    fn leaf(t: *Tree, base: V, along: V, across: V, n: V) !void {
        const shape = [_][2]f32{ .{ 0, 0 }, .{ 0.5, 0.3 }, .{ -0.5, 0.3 }, .{ 0.4, 0.7 }, .{ -0.4, 0.7 }, .{ 0, 1 } };
        const tris = [_][3]u32{ .{ 0, 1, 2 }, .{ 2, 1, 3 }, .{ 2, 3, 4 }, .{ 4, 3, 5 } };
        for ([_]f32{ 1, -1 }) |side| {
            const first: u32 = @intCast(t.leaves.positions.items.len);
            for (shape) |q| _ = try t.leaves.vertex(t.gpa, base + across * s(q[0]) + along * s(q[1]), n * s(side));
            for (tris) |tri| {
                if (side > 0) try t.leaves.triangle(t.gpa, first + tri[0], first + tri[1], first + tri[2]) else try t.leaves.triangle(t.gpa, first + tri[0], first + tri[2], first + tri[1]);
            }
        }
    }
};

/// Distance from `p` along unit `d` to the crown ellipsoid; 0 when `p` is outside it.
fn crownDistance(p: V, d: V) f32 {
    const scale = V{ 1.0 / crown_half_width, 1.0 / crown_half_height, 1.0 / crown_half_width };
    const q = (p - V{ 0, crown_centre, 0 }) * scale;
    const e = d * scale;
    const a = dot(e, e);
    const b = dot(q, e);
    const c = dot(q, q) - 1;
    const disc = b * b - a * c;
    if (c > 0 or disc < 0) return 0;
    return (-b + @sqrt(disc)) / a;
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) {
        std.debug.print("usage: tree <output.obj>\n", .{});
        return 1;
    }
    const gpa = init.arena.allocator();
    const io = init.io;

    var prng = std.Random.DefaultPrng.init(seed);
    var tree: Tree = .{ .gpa = gpa, .rng = prng.random() };
    try tree.branch(0, .{ 0, 0, 0 }, up, trunk_length, trunk_radius);

    const file = try std.Io.Dir.cwd().createFile(io, args[1], .{});
    defer file.close(io);
    var buffer: [1 << 16]u8 = undefined;
    var fw = file.writer(io, &buffer);
    const out = &fw.interface;
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    // Wood first, then leaves; OBJ indices are 1-based and shared by position and normal.
    for ([_]*Part{ &tree.wood, &tree.leaves }) |p| {
        for (p.positions.items) |v| {
            try out.print("v {d:.5} {d:.5} {d:.5}\n", .{ v[0], v[1], v[2] });
            lo = @min(lo, v);
            hi = @max(hi, v);
        }
        for (p.normals.items) |n| try out.print("vn {d:.4} {d:.4} {d:.4}\n", .{ n[0], n[1], n[2] });
    }
    var offset: u32 = 1;
    for ([_]*Part{ &tree.wood, &tree.leaves }) |p| {
        for (p.triangles.items) |tri| {
            const a = tri[0] + offset;
            const b = tri[1] + offset;
            const c = tri[2] + offset;
            try out.print("f {d}//{d} {d}//{d} {d}//{d}\n", .{ a, a, b, b, c, c });
        }
        offset += @intCast(p.positions.items.len);
    }
    try out.flush();

    const vertices = tree.wood.positions.items.len + tree.leaves.positions.items.len;
    const wood = tree.wood.triangles.items.len;
    const leaves = tree.leaves.triangles.items.len;
    var line: [256]u8 = undefined;
    // Streaming, so it appends when redirected; stdout, because a build reports any stderr output as a failed command.
    var sw = std.Io.File.stdout().writerStreaming(io, &line);
    try sw.interface.print("tree: {d} vertices, {d} triangles ({d} wood, {d} leaves), bounds ({d:.2} {d:.2} {d:.2}) to ({d:.2} {d:.2} {d:.2})\n", .{
        vertices, wood + leaves, wood, leaves, lo[0], lo[1], lo[2], hi[0], hi[1], hi[2],
    });
    try sw.interface.flush();
    return 0;
}
