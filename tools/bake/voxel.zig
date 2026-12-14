//! The voxel form of a mesh, for drawing it far away: levels of bricks of voxel records, as
//! src/render/baked.zig's `VoxelLevel`, `Brick` and `Voxel` lay them out. Built from point samples of the
//! triangles, alpha-tested against their material's base colour, so a voxel holds what its surfaces look like
//! from afar (Loubet and Neyret 2017): their colour, how much of each face they cover, their normals' second
//! moment and the mean normal of the opaque ones, and their roughness.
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
pub const finest_side = 16;
pub const level_count = std.math.log2_int(u32, finest_side) + 1;
/// Sub-cells along a voxel's side at the finest level, in which coverage is counted.
const mask_side = 16;
/// Sub-cells along the grid's side.
const cells = finest_side * mask_side;
/// Samples along a triangle's longest edge per sub-cell.
const samples_per_cell = 1.25;

/// One voxel's sums over its samples, in units of 2^-32 of the finest voxel's face area: area, then area
/// times linear albedo (rgb), second moment (xx, yy, zz, xy, xz, yz), opaque normal (xyz) and roughness.
const Sum = [14]i64;
const fixed_one = 1 << 32;
/// Coverage bitmaps: along each axis, for each finest voxel along it, which sub-cells of the face across
/// the grid its samples cover; rows are the face's second axis, bits its first.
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
    };
    defer gpa.free(s.planes);
    defer gpa.free(s.sums);
    @memset(s.sums, @splat(0));
    @memset(s.planes, std.mem.zeroes(Plane));
    for (0..input.indices.len / 3) |t| s.triangle(t);

    var levels: std.ArrayList(baked.VoxelLevel) = .empty;
    defer levels.deinit(gpa);
    var bricks: std.ArrayList(baked.Brick) = .empty;
    defer bricks.deinit(gpa);
    var voxels: std.ArrayList(baked.Voxel) = .empty;
    defer voxels.deinit(gpa);
    var sums = s.sums;
    errdefer if (sums.ptr != s.sums.ptr) gpa.free(sums);
    var side: u32 = finest_side;
    for (0..level_count) |k| {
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
                const sum = sums[(z * side + y) * side + x];
                if (sum[0] == 0) continue;
                const cover = coverage(s.planes, k, .{ x, y, z });
                if (std.mem.allEqual(u8, &cover, 0)) continue; // nothing to draw
                mask |= @as(u64, 1) << @intCast(bit);
                try voxels.append(gpa, record(sum, cover));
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
        const material = s.input.materials[if (s.input.triangle_materials.len == 0) 0 else s.input.triangle_materials[t]];
        const t_face = face / @as(V, @splat(double_area));
        for (0..n) |i| for (0..n - i) |j| {
            const a: f32 = @floatFromInt(i);
            const b: f32 = @floatFromInt(j);
            s.sample(corners, material, t_face, weight, (a + 1.0 / 3.0) / nf, (b + 1.0 / 3.0) / nf);
            if (i + j + 1 < n) s.sample(corners, material, t_face, weight, (a + 2.0 / 3.0) / nf, (b + 2.0 / 3.0) / nf);
        };
    }

    /// The point a / b of the way along the triangle's edges from corner 0 to corners 1 and 2.
    fn sample(s: *Sampler, corners: [3]baked.Vertex, m: baked.Material, face: V, weight: f32, a: f32, b: f32) void {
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
        var roughness = m.roughness_factor;
        if (m.metallic_roughness_texture != baked.no_texture) roughness *= @as(f32, @floatFromInt(fetch(s.input.textures[m.metallic_roughness_texture].image, u, v)[1])) / 255;
        var normal = @as(V, corners[0].normal) * @as(V, @splat(g)) + @as(V, corners[1].normal) * @as(V, @splat(a)) + @as(V, corners[2].normal) * @as(V, @splat(b));
        const normal_length = length(normal);
        normal = if (normal_length > 0) normal / @as(V, @splat(normal_length)) else face;
        const p = @as(V, corners[0].position) + (@as(V, corners[1].position) - corners[0].position) * @as(V, @splat(a)) +
            (@as(V, corners[2].position) - corners[0].position) * @as(V, @splat(b));

        const f: [3]f32 = @as(V, @floor((p - s.origin) / @as(V, @splat(s.cell))));
        var q: [3]u32 = undefined;
        for (&q, f) |*c, x| c.* = @intFromFloat(std.math.clamp(x, 0, cells - 1));
        const foliage = bake.dilates(m);
        const w: f32 = if (foliage) 1 else 0.5;
        const o: f32 = if (foliage) 0 else 1;
        const x = normal[0];
        const y = normal[1];
        const z = normal[2];
        const values = [14]f32{ 1, albedo[0], albedo[1], albedo[2], w * x * x, w * y * y, w * z * z, w * x * y, w * x * z, w * y * z, o * x, o * y, o * z, roughness };
        const sum = &s.sums[((q[2] / mask_side) * finest_side + q[1] / mask_side) * finest_side + q[0] / mask_side];
        for (sum, values) |*total, value| total.* += @intFromFloat(@round(weight * value));
        // Along x the face is (y, z), along y (x, z), along z (x, y).
        for ([3][3]u32{ .{ q[0], q[2], q[1] }, .{ q[1], q[2], q[0] }, .{ q[2], q[1], q[0] } }, 0..) |c, axis| {
            s.planes[axis * finest_side + c[0] / mask_side][c[1]][c[2] / 64] |= @as(u64, 1) << @intCast(c[2] % 64);
        }
    }
};

/// The texel at (u, v), nearest, repeating.
fn fetch(image: png.Image, u: f32, v: f32) [4]u8 {
    const x: usize = @min(image.width - 1, @as(usize, @intFromFloat((u - @floor(u)) * @as(f32, @floatFromInt(image.width)))));
    const y: usize = @min(image.height - 1, @as(usize, @intFromFloat((v - @floor(v)) * @as(f32, @floatFromInt(image.height)))));
    return image.pixels[(y * image.width + x) * 4 ..][0..4].*;
}

/// Unorm coverage of voxel `at` of level `k` along x, y and z: the share of its face's sub-cells, at the
/// finest level's size, that a sample behind them covers. `planes` hold level `k`'s unions.
fn coverage(planes: []const Plane, k: usize, at: [3]usize) [3]u8 {
    const side = @as(usize, mask_side) << @intCast(k);
    var out: [3]u8 = undefined;
    for ([3][3]usize{ .{ at[0], at[2], at[1] }, .{ at[1], at[2], at[0] }, .{ at[2], at[1], at[0] } }, 0..) |c, axis| {
        const plane = &planes[axis * finest_side + c[0]];
        var count: u64 = 0;
        for (plane[c[1] * side ..][0..side]) |row| {
            const first = c[2] * side;
            if (side >= 64) {
                for (row[first / 64 ..][0 .. side / 64]) |word| count += @popCount(word);
            } else {
                const bits = (@as(u64, 1) << @intCast(side)) - 1;
                count += @popCount(row[first / 64] >> @intCast(first % 64) & bits);
            }
        }
        out[axis] = @intCast((count * 510 + side * side) / (2 * side * side)); // rounded to nearest
    }
    return out;
}

fn record(sum: Sum, cover: [3]u8) baked.Voxel {
    const area: f64 = @floatFromInt(sum[0]);
    var mean: [14]f64 = undefined;
    for (&mean, sum) |*m, s| m.* = @as(f64, @floatFromInt(s)) / area;
    return .{
        .albedo = .{ srgb8(mean[1]), srgb8(mean[2]), srgb8(mean[3]) },
        .coverage = cover,
        .moment_diagonal = .{ unorm8(mean[4]), unorm8(mean[5]), unorm8(mean[6]) },
        .moment_off_diagonal = .{ snorm8(2 * mean[7]), snorm8(2 * mean[8]), snorm8(2 * mean[9]) },
        .mean_normal = .{ snorm8(mean[10]), snorm8(mean[11]), snorm8(mean[12]) },
        .roughness = unorm8(mean[13]),
    };
}

fn unorm8(x: f64) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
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
