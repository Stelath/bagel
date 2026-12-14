//! Writes a procedural broadleaf tree as glTF: `tree <output folder>` makes tree.gltf, tree.bin, bark.png
//! and leaf.png there. The test asset for clustered LOD and materials. Right-handed, Y up, metres, base at
//! the origin, about 660,000 triangles. Wood is closed tubes with shared vertices, except along the bark
//! texture's seam, in a one-sided material; each leaf is one flat shape in a two-sided, alpha-tested material.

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

    /// A closed tube: a flat cap at the start, rings, and a point at the end. The bark wraps once around,
    /// so each ring repeats its first vertex at the end with u = 1, and repeats every circumference along.
    fn tube(t: *Tree, rings: []const Ring, n: u32) !void {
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

    /// A pointed oval in the plane of `along` and `across`, facing `n` = `across x along`.
    fn leaf(t: *Tree, base: V, along: V, across: V, n: V) !void {
        const tris = [_][3]u32{ .{ 0, 1, 2 }, .{ 2, 1, 3 }, .{ 2, 3, 4 }, .{ 4, 3, 5 } };
        const first: u32 = @intCast(t.leaves.positions.items.len);
        for (leaf_shape) |q| _ = try t.leaves.vertex(t.gpa, base + across * s(q[0]) + along * s(q[1]), n, leafUv(q));
        for (tris) |tri| try t.leaves.triangle(t.gpa, first + tri[0], first + tri[1], first + tri[2]);
    }
};

/// A leaf's outline: across from -0.5 to 0.5, along from the stalk at 0 to the tip at 1.
const leaf_shape = [_][2]f32{ .{ 0, 0 }, .{ 0.5, 0.3 }, .{ -0.5, 0.3 }, .{ 0.4, 0.7 }, .{ -0.4, 0.7 }, .{ 0, 1 } };

/// The leaf texture holds the leaf upright: stalk at the bottom, tip at the top (v grows downwards).
fn leafUv(q: [2]f32) [2]f32 {
    return .{ q[0] + 0.5, 1 - q[1] };
}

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

const texture_size = 128;

/// Bark: dark furrows running up the trunk, wandering a little, with per-texel grain. Tiles both ways.
fn bark(pixels: *[texture_size * texture_size * 4]u8) void {
    for (0..texture_size) |y| for (0..texture_size) |x| {
        const fx = @as(f32, @floatFromInt(x)) / texture_size;
        const fy = @as(f32, @floatFromInt(y)) / texture_size;
        const furrow = 0.5 + 0.5 * @sin(2 * std.math.pi * (8 * fx + 0.15 * @sin(2 * std.math.pi * 2 * fy)));
        const grain = @as(f32, @floatFromInt(hash(x, y) % 64)) / 64;
        const light = 0.45 + 0.4 * furrow * furrow + 0.15 * grain;
        pixels[(y * texture_size + x) * 4 ..][0..4].* = .{ shade(110, light), shade(82, light), shade(60, light), 255 };
    };
}

/// A leaf: green, lighter along the middle vein, opaque inside the outline the geometry has and clear outside it.
fn leafTexture(pixels: *[texture_size * texture_size * 4]u8) void {
    const outline = [_]usize{ 0, 1, 3, 5, 4, 2 }; // leaf_shape in order around
    for (0..texture_size) |y| for (0..texture_size) |x| {
        const p: [2]f32 = .{ (@as(f32, @floatFromInt(x)) + 0.5) / texture_size, (@as(f32, @floatFromInt(y)) + 0.5) / texture_size };
        var inside = true;
        for (outline, 0..) |a, k| {
            const e0 = leafUv(leaf_shape[a]);
            const e1 = leafUv(leaf_shape[outline[(k + 1) % outline.len]]);
            // Counter-clockwise on screen with v down, so the inside is to the right of each edge.
            inside = inside and (e1[0] - e0[0]) * (p[1] - e0[1]) - (e1[1] - e0[1]) * (p[0] - e0[0]) <= 0;
        }
        const vein = @max(0, 1 - @abs(p[0] - 0.5) * 40);
        const light = 0.75 + 0.25 * vein - 0.1 * @as(f32, @floatFromInt(hash(x, y) % 16)) / 16;
        pixels[(y * texture_size + x) * 4 ..][0..4].* = .{ shade(70, light), shade(125, light), shade(45, light), if (inside) 255 else 0 };
    };
}

fn shade(c: f32, light: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(c * light * 1.4, 0, 255)));
}

fn hash(x: usize, y: usize) u32 {
    var h: u32 = @truncate(x *% 73856093 ^ y *% 19349663);
    h ^= h >> 13;
    h *%= 0x5bd1e995;
    return h ^ (h >> 15);
}

/// A PNG of 8-bit RGBA, unfiltered, in stored (uncompressed) deflate blocks: no compressor needed.
fn writePng(io: std.Io, dir: std.Io.Dir, name: []const u8, gpa: std.mem.Allocator, width: u32, height: u32, rgba: []const u8) !void {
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
    try dir.writeFile(io, .{ .sub_path = name, .data = file.items });
}

/// `vs` as 12-byte elements: a `V` in memory is 16 bytes, the last 4 undefined.
fn packed3(gpa: std.mem.Allocator, vs: []const V) ![]const u8 {
    const out = try gpa.alloc([3]f32, vs.len);
    for (vs, out) |v, *o| o.* = v;
    return std.mem.sliceAsBytes(out);
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) {
        std.debug.print("usage: tree <output folder>\n", .{});
        return 1;
    }
    const gpa = init.arena.allocator();
    const io = init.io;

    var prng = std.Random.DefaultPrng.init(seed);
    var tree: Tree = .{ .gpa = gpa, .rng = prng.random() };
    try tree.branch(0, .{ 0, 0, 0 }, up, trunk_length, trunk_radius);

    const dir = try std.Io.Dir.cwd().createDirPathOpen(io, args[1], .{});
    defer dir.close(io);
    var pixels: [texture_size * texture_size * 4]u8 = undefined;
    bark(&pixels);
    try writePng(io, dir, "bark.png", gpa, texture_size, texture_size, &pixels);
    leafTexture(&pixels);
    try writePng(io, dir, "leaf.png", gpa, texture_size, texture_size, &pixels);

    // tree.bin: per part, positions, normals, texture coordinates and indices, each a buffer view and accessor.
    var bin: std.ArrayList(u8) = .empty;
    var json: std.Io.Writer.Allocating = .init(gpa);
    const j = &json.writer;
    var views: std.Io.Writer.Allocating = .init(gpa);
    var accessors: std.Io.Writer.Allocating = .init(gpa);
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for ([_]*Part{ &tree.wood, &tree.leaves }, 0..) |p, part| {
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
        for (arrays, 0..) |a, k| {
            const index = part * arrays.len + k;
            if (index > 0) {
                try views.writer.writeAll(", ");
                try accessors.writer.writeAll(", ");
            }
            try views.writer.print("{{\"buffer\": 0, \"byteOffset\": {d}, \"byteLength\": {d}}}", .{ bin.items.len, a[0].len });
            try accessors.writer.print("{{\"bufferView\": {d}, \"componentType\": {d}, \"count\": {d}, \"type\": \"{s}\"", .{ index, a[3], a[2], a[1] });
            if (k == 0) try accessors.writer.print(", \"min\": [{d}, {d}, {d}], \"max\": [{d}, {d}, {d}]", .{ plo[0], plo[1], plo[2], phi[0], phi[1], phi[2] });
            try accessors.writer.writeAll("}");
            try bin.appendSlice(gpa, a[0]);
        }
    }
    try dir.writeFile(io, .{ .sub_path = "tree.bin", .data = bin.items });
    try j.print(
        \\{{"asset": {{"version": "2.0", "generator": "samples/forest/tools/tree.zig"}},
        \\ "scene": 0, "scenes": [{{"nodes": [0]}}], "nodes": [{{"mesh": 0}}],
        \\ "meshes": [{{"primitives": [
        \\   {{"attributes": {{"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}}, "indices": 3, "material": 0}},
        \\   {{"attributes": {{"POSITION": 4, "NORMAL": 5, "TEXCOORD_0": 6}}, "indices": 7, "material": 1}}]}}],
        \\ "materials": [
        \\   {{"name": "bark", "pbrMetallicRoughness": {{"baseColorTexture": {{"index": 0}}, "metallicFactor": 0, "roughnessFactor": 0.9}}}},
        \\   {{"name": "leaf", "pbrMetallicRoughness": {{"baseColorTexture": {{"index": 1}}, "metallicFactor": 0, "roughnessFactor": 0.6}},
        \\    "alphaMode": "MASK", "alphaCutoff": 0.5, "doubleSided": true}}],
        \\ "textures": [{{"source": 0}}, {{"source": 1}}],
        \\ "images": [{{"uri": "bark.png"}}, {{"uri": "leaf.png"}}],
        \\ "buffers": [{{"uri": "tree.bin", "byteLength": {d}}}],
        \\ "bufferViews": [{s}],
        \\ "accessors": [{s}]}}
        \\
    , .{ bin.items.len, views.written(), accessors.written() });
    try dir.writeFile(io, .{ .sub_path = "tree.gltf", .data = json.written() });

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
