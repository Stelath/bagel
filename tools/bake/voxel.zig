//! The voxel form of a mesh, for drawing it far away: levels of bricks of voxel records, as
//! src/render/baked.zig's `VoxelLevel`, `Brick` and `Voxel` lay them out. Built from point samples of the
//! triangles, alpha-tested against their material's base colour, so a voxel holds what its surfaces look like
//! from afar (Loubet and Neyret 2017): their colour, how much of each face they cover, their normals' second
//! moment, which way the one-sided ones face, their roughness and metalness, and which material most of them have. Surfaces are thin, like leaves, or
//! close a volume, like bark and rock, by `thinMaterials`.
//!
//! Deterministic on every machine: every sample's share is rounded to a fixed-point integer, so sums do not
//! depend on the order they are taken in, and a coarser level's sums are exactly its samples' sums. Coverage is
//! counted on one bitmap of sub-cells for the whole grid, so a coarser level's is exactly its samples' too. The
//! float arithmetic before rounding is only +, -, *, /, sqrt, floor, ceil and round.

const std = @import("std");
const baked = @import("baked");
const bake = @import("bake.zig");
const png = @import("png.zig");

/// Voxels along the longest side of the triangles' bounding box at the finest level, a cube this many voxels
/// a side centred on the box; each level after it halves that, down to one voxel. The far field picks the
/// coarsest level whose voxel is at most the larger of one pixel and a sixteenth of the object's size on
/// screen, so it never asks for a voxel smaller than a sixteenth of the object; no size it can measure an
/// object by (its bounding sphere's diameter) is smaller than the box's longest side.
const finest_side = 16;
const level_count = std.math.log2_int(u32, finest_side) + 1;
/// Sub-cells along a voxel's side at the finest level, in which coverage is counted.
const mask_side = 16;
/// Sub-cells along the grid's side.
const cells = finest_side * mask_side;
/// Samples along a triangle's longest edge per sub-cell.
const samples_per_cell = 1.25;

/// One voxel's sums over its samples, in units of 2^-32 of the finest voxel's face area: area, then area
/// times linear albedo (rgb), second moment (xx, yy, zz, xy, xz, yz), roughness, metalness, the finish's mask and
/// the one-sided surfaces' normal (xyz).
/// shortcut: one mean colour whichever way its surfaces face: pale flakes lying on dark soil are 18 to 32% too dark under a
/// low sun ahead. Leaving out what is hidden moved the flakes' share by 1%; a colour per side would mend it, if a scene shows it.
const Sum = [16]i64;
const fixed_one = 1 << 32;
/// Coverage bitmaps: along each axis, for each finest voxel along it, which sub-cells of the face across
/// the grid have their centre's ray along the axis cross a triangle inside that voxel where the alpha test
/// passes; rows are the face's second axis, bits its first. Rays rather than marking every sub-cell a sample
/// lands in, which counted a needle a hundredth of a sub-cell wide as covering it.
const Plane = [cells][cells / 64]u64;

pub const Voxels = struct {
    levels: []baked.VoxelLevel = &.{},
    bricks: []baked.Brick = &.{},
    voxels: []baked.Voxel = &.{},

    pub fn deinit(v: Voxels, gpa: std.mem.Allocator) void {
        gpa.free(v.levels);
        gpa.free(v.bricks);
        gpa.free(v.voxels);
    }
};

const V = @Vector(3, f32);

/// The voxel form of `input`'s triangles, checked by `bake.bake`'s validation. None when they span no volume
/// along any axis (every vertex in one place). The caller owns the result.
pub fn build(gpa: std.mem.Allocator, input: bake.Input) !Voxels {
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for (input.indices) |i| {
        lo = @min(lo, @as(V, input.vertices[i].position));
        hi = @max(hi, @as(V, input.vertices[i].position));
    }
    const longest = @reduce(.Max, hi - lo);
    if (!(longest > 0)) return .{};
    const voxel = longest / finest_side;
    var s: Sampler = .{
        .input = input,
        .origin = (lo + hi) * @as(V, @splat(0.5)) - @as(V, @splat(voxel * finest_side / 2)),
        .cell = voxel / mask_side,
        .scale = fixed_one / (voxel * voxel),
        .sums = try gpa.alloc(Sum, finest_side * finest_side * finest_side),
        .planes = try gpa.alloc(Plane, 3 * finest_side),
        .thin = try thinMaterials(gpa, input),
        .areas = try gpa.alloc(i64, finest_side * finest_side * finest_side * input.materials.len),
    };
    defer gpa.free(s.areas);
    @memset(s.areas, 0);
    defer gpa.free(s.planes);
    defer gpa.free(s.thin);
    defer gpa.free(s.sums);
    @memset(s.sums, @splat(0));
    @memset(s.planes, std.mem.zeroes(Plane));
    for (0..input.indices.len / 3) |t| {
        s.triangle(t);
        s.cover(t);
    }

    var levels: std.ArrayList(baked.VoxelLevel) = .empty;
    defer levels.deinit(gpa);
    var bricks: std.ArrayList(baked.Brick) = .empty;
    defer bricks.deinit(gpa);
    var voxels: std.ArrayList(baked.Voxel) = .empty;
    defer voxels.deinit(gpa);
    // Each axis's union of its planes: what the surfaces cover seen through the whole grid.
    var total: [3]Plane = std.mem.zeroes([3]Plane);
    for (&total, 0..) |*t, axis| for (s.planes[axis * finest_side ..][0..finest_side]) |plane| {
        for (t, plane) |*row, r| for (row, r) |*w, b| {
            w.* |= b;
        };
    };
    const covers = try gpa.alloc([3]f64, finest_side * finest_side * finest_side);
    defer gpa.free(covers);
    var sums = s.sums;
    errdefer if (sums.ptr != s.sums.ptr) gpa.free(sums);
    const areas = s.areas;
    const kinds = input.materials.len;
    var side: u32 = finest_side;
    for (0..level_count) |k| {
        for (0..side) |z| for (0..side) |y| for (0..side) |x| {
            const at = [3]usize{ x, y, z };
            const c = &covers[(z * side + y) * side + x];
            for (c, face_axes, 0..) |*share, f, axis| share.* = if (sums[(z * side + y) * side + x][0] == 0) 0 else shareOf(&s.planes[axis * finest_side + at[f[0]]], k, at[f[1]], at[f[2]]);
        };
        correct(covers[0 .. side * side * side], side, k, &total);
        const level: baked.VoxelLevel = .{
            .origin = s.origin,
            .voxel_size = voxel * @as(f32, @floatFromInt(@as(u32, 1) << @intCast(k))),
            .dims = @splat(side),
            .first_brick = @intCast(bricks.items.len),
            .first_voxel = @intCast(voxels.items.len),
        };
        try levels.append(gpa, level);
        const bd = level.brickDims();
        for (0..bd[2]) |bz| for (0..bd[1]) |by| for (0..bd[0]) |bx| {
            var mask: u64 = 0;
            const base: u32 = @intCast(voxels.items.len);
            for (0..64) |bit| {
                const x = bx * 4 + bit % 4;
                const y = by * 4 + bit / 4 % 4;
                const z = bz * 4 + bit / 16;
                if (x >= side or y >= side or z >= side) continue;
                const at = (z * side + y) * side + x;
                const sum = sums[at];
                if (sum[0] == 0) continue;
                var cover: [3]u8 = undefined;
                for (&cover, covers[(z * side + y) * side + x]) |*to, c| to.* = unorm8(c);
                if (std.mem.allEqual(u8, &cover, 0)) continue; // nothing to draw
                mask |= @as(u64, 1) << @intCast(bit);
                try voxels.append(gpa, record(sum, areas[at * kinds ..][0..kinds], cover));
            }
            try bricks.append(gpa, .{ .mask = .{ @truncate(mask), @truncate(mask >> 32) }, .base = base });
        };
        if (side == 1) break;
        // The next level: each voxel's sums are its eight children's, each plane the union of its two.
        const next = side / 2;
        const parents = try gpa.alloc(Sum, next * next * next);
        @memset(parents, @splat(0));
        for (0..side) |z| for (0..side) |y| for (0..side) |x| {
            const p = &parents[(z / 2 * next + y / 2) * next + x / 2];
            for (p, sums[(z * side + y) * side + x]) |*a, b| a.* += b;
            // Its place comes no later than the first of its children's, so the same memory serves.
            const to = ((z / 2 * next + y / 2) * next + x / 2) * kinds;
            const from = ((z * side + y) * side + x) * kinds;
            for (0..kinds) |m| {
                const area = areas[from + m];
                if (x % 2 + y % 2 + z % 2 == 0) areas[to + m] = 0;
                areas[to + m] += area;
            }
        };
        if (sums.ptr != s.sums.ptr) gpa.free(sums);
        sums = parents;
        for (0..3) |axis| for (0..next) |i| {
            const planes = s.planes[axis * finest_side ..];
            for (&planes[i], planes[2 * i], planes[2 * i + 1]) |*row, a, b| for (row, a, b) |*w, wa, wb| {
                w.* = wa | wb;
            };
        };
        side = next;
    }
    if (sums.ptr != s.sums.ptr) gpa.free(sums);
    const out_levels = try levels.toOwnedSlice(gpa);
    errdefer gpa.free(out_levels);
    const out_bricks = try bricks.toOwnedSlice(gpa);
    errdefer gpa.free(out_bricks);
    return .{ .levels = out_levels, .bricks = out_bricks, .voxels = try voxels.toOwnedSlice(gpa) };
}

const Sampler = struct {
    input: bake.Input,
    origin: V,
    /// Side of a sub-cell of the finest level.
    cell: f32,
    /// Fixed-point units per mesh unit of area.
    scale: f32,
    sums: []Sum,
    /// Three axes of `finest_side` planes; see `Plane`.
    planes: []Plane,
    /// By material.
    thin: []bool,
    /// Of each voxel, then each material: the area in it, in the units of `Sum`.
    areas: []i64,

    /// Samples triangle `t` at the centres of the n^2 equal triangles that cutting each edge in n makes,
    /// n chosen so they are under a sub-cell apart.
    fn triangle(s: *Sampler, t: usize) void {
        const corners = [3]baked.Vertex{ s.input.vertices[s.input.indices[t * 3]], s.input.vertices[s.input.indices[t * 3 + 1]], s.input.vertices[s.input.indices[t * 3 + 2]] };
        const e1 = @as(V, corners[1].position) - corners[0].position;
        const e2 = @as(V, corners[2].position) - corners[0].position;
        const face = cross(e1, e2);
        const double_area = length(face);
        if (!(double_area > 0)) return;
        const longest = @max(length(e1), length(e2), length(e2 - e1));
        const n: u32 = @intFromFloat(@max(1, @ceil(longest / (s.cell / samples_per_cell))));
        const nf: f32 = @floatFromInt(n);
        const weight = double_area / 2 / (nf * nf) * s.scale;
        const index = if (s.input.triangle_materials.len == 0) 0 else s.input.triangle_materials[t];
        const t_face = face / @as(V, @splat(double_area));
        for (0..n) |i| for (0..n - i) |j| {
            const a: f32 = @floatFromInt(i);
            const b: f32 = @floatFromInt(j);
            s.sample(corners, index, t_face, weight, (a + 1.0 / 3.0) / nf, (b + 1.0 / 3.0) / nf);
            if (i + j + 1 < n) s.sample(corners, index, t_face, weight, (a + 2.0 / 3.0) / nf, (b + 2.0 / 3.0) / nf);
        };
    }

    /// The point a / b of the way along the triangle's edges from corner 0 to corners 1 and 2.
    fn sample(s: *Sampler, corners: [3]baked.Vertex, material: usize, face: V, weight: f32, a: f32, b: f32) void {
        const m = s.input.materials[material];
        const thin = s.thin[material];
        const g = 1 - a - b;
        const u = g * corners[0].u + a * corners[1].u + b * corners[2].u;
        const v = g * corners[0].v + a * corners[1].v + b * corners[2].v;
        var albedo: [3]f32 = m.base_color_factor[0..3].*;
        var alpha = m.base_color_factor[3];
        if (m.base_color_texture != baked.no_texture) {
            const t = s.input.textures[m.base_color_texture];
            const texel = fetch(t.image, u, v);
            for (0..3) |c| albedo[c] *= if (t.srgb) bake.srgb_to_linear[texel[c]] else @as(f32, @floatFromInt(texel[c])) / 255;
            alpha *= @as(f32, @floatFromInt(texel[3])) / 255;
        }
        if (m.alpha_cutoff > 0 and alpha < m.alpha_cutoff) return;
        if (thin) for (&albedo, m.sends()) |*c, more| {
            c.* *= more;
        };
        var roughness = m.roughness_factor;
        var metallic = m.metallic_factor;
        var mask: f32 = 1;
        if (m.metallic_roughness_texture != baked.no_texture) {
            const texel = fetch(s.input.textures[m.metallic_roughness_texture].image, u, v);
            mask = @as(f32, @floatFromInt(texel[0])) / 255;
            roughness *= @as(f32, @floatFromInt(texel[1])) / 255;
            metallic *= @as(f32, @floatFromInt(texel[2])) / 255;
        }
        var normal = @as(V, corners[0].normal) * @as(V, @splat(g)) + @as(V, corners[1].normal) * @as(V, @splat(a)) + @as(V, corners[2].normal) * @as(V, @splat(b));
        const normal_length = length(normal);
        normal = if (normal_length > 0) normal / @as(V, @splat(normal_length)) else face;
        const p = @as(V, corners[0].position) + (@as(V, corners[1].position) - corners[0].position) * @as(V, @splat(a)) +
            (@as(V, corners[2].position) - corners[0].position) * @as(V, @splat(b));

        const f: [3]f32 = @as(V, @floor((p - s.origin) / @as(V, @splat(s.cell))));
        var q: [3]u32 = undefined;
        for (&q, f) |*c, x| c.* = @intFromFloat(std.math.clamp(x, 0, cells - 1));
        const w: f32 = if (thin) 1 else 0.5;
        // A hair's normals point along it.
        const o: f32 = if (m.two_sided != 0 or m.finish.hair != 0) 0 else 1;
        const x = normal[0];
        const y = normal[1];
        const z = normal[2];
        const values = [16]f32{ 1, albedo[0], albedo[1], albedo[2], w * x * x, w * y * y, w * z * z, w * x * y, w * x * z, w * y * z, roughness, metallic, mask, o * x, o * y, o * z };
        const at = ((q[2] / mask_side) * finest_side + q[1] / mask_side) * finest_side + q[0] / mask_side;
        s.areas[at * s.input.materials.len + material] += @intFromFloat(@round(weight));
        for (&s.sums[at], values) |*total, value| total.* += @intFromFloat(@round(weight * value));
    }

    /// Marks the sub-cells whose centre's ray along each axis crosses triangle `t` where the alpha test passes.
    fn cover(s: *Sampler, t: usize) void {
        const m = s.input.materials[if (s.input.triangle_materials.len == 0) 0 else s.input.triangle_materials[t]];
        var p: [3][3]f32 = undefined;
        var uv: [3][2]f32 = undefined;
        for (&p, &uv, 0..) |*c, *tc, k| {
            const v = s.input.vertices[s.input.indices[t * 3 + k]];
            c.* = (@as(V, v.position) - s.origin) / @as(V, @splat(s.cell));
            tc.* = .{ v.u, v.v };
        }
        // Along x the face is (y, z), along y (x, z), along z (x, y): bits, then rows.
        for ([3][2]usize{ .{ 1, 2 }, .{ 0, 2 }, .{ 0, 1 } }, 0..) |face, axis| {
            const a = face[0];
            const b = face[1];
            const area = (p[1][a] - p[0][a]) * (p[2][b] - p[0][b]) - (p[2][a] - p[0][a]) * (p[1][b] - p[0][b]);
            if (area == 0) continue; // edge-on: no ray along the axis meets it
            const lo: [3]f32 = @min(@as(V, p[0]), @as(V, p[1]), @as(V, p[2]));
            const hi: [3]f32 = @max(@as(V, p[0]), @as(V, p[1]), @as(V, p[2]));
            const first: [2]u32 = .{ firstCentre(lo[a]), firstCentre(lo[b]) };
            const last: [2]u32 = .{ lastCentre(hi[a]), lastCentre(hi[b]) };
            var row = first[1];
            while (row <= last[1] and row < cells) : (row += 1) {
                var bit = first[0];
                while (bit <= last[0] and bit < cells) : (bit += 1) {
                    const x = @as(f32, @floatFromInt(bit)) + 0.5;
                    const y = @as(f32, @floatFromInt(row)) + 0.5;
                    // Barycentric weights of corners 1 and 2.
                    const l1 = ((x - p[0][a]) * (p[2][b] - p[0][b]) - (p[2][a] - p[0][a]) * (y - p[0][b])) / area;
                    const l2 = ((p[1][a] - p[0][a]) * (y - p[0][b]) - (x - p[0][a]) * (p[1][b] - p[0][b])) / area;
                    const l0 = 1 - l1 - l2;
                    if (l0 < 0 or l1 < 0 or l2 < 0) continue;
                    if (m.alpha_cutoff > 0 and alphaOf(s.input, m, l0 * uv[0][0] + l1 * uv[1][0] + l2 * uv[2][0], l0 * uv[0][1] + l1 * uv[1][1] + l2 * uv[2][1]) < m.alpha_cutoff) continue;
                    const depth = l0 * p[0][axis] + l1 * p[1][axis] + l2 * p[2][axis];
                    const layer: u32 = @intFromFloat(std.math.clamp(@floor(depth / mask_side), 0, finest_side - 1));
                    s.planes[axis * finest_side + layer][row][bit / 64] |= @as(u64, 1) << @intCast(bit % 64);
                }
            }
        }
    }
};

/// The first and last sub-cell whose centre is at or past `x`, and at or before it, in sub-cells.
fn firstCentre(x: f32) u32 {
    return @intFromFloat(std.math.clamp(@ceil(x - 0.5), 0, cells));
}

fn lastCentre(x: f32) u32 {
    return if (x < 0.5) 0 else @intFromFloat(@min(@floor(x - 0.5), cells - 1));
}

/// Material `m`'s alpha at (u, v).
fn alphaOf(input: bake.Input, m: baked.Material, u: f32, v: f32) f32 {
    var alpha = m.base_color_factor[3];
    if (m.base_color_texture != baked.no_texture) alpha *= @as(f32, @floatFromInt(fetch(input.textures[m.base_color_texture].image, u, v)[3])) / 255;
    return alpha;
}

/// The texel at (u, v), nearest, repeating.
fn fetch(image: png.Image, u: f32, v: f32) [4]u8 {
    const x: usize = @min(image.width - 1, @as(usize, @intFromFloat((u - @floor(u)) * @as(f32, @floatFromInt(image.width)))));
    const y: usize = @min(image.height - 1, @as(usize, @intFromFloat((v - @floor(v)) * @as(f32, @floatFromInt(image.height)))));
    return image.pixels[(y * image.width + x) * 4 ..][0..4].*;
}

/// Per material, whether its surfaces are thin: two-sided and open, more than a tenth of their triangles' edges
/// bordering no other triangle, as leaves and cards are, where bark and rock close a volume (with whatever
/// materials) even when a scan marks them two-sided. From the geometry rather than an alpha test, since geometry
/// leaves are opaque. Corners are the same where their positions are, bit for bit, so texture seams do not open a
/// surface.
fn thinMaterials(gpa: std.mem.Allocator, input: bake.Input) ![]bool {
    var corners: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    defer corners.deinit(gpa);
    var edges: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
    defer edges.deinit(gpa);
    const ids = try gpa.alloc(u32, input.indices.len);
    defer gpa.free(ids);
    for (ids, input.indices) |*c, i| {
        const at = try corners.getOrPut(gpa, @bitCast(input.vertices[i].position));
        if (!at.found_existing) at.value_ptr.* = corners.count() - 1;
        c.* = at.value_ptr.*;
    }
    // Of each material: its triangles' edges bordering no other triangle, and all of them.
    const open = try gpa.alloc([2]usize, input.materials.len);
    defer gpa.free(open);
    @memset(open, .{ 0, 0 });
    for (0..2) |pass| for (0..input.indices.len / 3) |t| {
        const m = if (input.triangle_materials.len == 0) 0 else input.triangle_materials[t];
        const id = ids[t * 3 ..][0..3];
        for ([3][2]u32{ .{ id[0], id[1] }, .{ id[1], id[2] }, .{ id[2], id[0] } }) |e| if (e[0] != e[1]) {
            const key = [2]u32{ @min(e[0], e[1]), @max(e[0], e[1]) };
            if (pass == 0) {
                const count = try edges.getOrPut(gpa, key);
                count.value_ptr.* = if (count.found_existing) count.value_ptr.* + 1 else 1;
            } else {
                open[m][0] += @intFromBool(edges.get(key).? == 1);
                open[m][1] += 1;
            }
        };
    };
    const thin = try gpa.alloc(bool, input.materials.len);
    for (thin, open, input.materials) |*t, o, m| t.* = m.two_sided == 1 and 10 * o[0] > o[1];
    return thin;
}

/// Along x a voxel's face is (y, z), along y (x, z), along z (x, y): for each axis, the coordinates of a voxel
/// that pick its plane, then the row and the bit of its face in the plane.
const face_axes = [3][3]usize{ .{ 0, 2, 1 }, .{ 1, 2, 0 }, .{ 2, 1, 0 } };

/// The share of the face of voxel (row, bit) of level `k`, `mask_side << k` sub-cells a side, that `plane` covers.
fn shareOf(plane: *const Plane, k: usize, row: usize, bit: usize) f64 {
    const side = @as(usize, mask_side) << @intCast(k);
    var count: u64 = 0;
    for (plane[row * side ..][0..side]) |r| {
        const first = bit * side;
        if (side >= 64) {
            for (r[first / 64 ..][0 .. side / 64]) |word| count += @popCount(word);
        } else {
            const bits = (@as(u64, 1) << @intCast(side)) - 1;
            count += @popCount(r[first / 64] >> @intCast(first % 64) & bits);
        }
    }
    return @as(f64, @floatFromInt(count)) / @as(f64, @floatFromInt(side * side));
}

/// Scales the coverage of each line of voxels through the grid along each axis, all by one factor, so that as
/// layers laid at random over each other, as the far field draws them, they cover the share of the line's face
/// that its surfaces do together (`total`): a crown whose leaves bunch along the same lines of sight covers less
/// than independent layers would, a slanted wall split between voxels more. Bisection, so the result is the same
/// on every machine.
fn correct(covers: [][3]f64, side: usize, k: usize, total: *const [3]Plane) void {
    for (face_axes, 0..) |f, axis| for (0..side) |row| for (0..side) |bit| {
        var at: [3]usize = undefined;
        at[f[1]] = row;
        at[f[2]] = bit;
        var least: f64 = 1;
        for (0..side) |i| {
            at[f[0]] = i;
            const c = covers[(at[2] * side + at[1]) * side + at[0]][axis];
            if (c > 0) least = @min(least, c);
        }
        const want = shareOf(&total[axis], k, row, bit);
        var lo: f64 = 0;
        var hi: f64 = 1 / least;
        for (0..40) |_| {
            const mid = (lo + hi) / 2;
            var clear: f64 = 1;
            for (0..side) |i| {
                at[f[0]] = i;
                clear *= 1 - @min(1, mid * covers[(at[2] * side + at[1]) * side + at[0]][axis]);
            }
            if (1 - clear < want) lo = mid else hi = mid;
        }
        for (0..side) |i| {
            at[f[0]] = i;
            const c = &covers[(at[2] * side + at[1]) * side + at[0]][axis];
            c.* = @min(1, hi * c.*);
        }
    };
}

/// `areas` by material.
fn record(sum: Sum, areas: []const i64, cover: [3]u8) baked.Voxel {
    const area: f64 = @floatFromInt(sum[0]);
    var mean: [16]f64 = undefined;
    for (&mean, sum) |*m, s| m.* = @as(f64, @floatFromInt(s)) / area;
    return .{
        .albedo = .{ srgb8(mean[1]), srgb8(mean[2]), srgb8(mean[3]) },
        .coverage = cover,
        .moment_diagonal = .{ unorm8(mean[4]), unorm8(mean[5]), unorm8(mean[6]) },
        .moment_off_diagonal = .{ snorm8(2 * mean[7]), snorm8(2 * mean[8]), snorm8(2 * mean[9]) },
        .look = .{
            .material = std.math.cast(u6, std.mem.findMax(i64, areas)) orelse baked.Voxel.Look.no_material,
            .metallic = unorm3(mean[11]),
            .mask = unorm3(mean[12]),
            .normal_x = snorm4(mean[13]),
            .normal_y = snorm4(mean[14]),
            .normal_z = snorm4(mean[15]),
            .roughness = unorm8(mean[10]),
        },
    };
}

fn unorm8(x: f64) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
}

fn unorm3(x: f64) u3 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 7));
}

fn snorm4(x: f64) i4 {
    return @intFromFloat(@round(std.math.clamp(x, -1, 1) * 7));
}

fn snorm8(x: f64) i8 {
    return @intFromFloat(@round(std.math.clamp(x, -1, 1) * 127));
}

/// The sRGB byte nearest linear `x`, from a table made at compile time, so no machine's pow is involved.
fn srgb8(x: f64) u8 {
    var c: u8 = 0;
    while (c < 255 and x >= srgb_thresholds[c]) c += 1;
    return c;
}

/// Linear value of sRGB byte k + 0.5, where rounding to the nearest byte goes up from k to k + 1.
const srgb_thresholds = blk: {
    @setEvalBranchQuota(100_000);
    var table: [255]f64 = undefined;
    for (&table, 0..) |*t, k| {
        const s = (@as(f64, @floatFromInt(k)) + 0.5) / 255;
        t.* = if (s <= 0.04045) s / 12.92 else std.math.pow(f64, (s + 0.055) / 1.055, 2.4);
    }
    break :blk table;
};

fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

fn length(v: V) f32 {
    return @sqrt(@reduce(.Add, v * v));
}

const testing = std.testing;

/// The record of voxel `at` of level `level`, or null when it has none.
fn lookup(mesh: baked.Mesh, level: usize, at: [3]u32) ?baked.Voxel {
    const l = mesh.voxel_levels[level];
    const bd = l.brickDims();
    const brick = mesh.bricks[l.first_brick + (at[2] / 4 * bd[1] + at[1] / 4) * bd[0] + at[0] / 4];
    const bit: u6 = @intCast(at[0] % 4 + at[1] % 4 * 4 + at[2] % 4 * 16);
    const mask = brick.bits();
    if (mask >> bit & 1 == 0) return null;
    return mesh.voxels[brick.base + @popCount(mask & ((@as(u64, 1) << bit) - 1))];
}

/// The one record in column (x, y, all z) of `level`; fails unless there is exactly one.
fn only(mesh: baked.Mesh, level: usize, x: u32, y: u32) !baked.Voxel {
    var found: ?baked.Voxel = null;
    for (0..mesh.voxel_levels[level].dims[2]) |z| if (lookup(mesh, level, .{ x, y, @intCast(z) })) |v| {
        if (found != null) return error.TestUnexpectedResult;
        found = v;
    };
    return found orelse error.TestUnexpectedResult;
}

fn expectNear(want: anytype, got: @TypeOf(want), tolerance: u8) !void {
    for (want, got) |a, b| if (@abs(@as(i16, a) - b) > tolerance) {
        std.debug.print("want {any}, got {any}, tolerance {d}\n", .{ want, got, tolerance });
        return error.TestExpectedApproxEqAbs;
    };
}

/// Appends a quad of corners `c` with normal `n`, texture coordinates from x and y over [-1, 1], and material `m`.
fn quad(gpa: std.mem.Allocator, vertices: *std.ArrayList(baked.Vertex), indices: *std.ArrayList(u32), materials: *std.ArrayList(u32), c: [4]V, n: V, m: u32) !void {
    const first: u32 = @intCast(vertices.items.len);
    for (c) |p| try vertices.append(gpa, .{ .position = p, .normal = n, .u = (p[0] + 1) / 2, .v = (p[1] + 1) / 2 });
    try indices.appendSlice(gpa, &.{ first, first + 1, first + 2, first, first + 2, first + 3 });
    try materials.appendNTimes(gpa, m, 2);
}

/// A closed box 2 x 0.9 x 0.9 m about the origin, flat-shaded: its two ends material 0, the rest material 1.
fn box(gpa: std.mem.Allocator) !bake.Input {
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    var indices: std.ArrayList(u32) = .empty;
    var materials: std.ArrayList(u32) = .empty;
    const h: V = .{ 1, 0.45, 0.45 };
    inline for (0..3) |axis| for ([_]f32{ -1, 1 }) |sign| {
        const u = (axis + 1) % 3;
        const v = (axis + 2) % 3;
        var corners: [4]V = undefined;
        for (&corners, [4][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } }) |*p, k| {
            p.* = @splat(0);
            p[axis] = sign * h[axis];
            p[u] = k[0] * h[u];
            p[v] = k[1] * h[v];
        }
        var n: V = @splat(0);
        n[axis] = sign;
        try quad(gpa, &vertices, &indices, &materials, corners, n, @intFromBool(axis != 0));
    };
    return .{
        .vertices = vertices.items,
        .indices = indices.items,
        .triangle_materials = materials.items,
        .materials = &.{ .{ .base_color_factor = .{ 0.8, 0.1, 0.1, 1 }, .roughness_factor = 0.3 }, .{ .base_color_factor = .{ 0.1, 0.5, 0.2, 1 }, .metallic_factor = 0, .roughness_factor = 0.9 } },
    };
}

/// A leaf: the square [-1, 1]^2 at z = 0.03, two-sided and alpha-tested, its texture opaque on its left half only.
fn leaf(gpa: std.mem.Allocator) !bake.Input {
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    var indices: std.ArrayList(u32) = .empty;
    var materials: std.ArrayList(u32) = .empty;
    try quad(gpa, &vertices, &indices, &materials, .{ .{ -1, -1, 0.03 }, .{ 1, -1, 0.03 }, .{ 1, 1, 0.03 }, .{ -1, 1, 0.03 } }, .{ 0, 0, 1 }, 0);
    const pixels = try gpa.dupe(u8, &.{ 200, 100, 50, 255, 10, 20, 30, 0 });
    return .{
        .vertices = vertices.items,
        .indices = indices.items,
        .materials = &.{.{ .base_color_texture = 0, .alpha_cutoff = 0.5, .two_sided = 1, .roughness_factor = 0.6 }},
        .textures = try gpa.dupe(bake.Texture, &.{.{ .image = .{ .width = 2, .height = 1, .pixels = pixels }, .srgb = true }}),
    };
}

test "an opaque box: coverage, normals and moments at two levels, and the coarsest voxel's means" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const input = try box(gpa);
    const mesh = try baked.readDetailed((try bake.bake(gpa, input)).blob);
    // A cube of 16 voxels of 0.125 m along the longest side, centred on the box, halving down to one.
    try testing.expectEqual(level_count, mesh.voxel_levels.len);
    for (mesh.voxel_levels, 0..) |l, k| {
        try testing.expectEqual([3]f32{ -1, -1, -1 }, l.origin);
        try testing.expectEqual(0.125 * @as(f32, @floatFromInt(@as(u32, 1) << @intCast(k))), l.voxel_size);
        try testing.expectEqual(@as([3]u32, @splat(@as(u32, finest_side) >> @intCast(k))), l.dims);
    }
    const a = input.materials[0].base_color_factor;
    const b = input.materials[1].base_color_factor;
    const side: [3]u8 = .{ srgb8(b[0]), srgb8(b[1]), srgb8(b[2]) };
    // Tolerances: 1 for coverage (sub-cells hit by samples), moments and normals (rounding of each sample's share).
    for ([_]u32{ 0, 1 }) |k| {
        // At level 0 the face y = 0.45 lies in voxel layer 11 and the face y = -0.45 in layer 4; at level 1 in 5 and 2.
        const s: u32 = @as(u32, 8) >> @intCast(k);
        const top = lookup(mesh, k, .{ s, if (k == 0) 11 else 5, s }).?;
        const bottom = lookup(mesh, k, .{ s, if (k == 0) 4 else 2, s }).?;
        // The face covers the voxel seen along y, and nothing seen edge-on along x and z.
        for ([_]baked.Voxel{ top, bottom }, [_]i4{ 7, -7 }) |v, ny| {
            try testing.expectEqual(side, v.albedo);
            try expectNear([3]u8{ 0, 255, 0 }, v.coverage, 1);
            try expectNear([3]u8{ 0, 128, 0 }, v.moment_diagonal, 1);
            try testing.expectEqual([3]i8{ 0, 0, 0 }, v.moment_off_diagonal);
            try testing.expectEqual(baked.Voxel.Look{ .material = 1, .metallic = 0, .mask = 7, .normal_x = 0, .normal_y = ny, .normal_z = 0, .roughness = unorm8(0.9) }, v.look);
        }
        // The box is hollow.
        try testing.expect(lookup(mesh, k, .{ s, s, s }) == null);
    }
    // The last level is one voxel holding the area-weighted means: 1.62 m^2 of ends and 7.2 of sides.
    const last = mesh.voxel_levels[level_count - 1];
    try testing.expectEqual(@as(usize, 1), mesh.voxels.len - last.first_voxel);
    const all = lookup(mesh, level_count - 1, .{ 0, 0, 0 }).?;
    var albedo: [3]u8 = undefined;
    for (&albedo, 0..) |*c, i| c.* = srgb8((1.62 * a[i] + 7.2 * b[i]) / 8.82);
    try expectNear(albedo, all.albedo, 1);
    // Seen along x the box covers 0.81 of 4 m^2, along y and z 1.8 of 4; 2 for the sub-cells at its border.
    try expectNear([3]u8{ unorm8(0.81 / 4.0), unorm8(1.8 / 4.0), unorm8(1.8 / 4.0) }, all.coverage, 2);
    try expectNear([3]u8{ unorm8(0.5 * 1.62 / 8.82), unorm8(0.5 * 3.6 / 8.82), unorm8(0.5 * 3.6 / 8.82) }, all.moment_diagonal, 1);
    // Its sides face every way alike.
    try testing.expectEqual([5]i32{ 1, 1, 0, 0, 0 }, [5]i32{ all.look.material, all.look.metallic, all.look.normal_x, all.look.normal_y, all.look.normal_z });
    try expectNear([1]u8{unorm8((1.62 * 0.3 + 7.2 * 0.9) / 8.82)}, .{all.look.roughness}, 1);
}

test "a two-sided alpha-tested leaf: coverage only where the alpha test passes, and no opaque normal" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const mesh = try baked.readDetailed((try bake.bake(gpa, try leaf(gpa))).blob);
    try testing.expectEqual(level_count, mesh.voxel_levels.len);
    for ([_]u32{ 0, 1 }) |k| {
        const n = @as(u32, finest_side) >> @intCast(k);
        // x below 0, where the texture is opaque: one voxel layer covered along z.
        const v = try only(mesh, k, n / 4, n / 2);
        try testing.expectEqual([3]u8{ 200, 100, 50 }, v.albedo);
        try testing.expectEqual([3]u8{ 0, 0, 255 }, v.coverage);
        // Foliage weighs 1, so the moment of normals along z is 1.
        try testing.expectEqual([3]u8{ 0, 0, 255 }, v.moment_diagonal);
        try testing.expectEqual([3]i8{ 0, 0, 0 }, v.moment_off_diagonal);
        try testing.expectEqual(unorm8(0.6), v.look.roughness);
        try testing.expectEqual([3]i4{ 0, 0, 0 }, [3]i4{ v.look.normal_x, v.look.normal_y, v.look.normal_z });
        // x above 0, where alpha is 0: nothing.
        for (0..n) |z| try testing.expect(lookup(mesh, k, .{ n * 3 / 4, n / 2, @intCast(z) }) == null);
    }
    // One voxel, half of it covered seen along z, nothing edge-on.
    const all = lookup(mesh, level_count - 1, .{ 0, 0, 0 }).?;
    try testing.expectEqual([3]u8{ 200, 100, 50 }, all.albedo);
    try expectNear([3]u8{ 0, 0, 128 }, all.coverage, 1);
}

/// Wyhash of a voxel form's levels, bricks and records.
fn hashVoxels(levels: []align(1) const baked.VoxelLevel, bricks: []align(1) const baked.Brick, voxels: []align(1) const baked.Voxel) u64 {
    var hash: std.hash.Wyhash = .init(0);
    hash.update(std.mem.sliceAsBytes(levels));
    hash.update(std.mem.sliceAsBytes(bricks));
    hash.update(std.mem.sliceAsBytes(voxels));
    return hash.final();
}

test "thin surfaces: an open two-sided leaf, not a closed box, even two-sided and in two materials" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const l = try thinMaterials(gpa, try leaf(gpa));
    try testing.expectEqualSlices(bool, &.{true}, l);
    var b = try box(gpa);
    const two_sided = try gpa.dupe(baked.Material, b.materials);
    for (two_sided) |*m| m.two_sided = 1;
    b.materials = two_sided;
    try testing.expectEqualSlices(bool, &.{ false, false }, try thinMaterials(gpa, b));
}

test "the same bytes every time, on every machine" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // Taken on arm64, and the same on x86-64 with and without FMA, in Debug and ReleaseFast.
    for ([_]bake.Input{ try box(gpa), try leaf(gpa) }, [_]u64{ 0x2338816381d55f1e, 0x1487bb026595232a }) |input, want| {
        const blob = (try bake.bake(gpa, input)).blob;
        try testing.expectEqualSlices(u8, blob, (try bake.bake(gpa, input)).blob);
        const mesh = try baked.readDetailed(blob);
        try testing.expectEqual(want, hashVoxels(mesh.voxel_levels, mesh.bricks, mesh.voxels));
    }
}
