const std = @import("std");
const builtin = @import("builtin");
const baked = @import("baked");
const bc = @import("bc.zig");
const meshopt = @import("meshopt.zig");
const png = @import("png.zig");
const voxel = @import("voxel.zig");

pub const Texture = struct {
    image: png.Image,
    srgb: bool,
};

pub const default_max_texture_size = 4096;
pub const default_foliage_error = 1.5;
const needle_error = 0.5;

pub const Input = struct {
    vertices: []const baked.Vertex,
    indices: []const u32,
    follows: []const baked.Follow = &.{},
    triangle_materials: []const u32 = &.{},
    materials: []const baked.Material = &.{.{}},
    needles: []const bool = &.{},
    textures: []const Texture = &.{},
    parts: []const Part = &.{},
    places: []const baked.Place = &.{},
    joints: []const baked.Joints = &.{},
    max_texture_size: u32 = default_max_texture_size,
    triangle_budget: ?usize = null,
    foliage_error: f32 = default_foliage_error,
    wood_error: f32 = 1,
    voxel_side: u32 = voxel.default_side,
    io: ?std.Io = null,
    keep_alpha: bool = false,

    fn shape(input: Input, k: usize) Input {
        var in_parts: usize = 0;
        for (input.parts) |p| in_parts += p.triangles;
        var first: usize = 0;
        var end = input.indices.len / 3 - in_parts;
        for (input.parts[0..k]) |p| {
            first = end;
            end += p.triangles;
        }
        var only = input;
        only.indices = input.indices[3 * first .. 3 * end];
        if (input.triangle_materials.len > 0) only.triangle_materials = input.triangle_materials[first..end];
        return only;
    }
};

pub const Part = struct { triangles: usize };

pub const Result = struct {
    blob: []u8,
    levels: u32,
    triangles: usize,
    budget: ?Budget = null,
    voxel_seconds: f64 = 0,
    texture_psnr: []Psnr = &.{},
    alpha_shares: []?f32 = &.{},
    coverage: []Coverage = &.{},
    mip_coverage: []MipCoverage = &.{},

    pub fn deinit(r: Result, gpa: std.mem.Allocator) void {
        gpa.free(r.blob);
        gpa.free(r.texture_psnr);
        gpa.free(r.alpha_shares);
        gpa.free(r.coverage);
        gpa.free(r.mip_coverage);
    }
};

pub const Coverage = struct { material: u32, level: u32, share: f32 };

pub const MipCoverage = struct { texture: u32, level: u32, share: f32 };

pub const Psnr = struct {
    colour: f64,
    alpha: ?f64,
};

pub const Budget = struct {
    @"error": f32,
    leaf_area: ?f32,
};

const hair_error = 0.5;
const bent_error = 5;

pub fn dilates(m: baked.Material) bool {
    return m.two_sided == 1 and (m.alpha_cutoff != 0 or m.finish.hair == 1);
}

pub const opaque_share = 0.995;

const stand_in_places = 64;
const stand_in_triangles = 8000;

pub fn bake(gpa: std.mem.Allocator, given: Input) !Result {
    try validate(given);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const source = if (given.triangle_budget != null) try unfolded(arena.allocator(), given) else given;
    var config = meshopt.clodDefaultConfig(baked.max_triangles);
    config.max_vertices = meshopt.max_vertices_limit;
    var budget: ?Simplified = null;
    defer if (budget) |b| b.deinit(gpa);
    var input = source;
    if (source.triangle_budget) |limit| if (source.indices.len / 3 > limit) {
        if (source.follows.len > 0) return error.InvalidMesh;
        budget = try simplify(gpa, source, config, limit, false);
        input.vertices = budget.?.vertices;
        input.indices = budget.?.indices;
        input.triangle_materials = budget.?.triangle_materials;
        input.joints = budget.?.joints;
    };
    var whole = try unfolded(arena.allocator(), input);
    if (input.places.len >= stand_in_places) input = try withStandIn(gpa, arena.allocator(), input, whole, config);
    const vertices = input.vertices;
    const triangles = whole.indices.len / 3;

    var subset: std.ArrayList(u32) = .empty;
    defer subset.deinit(gpa);
    const materials = try gpa.dupe(baked.Material, input.materials);
    defer gpa.free(materials);
    const alpha_shares = try gpa.alloc(?f32, materials.len);
    errdefer gpa.free(alpha_shares);
    for (materials, alpha_shares, 0..) |*m, *share, i| {
        share.* = null;
        if (m.alpha_cutoff == 0) continue;
        try materialTriangles(gpa, whole, i, &subset);
        if (subset.items.len == 0) continue;
        const area = keptArea(whole.vertices, subset.items, m.*, input.textures);
        share.* = @floatCast(area[1] / area[0]);
        if (area[1] >= opaque_share * area[0]) m.alpha_cutoff = -m.alpha_cutoff;
    }
    for (materials, 0..) |*m, i| {
        const needles = i < input.needles.len and input.needles[i];
        m.error_scale = if (m.finish.hair > 0) hair_error else if (!dilates(m.*)) (if (input.follows.len > 0) input.wood_error / bent_error else input.wood_error) else if (needles) @min(input.foliage_error, needle_error) else input.foliage_error;
    }
    input.materials = materials;
    whole.materials = materials;

    const voxel_start = if (input.io) |io| std.Io.Timestamp.now(io, .awake) else null;
    const voxels = try voxel.build(gpa, whole);
    defer voxels.deinit(gpa);
    const voxel_seconds = if (voxel_start) |s| @as(f64, @floatFromInt(s.untilNow(input.io.?, .awake).toNanoseconds())) / 1e9 else 0;

    const work = try gpa.alloc(baked.Vertex, vertices.len);
    defer gpa.free(work);
    const locks = try seamLocks(gpa, input);
    defer gpa.free(locks);

    var out: Output = .{ .gpa = gpa, .original = vertices, .work = work };
    defer out.deinit();
    try out.vertices.appendSlice(gpa, vertices);
    const ends = try arena.allocator().alloc(usize, input.parts.len + 1);
    for (ends, 0..) |*end, k| {
        const shape = input.shape(k);
        for (input.materials, 0..) |material, m| {
            try materialTriangles(gpa, shape, m, &subset);
            if (subset.items.len == 0) continue;
            @memcpy(work, vertices);
            config.simplify_dilate_borders = dilates(material);
            const weights = attributeWeights(vertices, subset.items);
            out.material = @intCast(m);
            const build = if (material.finish.hair == 0 and dilates(material)) (if (material.alpha_cutoff < 0) &meshopt.clodBuildSolidFoliage else &meshopt.clodBuildFoliage) else if (weights[0] > 0 and !dilates(material)) &meshopt.clodBuildTextured else &meshopt.clodBuild;
            build(config, clodMesh(work, subset.items, locks, &weights), &out, Output.callback);
            if (out.failed) return error.OutOfMemory;
        }
        end.* = out.clusters.items.len;
    }
    const fractions = try passingFractions(gpa, input, &out);
    defer gpa.free(fractions);
    try keepFoliageArea(gpa, input, &out, locks, fractions);

    const clusters = try gpa.alloc(baked.Cluster, out.clusters.items.len);
    defer gpa.free(clusters);
    for (out.clusters.items, clusters) |p, *c| {
        const parent = out.groups.items[p.group].simplified;
        const self = if (p.refined >= 0) out.groups.items[@intCast(p.refined)].simplified else p.bounds;
        const scale = materials[p.material].error_scale;
        c.* = .{
            .self_sphere = sphere(self),
            .parent_sphere = sphere(parent),
            .self_error = if (p.refined >= 0) self.@"error" / scale else 0,
            .parent_error = if (parent.@"error" == std.math.floatMax(f32)) parent.@"error" else parent.@"error" / scale,
            .index_offset = p.index_offset,
            .triangle_count_material = baked.Cluster.pack(p.triangle_count, p.material),
        };
    }
    for (ends, 0..) |end, k| std.mem.sort(baked.Cluster, clusters[if (k == 0) 0 else ends[k - 1]..end], {}, struct {
        fn greater(_: void, a: baked.Cluster, b: baked.Cluster) bool {
            return a.parent_error > b.parent_error;
        }
    }.greater);
    const sorted_indices = try gpa.alloc(u32, out.indices.items.len);
    defer gpa.free(sorted_indices);
    var next: u32 = 0;
    for (clusters) |*c| {
        const n = c.triangleCount() * 3;
        @memcpy(sorted_indices[next..][0..n], out.indices.items[c.index_offset..][0..n]);
        c.index_offset = next;
        next += n;
    }
    const parts = try arena.allocator().alloc(baked.Part, input.parts.len);
    const kept = try gpa.alloc(u32, out.vertices.items.len);
    defer gpa.free(kept);
    var drawn: std.ArrayList(baked.Vertex) = .empty;
    defer drawn.deinit(gpa);
    var joints: std.ArrayList(baked.Joints) = .empty;
    defer joints.deinit(gpa);
    var follows: std.ArrayList(baked.Follow) = .empty;
    defer follows.deinit(gpa);
    var own: [2]usize = undefined;
    next = 0;
    for (ends, 0..) |end, k| {
        const its = clusters[if (k == 0) 0 else ends[k - 1]..end];
        const first_vertex = drawn.items.len;
        const first_index = next;
        for (its) |*c| {
            next += c.triangleCount() * 3;
            c.index_offset -= first_index;
        }
        const corners = sorted_indices[first_index..next];
        @memset(kept, 0);
        for (corners) |i| kept[i] = 1;
        for (out.vertices.items, kept, 0..) |v, *to, i| if (to.* == 1) {
            to.* = @intCast(drawn.items.len - first_vertex);
            try drawn.append(gpa, v);
            const from = if (i < vertices.len) i else out.sources.items[i - vertices.len];
            if (input.joints.len > 0) try joints.append(gpa, input.joints[from]);
            if (input.follows.len > 0) try follows.append(gpa, input.follows[from]);
        };
        for (corners) |*i| i.* = kept[i.*];
        const vertices_of = drawn.items[first_vertex..];
        if (k == 0) own = .{ drawn.items.len, corners.len } else parts[k - 1] = .{ .bounds = bounds(vertices_of, its), .vertex_count = @intCast(vertices_of.len), .index_count = @intCast(corners.len), .cluster_count = @intCast(its.len) };
    }

    var textures: std.ArrayList(baked.Texture) = .empty;
    defer textures.deinit(gpa);
    var texels: std.ArrayList(u8) = .empty;
    defer texels.deinit(gpa);
    const psnr = try gpa.alloc(Psnr, input.textures.len);
    errdefer gpa.free(psnr);
    const uses = try textureUses(gpa, input);
    defer gpa.free(uses);
    var mip_coverage: std.ArrayList(MipCoverage) = .empty;
    errdefer mip_coverage.deinit(gpa);
    for (input.textures, uses, psnr, 0..) |t, use, *p, index| {
        const i = try reduce(gpa, t, input.max_texture_size);
        defer if (i.pixels.ptr != t.image.pixels.ptr) gpa.free(i.pixels);
        const format = if (i.width % 4 == 0 and i.height % 4 == 0) use.format else if (t.srgb) baked.Format.rgba8_srgb else .rgba8_unorm;
        const mip_count = baked.mipCount(i.width, i.height);
        try textures.append(gpa, .{ .width = i.width, .height = i.height, .mip_count = mip_count, .format = format, .offset = texels.items.len });
        const usage_level = @min(2, mip_count - 1);
        const usage = if (use.encoding.alpha_threshold != null) try alphaUsage(gpa, whole, @intCast(index), @max(1, i.width >> usage_level), @max(1, i.height >> usage_level)) else try gpa.alloc(f32, 0);
        defer gpa.free(usage);
        if (std.mem.allEqual(f32, usage, 0)) @memset(usage, 1);
        const shares = try gpa.alloc(f32, mip_count);
        defer gpa.free(shares);
        const sse = try mipChain(gpa, &texels, i, t.srgb, format, use.encoding, usage, usage_level, shares);
        if (use.encoding.alpha_threshold != null) for (shares, 0..) |s, k| try mip_coverage.append(gpa, .{ .texture = @intCast(index), .level = @intCast(k), .share = s });
        const n: f64 = @floatFromInt(@as(u64, i.width) * i.height);
        const read: [4]bool = if (format == .bc5_unorm) .{ true, true, false, false } else use.encoding.channels;
        var colour: f64 = 0;
        var channels: f64 = 0;
        for (sse[0..3], read[0..3]) |e, r| if (r) {
            colour += @floatFromInt(e);
            channels += 1;
        };
        p.* = .{ .colour = decibels(colour / (n * channels)), .alpha = if (read[3]) decibels(@as(f64, @floatFromInt(sse[3])) / n) else null };
    }

    const coverage = try coverageByLevel(gpa, input, &out, fractions);
    errdefer gpa.free(coverage);
    const mips = try mip_coverage.toOwnedSlice(gpa);
    errdefer gpa.free(mips);

    var levels: u32 = 0;
    for (out.groups.items) |g| levels = @max(levels, @as(u32, @intCast(g.depth)) + 1);
    for (materials) |*m| if (m.two_sided == 0) {
        m.alpha_cutoff = @max(m.alpha_cutoff, 0);
    };
    var sphere_of_all = bounds(if (parts.len == 0) drawn.items else whole.vertices, clusters[0..ends[0]]);
    for (input.places) |p| {
        const b = parts[p.part].bounds;
        const centre = @as(@Vector(3, f32), p.point(b[0..3].*));
        sphere_of_all[3] = @max(sphere_of_all[3], 1.0001 * (length(centre - @as(@Vector(3, f32), sphere_of_all[0..3].*)) + p.scale * b[3]));
    }
    return .{ .blob = try baked.write(gpa, .{
        .bounds = sphere_of_all,
        .vertices = drawn.items[0..own[0]],
        .indices = sorted_indices[0..own[1]],
        .clusters = clusters[0..ends[0]],
        .part_vertices = drawn.items[own[0]..],
        .part_indices = sorted_indices[own[1]..],
        .part_clusters = clusters[ends[0]..],
        .parts = parts,
        .places = input.places,
        .joints = joints.items,
        .materials = input.materials,
        .textures = textures.items,
        .texture_data = texels.items,
        .voxel_levels = voxels.levels,
        .bricks = voxels.bricks,
        .voxels = voxels.voxels,
        .follows = follows.items,
    }), .levels = levels, .triangles = triangles, .budget = if (budget) |b| b.budget else null, .voxel_seconds = voxel_seconds, .texture_psnr = psnr, .alpha_shares = alpha_shares, .coverage = coverage, .mip_coverage = mips };
}

fn keepFoliageArea(gpa: std.mem.Allocator, input: Input, out: *Output, locks: []const u8, fractions: []const f64) !void {
    const clusters = out.clusters.items;
    const groups = out.groups.items;
    const members = try ClusterLists.init(gpa, clusters, groups.len, false);
    defer members.deinit(gpa);
    const outputs = try ClusterLists.init(gpa, clusters, groups.len, true);
    defer outputs.deinit(gpa);
    const area = try gpa.alloc(f64, clusters.len);
    defer gpa.free(area);
    const Key = struct { depth: c_int, position: [3]u32 };
    const many = std.math.maxInt(u32);
    var owners: std.AutoHashMapUnmanaged(Key, u32) = .empty;
    defer owners.deinit(gpa);
    for (clusters, area) |p, *a| {
        a.* = 0;
        if (!dilates(input.materials[p.material])) continue;
        a.* = clusterArea(out, p, fractions);
        for (out.indices.items[p.index_offset..][0 .. p.triangle_count * 3]) |i| {
            const e = try owners.getOrPut(gpa, .{ .depth = groups[p.group].depth, .position = @bitCast(out.vertices.items[i].position) });
            if (!e.found_existing) e.value_ptr.* = p.group else if (e.value_ptr.* != p.group) e.value_ptr.* = many;
        }
    }
    var borders: std.AutoHashMapUnmanaged([3]u32, c_int) = .empty;
    defer borders.deinit(gpa);
    var entries = owners.iterator();
    while (entries.next()) |e| if (e.value_ptr.* == many) {
        const b = try borders.getOrPut(gpa, e.key_ptr.position);
        b.value_ptr.* = if (b.found_existing) @max(b.value_ptr.*, e.key_ptr.depth) else e.key_ptr.depth;
    };
    var pieces: Pieces = .{};
    defer pieces.deinit(gpa);
    for (groups, 0..) |g, id| {
        const replaced = members.of(id);
        const simplified = outputs.of(id);
        if (replaced.len == 0 or simplified.len == 0) continue;
        const m = input.materials[clusters[replaced[0]].material];
        if (m.finish.hair > 0 and m.finish.hair < 1) try pieces.scale(gpa, out, simplified, 0.7, locks, borders, g.depth);
        if (!dilates(m)) continue;
        var want: f64 = 0;
        for (replaced) |c| want += area[c];
        for (0..2) |_| {
            var have: f64 = 0;
            for (simplified) |c| have += area[c];
            if (!(have > 0) or @abs(want / have - 1) <= 0.005) break;
            const s: f32 = @floatCast(@sqrt(std.math.clamp(want / have, 0.25, 4)));
            try pieces.scale(gpa, out, simplified, s, locks, borders, g.depth);
            for (simplified) |c| area[c] = clusterArea(out, clusters[c], fractions);
        }
        if (m.finish.hair != 1) continue;
        const e = &groups[id].simplified.@"error";
        e.* = @max(e.*, try strandsWidth(gpa, out, simplified));
        for (replaced) |c| if (clusters[c].refined >= 0) {
            e.* = @max(e.*, groups[@intCast(clusters[c].refined)].simplified.@"error");
        };
    }
}

fn passingFractions(gpa: std.mem.Allocator, input: Input, out: *const Output) ![]f64 {
    const fractions = try gpa.alloc(f64, out.indices.items.len / 3);
    const Job = struct {
        fn run(in: Input, o: *const Output, f: []f64, first: usize, step: usize) void {
            var c = first;
            while (c < o.clusters.items.len) : (c += step) {
                const p = o.clusters.items[c];
                const tris = o.indices.items[p.index_offset..][0 .. p.triangle_count * 3];
                for (0..p.triangle_count) |t| f[p.index_offset / 3 + t] = passingFraction(o.vertices.items, tris[t * 3 ..][0..3], in.materials[p.material], in.textures);
            }
        }
    };
    const threads: usize = @max(1, @min(16, std.Thread.getCpuCount() catch 1));
    var running: [16]?std.Thread = @splat(null);
    for (0..threads) |t| {
        if (t + 1 < threads) running[t] = std.Thread.spawn(.{}, Job.run, .{ input, out, fractions, t, threads }) catch null;
        if (running[t] == null) Job.run(input, out, fractions, t, threads);
    }
    for (running[0..threads]) |r| if (r) |thread| thread.join();
    return fractions;
}

fn clusterArea(out: *const Output, p: Output.Pending, fractions: []const f64) f64 {
    var sum: f64 = 0;
    const tris = out.indices.items[p.index_offset..][0 .. p.triangle_count * 3];
    for (0..p.triangle_count) |t| sum += surfaceArea(out.vertices.items, tris[t * 3 ..][0..3]) * fractions[p.index_offset / 3 + t];
    return sum;
}

const ClusterLists = struct {
    ids: []u32,
    starts: []u32,

    fn init(gpa: std.mem.Allocator, clusters: []const Output.Pending, groups: usize, refined: bool) !ClusterLists {
        const starts = try gpa.alloc(u32, groups + 2);
        errdefer gpa.free(starts);
        @memset(starts, 0);
        for (clusters) |p| if (key(p, refined)) |g| {
            starts[g + 2] += 1;
        };
        for (2..starts.len) |k| starts[k] += starts[k - 1];
        const ids = try gpa.alloc(u32, starts[starts.len - 1]);
        for (clusters, 0..) |p, c| if (key(p, refined)) |g| {
            ids[starts[g + 1]] = @intCast(c);
            starts[g + 1] += 1;
        };
        return .{ .ids = ids, .starts = starts };
    }

    fn key(p: Output.Pending, refined: bool) ?usize {
        if (!refined) return p.group;
        return if (p.refined >= 0) @intCast(p.refined) else null;
    }

    fn of(l: ClusterLists, group: usize) []const u32 {
        return l.ids[l.starts[group]..l.starts[group + 1]];
    }

    fn deinit(l: ClusterLists, gpa: std.mem.Allocator) void {
        gpa.free(l.ids);
        gpa.free(l.starts);
    }
};

const Pieces = struct {
    ids: std.AutoHashMapUnmanaged([3]u32, u32) = .empty,
    parents: std.ArrayList(u32) = .empty,
    centres: std.ArrayList([4]f64) = .empty,
    moved: std.AutoHashMapUnmanaged(u32, u32) = .empty,

    fn deinit(p: *Pieces, gpa: std.mem.Allocator) void {
        p.ids.deinit(gpa);
        p.parents.deinit(gpa);
        p.centres.deinit(gpa);
        p.moved.deinit(gpa);
    }

    fn root(p: *Pieces, i: u32) u32 {
        var r = i;
        while (p.parents.items[r] != r) r = p.parents.items[r];
        var k = i;
        while (p.parents.items[k] != r) {
            const next = p.parents.items[k];
            p.parents.items[k] = r;
            k = next;
        }
        return r;
    }

    fn id(p: *Pieces, gpa: std.mem.Allocator, position: [3]f32) !u32 {
        const e = try p.ids.getOrPut(gpa, @bitCast(position));
        if (!e.found_existing) {
            e.value_ptr.* = @intCast(p.parents.items.len);
            try p.parents.append(gpa, e.value_ptr.*);
        }
        return e.value_ptr.*;
    }

    fn scale(p: *Pieces, gpa: std.mem.Allocator, out: *Output, clusters: []const u32, s: f32, locks: []const u8, borders: std.AutoHashMapUnmanaged([3]u32, c_int), depth: c_int) !void {
        p.ids.clearRetainingCapacity();
        p.parents.clearRetainingCapacity();
        const V = @Vector(3, f32);
        for (clusters) |c| {
            const q = out.clusters.items[c];
            const tris = out.indices.items[q.index_offset..][0 .. q.triangle_count * 3];
            for (0..tris.len / 3) |t| {
                const a = p.root(try p.id(gpa, out.vertices.items[tris[t * 3]].position));
                for (1..3) |k| {
                    const b = p.root(try p.id(gpa, out.vertices.items[tris[t * 3 + k]].position));
                    if (a != b) p.parents.items[b] = a;
                }
            }
        }
        try p.centres.resize(gpa, p.parents.items.len);
        @memset(p.centres.items, @splat(0));
        for (clusters) |c| {
            const q = out.clusters.items[c];
            const tris = out.indices.items[q.index_offset..][0 .. q.triangle_count * 3];
            for (0..tris.len / 3) |t| {
                const corners = [3]V{ out.vertices.items[tris[t * 3]].position, out.vertices.items[tris[t * 3 + 1]].position, out.vertices.items[tris[t * 3 + 2]].position };
                const area = @max(surfaceArea(out.vertices.items, tris[t * 3 ..][0..3]), 1e-12);
                const centre = (corners[0] + corners[1] + corners[2]) / @as(V, @splat(3));
                const r = &p.centres.items[p.root(p.ids.get(@bitCast(corners[0])).?)];
                inline for (0..3) |k| r[k] += area * centre[k];
                r[3] += area;
            }
        }
        p.moved.clearRetainingCapacity();
        for (clusters) |c| {
            const q = out.clusters.items[c];
            for (out.indices.items[q.index_offset..][0 .. q.triangle_count * 3]) |*index| {
                const i = index.*;
                if (p.moved.get(i)) |copy| {
                    index.* = copy;
                    continue;
                }
                const position: V = out.vertices.items[i].position;
                const border = borders.get(@bitCast(out.vertices.items[i].position));
                if ((i < out.original.len and locks[i] != 0) or (border != null and border.? >= depth)) {
                    try p.moved.put(gpa, i, i);
                    continue;
                }
                const r = p.centres.items[p.root(p.ids.get(@bitCast(out.vertices.items[i].position)).?)];
                const centre: V = .{ @floatCast(r[0] / r[3]), @floatCast(r[1] / r[3]), @floatCast(r[2] / r[3]) };
                var v = out.vertices.items[i];
                v.position = centre + (position - centre) * @as(V, @splat(s));
                const copy: u32 = if (i < out.original.len) @intCast(out.vertices.items.len) else i;
                if (copy == i) out.vertices.items[i] = v else {
                    try out.vertices.append(gpa, v);
                    try out.sources.append(gpa, i);
                }
                try p.moved.put(gpa, i, copy);
                index.* = copy;
            }
        }
    }
};

fn strandsWidth(gpa: std.mem.Allocator, out: *const Output, clusters: []const u32) !f32 {
    const Strand = struct {
        wide: f32,
        area: f64,
        fn narrower(_: void, a: @This(), b: @This()) bool {
            return a.wide < b.wide;
        }
    };
    var strands: std.ArrayList(Strand) = .empty;
    defer strands.deinit(gpa);
    var left: f64 = 0;
    for (clusters) |c| {
        const p = out.clusters.items[c];
        for (0..p.triangle_count) |t| {
            const triangle = out.indices.items[p.index_offset + t * 3 ..][0..3];
            const area = surfaceArea(out.vertices.items, triangle);
            try strands.append(gpa, .{ .wide = strandWidth(out.vertices.items, triangle), .area = area });
            left += 0.75 * area;
        }
    }
    std.mem.sort(Strand, strands.items, {}, Strand.narrower);
    return for (strands.items) |s| {
        left -= s.area;
        if (left <= 0) break s.wide;
    } else 0;
}

fn strandWidth(vertices: []const baked.Vertex, triangle: *const [3]u32) f32 {
    var long: f32 = 0;
    for (0..3) |k| {
        const side = @as(@Vector(3, f32), vertices[triangle[k]].position) - @as(@Vector(3, f32), vertices[triangle[(k + 1) % 3]].position);
        long = @max(long, @sqrt(@reduce(.Add, side * side)));
    }
    return if (long > 0) @floatCast(2 * surfaceArea(vertices, triangle) / long) else 0;
}

fn coverageByLevel(gpa: std.mem.Allocator, input: Input, out: *const Output, fractions: []const f64) ![]Coverage {
    const kept = try gpa.alloc(f64, out.clusters.items.len);
    defer gpa.free(kept);
    for (out.clusters.items, kept) |p, *k| k.* = clusterArea(out, p, fractions);
    var coverage: std.ArrayList(Coverage) = .empty;
    errdefer coverage.deinit(gpa);
    for (input.materials, 0..) |m, i| {
        if (m.alpha_cutoff == 0 and !dilates(m)) continue;
        var deepest: ?u32 = null;
        for (out.clusters.items) |p| if (p.material == i) {
            const depth: u32 = @intCast(out.groups.items[p.group].depth);
            deepest = @max(deepest orelse 0, depth);
        };
        var full: f64 = 0;
        for (0..(deepest orelse continue) + 1) |level| {
            var area: f64 = 0;
            for (out.clusters.items, kept) |p, k| if (p.material == i) {
                const g = out.groups.items[p.group];
                if (g.depth == level or (g.depth < level and g.simplified.@"error" == std.math.floatMax(f32))) area += k;
            };
            if (level == 0) full = area else try coverage.append(gpa, .{ .material = @intCast(i), .level = @intCast(level), .share = @floatCast(if (full > 0) area / full else 0) });
        }
    }
    return coverage.toOwnedSlice(gpa);
}

fn decibels(mse: f64) f64 {
    return 10 * std.math.log10(255 * 255 / mse);
}

const Use = struct { format: baked.Format, encoding: bc.Use = .{} };

fn textureUses(gpa: std.mem.Allocator, input: Input) ![]Use {
    const uses = try gpa.alloc(Use, input.textures.len);
    errdefer gpa.free(uses);
    const read = try gpa.alloc(bool, input.textures.len);
    defer gpa.free(read);
    @memset(read, false);
    for (uses, input.textures) |*u, t| u.* = .{ .format = if (t.srgb) .bc7_srgb else .bc7_unorm };
    for (input.materials) |m| {
        const fields = [_]struct { u32, baked.Format }{ .{ m.base_color_texture, .bc7_srgb }, .{ m.normal_texture, .bc5_unorm }, .{ m.metallic_roughness_texture, .bc7_unorm } };
        for (fields, 0..) |f, k| if (f[0] != baked.no_texture) {
            const u = &uses[f[0]];
            if (!read[f[0]]) u.* = .{ .format = f[1], .encoding = .{ .channels = if (k == 2) .{ false, true, true, false } else .{ true, true, true, false } } };
            if (read[f[0]] and u.format != f[1]) return error.InvalidTexture;
            read[f[0]] = true;
            if (k == 2 and m.finish_masked == 1) u.encoding.channels[0] = true;
            if (k == 0 and input.keep_alpha) u.encoding.channels[3] = true;
            if (k == 0 and m.alpha_cutoff > 0 and u.encoding.alpha_threshold == null) {
                const t = if (m.base_color_factor[3] > 0) m.alpha_cutoff / m.base_color_factor[3] else 1;
                u.encoding.alpha_threshold = @intFromFloat(std.math.clamp(@ceil(t * 255), 1, 255));
                u.encoding.channels[3] = true;
            }
        };
    }
    return uses;
}

fn validate(input: Input) !void {
    const vertices = input.vertices;
    const indices = input.indices;
    const triangles = indices.len / 3;
    if (indices.len == 0 or indices.len % 3 != 0 or vertices.len >= std.math.maxInt(u32)) return error.InvalidMesh;
    if (input.follows.len > 0 and input.follows.len != vertices.len) return error.InvalidMesh;
    for (indices) |i| if (i >= vertices.len) return error.InvalidMesh;
    for (vertices) |v| for (v.position ++ v.normal ++ [2]f32{ v.u, v.v }) |x| if (!std.math.isFinite(x)) return error.InvalidMesh;
    if (input.triangle_materials.len != 0 and input.triangle_materials.len != triangles) return error.InvalidMesh;
    var in_parts: usize = 0;
    for (input.parts) |p| {
        if (p.triangles == 0) return error.InvalidMesh;
        in_parts += p.triangles;
    }
    if (in_parts > triangles) return error.InvalidMesh;
    if (input.joints.len != 0 and input.joints.len != vertices.len) return error.InvalidMesh;
    if (!std.math.isPowerOfTwo(input.voxel_side) or input.voxel_side < 4 or input.voxel_side > voxel.max_side) return error.InvalidMesh;
    for (input.places) |p| if (p.part >= input.parts.len) return error.InvalidMesh;
    if (input.materials.len == 0 or input.materials.len > 1 << 24) return error.InvalidMesh;
    for (input.triangle_materials) |m| if (m >= input.materials.len) return error.InvalidMesh;
    for (input.materials) |m| if (!(m.alpha_cutoff >= 0 and m.alpha_cutoff <= 1)) return error.InvalidMesh;
    for (input.materials) |m| for ([_]u32{ m.base_color_texture, m.normal_texture, m.metallic_roughness_texture }, 0..) |t, k| {
        if (t != baked.no_texture and t >= input.textures.len) return error.InvalidMesh;
        if (t != baked.no_texture and input.textures[t].srgb != (k == 0)) return error.InvalidTexture;
    };
    for (input.textures) |t| {
        const i = t.image;
        if (i.width == 0 or i.height == 0 or i.width > baked.max_texture_size or i.height > baked.max_texture_size) return error.InvalidTexture;
        if (i.pixels.len != @as(usize, i.width) * i.height * 4) return error.InvalidTexture;
    }
    if (input.max_texture_size == 0 or input.triangle_budget == 0 or !(input.foliage_error > 0 and std.math.isFinite(input.foliage_error)) or !(input.wood_error > 0 and std.math.isFinite(input.wood_error))) return error.InvalidMesh;
}

fn withStandIn(gpa: std.mem.Allocator, arena: std.mem.Allocator, input: Input, whole: Input, config: meshopt.Config) !Input {
    const s = try simplify(gpa, whole, config, stand_in_triangles, true);
    defer s.deinit(gpa);
    var out = input;
    out.vertices = try std.mem.concat(arena, baked.Vertex, &.{ input.vertices, s.vertices });
    const indices = try arena.alloc(u32, input.indices.len + s.indices.len);
    @memcpy(indices[0..input.indices.len], input.indices);
    for (indices[input.indices.len..], s.indices) |*to, i| to.* = i + @as(u32, @intCast(input.vertices.len));
    out.indices = indices;
    const triangle_materials = try arena.alloc(u32, indices.len / 3);
    for (triangle_materials[0 .. input.indices.len / 3], 0..) |*m, t| m.* = materialOf(input, t);
    @memcpy(triangle_materials[input.indices.len / 3 ..], s.triangle_materials);
    out.triangle_materials = triangle_materials;
    if (input.joints.len > 0) {
        const joints = try arena.alloc(baked.Joints, out.vertices.len);
        @memcpy(joints[0..input.joints.len], input.joints);
        @memset(joints[input.joints.len..], std.mem.zeroes(baked.Joints));
        out.joints = joints;
    }
    out.parts = try std.mem.concat(arena, Part, &.{ input.parts, &.{.{ .triangles = s.indices.len / 3 }} });
    return out;
}

pub fn unfolded(arena: std.mem.Allocator, input: Input) !Input {
    if (input.parts.len == 0) return input;
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    var indices: std.ArrayList(u32) = .empty;
    var triangle_materials: std.ArrayList(u32) = .empty;
    for (0..input.places.len + 1) |n| {
        const shape = input.shape(if (n == 0) 0 else input.places[n - 1].part + 1);
        if (shape.indices.len == 0) continue;
        const lo, const hi = std.mem.minMax(u32, shape.indices);
        const first: u32 = @intCast(vertices.items.len);
        for (input.vertices[lo .. hi + 1]) |given| {
            var v = given;
            if (n > 0) {
                v.position = input.places[n - 1].point(v.position);
                v.normal = input.places[n - 1].way(v.normal);
            }
            try vertices.append(arena, v);
        }
        for (shape.indices) |i| try indices.append(arena, i - lo + first);
        for (0..shape.indices.len / 3) |t| try triangle_materials.append(arena, materialOf(shape, t));
    }
    var all = input;
    all.vertices = vertices.items;
    all.indices = indices.items;
    all.triangle_materials = triangle_materials.items;
    all.parts = &.{};
    all.places = &.{};
    all.joints = &.{};
    return all;
}

fn materialOf(input: Input, triangle: usize) u32 {
    return if (input.triangle_materials.len == 0) 0 else input.triangle_materials[triangle];
}

fn materialTriangles(gpa: std.mem.Allocator, input: Input, m: usize, subset: *std.ArrayList(u32)) !void {
    subset.clearRetainingCapacity();
    for (0..input.indices.len / 3) |t| if (materialOf(input, t) == m) try subset.appendSlice(gpa, input.indices[t * 3 ..][0..3]);
}

/// The weight meshoptimizer's README and demo use.
fn attributeWeights(vertices: []const baked.Vertex, indices: []const u32) [5]f32 {
    const uv = uvWeight(vertices, indices);
    return .{ uv, 0.5, 0.5, 0.5, uv };
}

fn clodMesh(work: []const baked.Vertex, subset: []const u32, locks: []const u8, weights: *const [5]f32) meshopt.Mesh {
    const uv = weights[0] > 0;
    return .{
        .indices = subset.ptr,
        .index_count = subset.len,
        .vertex_count = work.len,
        .vertex_positions = &work[0].position,
        .vertex_positions_stride = @sizeOf(baked.Vertex),
        .vertex_attributes = if (uv) @ptrCast(&work[0].u) else &work[0].normal,
        .vertex_attributes_stride = @sizeOf(baked.Vertex),
        .vertex_lock = locks.ptr,
        .attribute_weights = if (uv) weights else weights[1..4],
        .attribute_count = if (uv) 5 else 3,
        .attribute_protect_mask = if (uv) 0b10001 else 0,
    };
}

const Simplified = struct {
    vertices: []baked.Vertex,
    indices: []u32,
    triangle_materials: []u32,
    joints: []baked.Joints,
    budget: Budget,

    fn deinit(s: Simplified, gpa: std.mem.Allocator) void {
        gpa.free(s.vertices);
        gpa.free(s.indices);
        gpa.free(s.triangle_materials);
        gpa.free(s.joints);
    }
};

fn simplify(gpa: std.mem.Allocator, input: Input, config: meshopt.Config, limit: usize, thin: bool) !Simplified {
    const triangles = input.indices.len / 3;
    const work = try gpa.dupe(baked.Vertex, input.vertices);
    defer gpa.free(work);
    const locks = try seamLocks(gpa, input);
    defer gpa.free(locks);
    var indices: std.ArrayList(u32) = .empty;
    defer indices.deinit(gpa);
    var materials: std.ArrayList(u32) = .empty;
    defer materials.deinit(gpa);
    var subset: std.ArrayList(u32) = .empty;
    defer subset.deinit(gpa);
    var budget: Budget = .{ .@"error" = 0, .leaf_area = null };
    var leaf_area: [2]f64 = .{ 0, 0 };
    var leaves: usize = 0;
    for (0..triangles) |t| leaves += @intFromBool(dilates(input.materials[materialOf(input, t)]));
    const for_leaves = @min(leaves, limit - @min(triangles - leaves, limit / 4));
    for (input.materials, 0..) |material, m| {
        try materialTriangles(gpa, input, m, &subset);
        if (subset.items.len == 0) continue;
        var c = config;
        c.simplify_dilate_borders = dilates(material);
        const weights = attributeWeights(input.vertices, subset.items);
        const share = if (dilates(material)) for_leaves * (subset.items.len / 3) / leaves else (limit - for_leaves) * (subset.items.len / 3) / (triangles - leaves);
        const target = @max(1, share) * 3;
        const start = indices.items.len;
        try indices.resize(gpa, start + subset.items.len);
        var err: f32 = 0;
        const count = meshopt.clodSimplify(c, clodMesh(work, subset.items, locks, &weights), target, thin and dilates(material), indices.items[start..].ptr, &err);
        indices.shrinkRetainingCapacity(start + count);
        try materials.appendNTimes(gpa, @intCast(m), count / 3);
        budget.@"error" = @max(budget.@"error", err);
        if (c.simplify_dilate_borders) {
            leaf_area[0] += surfaceArea(input.vertices, subset.items);
            leaf_area[1] += surfaceArea(work, indices.items[start..]);
        }
    }
    if (leaf_area[0] > 0) budget.leaf_area = @floatCast(leaf_area[1] / leaf_area[0]);

    const remap = try gpa.alloc(u32, work.len);
    defer gpa.free(remap);
    @memset(remap, std.math.maxInt(u32));
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    defer vertices.deinit(gpa);
    var joints: std.ArrayList(baked.Joints) = .empty;
    defer joints.deinit(gpa);
    for (indices.items) |*i| {
        if (remap[i.*] == std.math.maxInt(u32)) {
            remap[i.*] = @intCast(vertices.items.len);
            try vertices.append(gpa, work[i.*]);
            if (input.joints.len > 0) try joints.append(gpa, input.joints[i.*]);
        }
        i.* = remap[i.*];
    }
    const kept = try vertices.toOwnedSlice(gpa);
    errdefer gpa.free(kept);
    const kept_indices = try indices.toOwnedSlice(gpa);
    errdefer gpa.free(kept_indices);
    const kept_materials = try materials.toOwnedSlice(gpa);
    errdefer gpa.free(kept_materials);
    return .{ .vertices = kept, .indices = kept_indices, .triangle_materials = kept_materials, .joints = try joints.toOwnedSlice(gpa), .budget = budget };
}

fn keptArea(vertices: []align(1) const baked.Vertex, indices: []align(1) const u32, m: baked.Material, textures: []const Texture) [2]f64 {
    var sum: [2]f64 = .{ 0, 0 };
    for (0..indices.len / 3) |t| {
        const area = surfaceArea(vertices, indices[t * 3 ..][0..3]);
        sum[0] += area;
        sum[1] += area * passingFraction(vertices, indices[t * 3 ..][0..3], m, textures);
    }
    return sum;
}

fn passingFraction(vertices: []align(1) const baked.Vertex, corners: []align(1) const u32, m: baked.Material, textures: []const Texture) f64 {
    if (m.alpha_cutoff <= 0) return 1;
    if (m.base_color_texture == baked.no_texture) return @floatFromInt(@intFromBool(m.base_color_factor[3] >= m.alpha_cutoff));
    const image = textures[m.base_color_texture].image;
    const size: [2]f32 = .{ @floatFromInt(image.width), @floatFromInt(image.height) };
    const c = [3]baked.Vertex{ vertices[corners[0]], vertices[corners[1]], vertices[corners[2]] };
    var longest: f32 = 0;
    for (0..3) |k| {
        const a = c[k];
        const b = c[(k + 1) % 3];
        longest = @max(longest, std.math.hypot((b.u - a.u) * size[0], (b.v - a.v) * size[1]));
    }
    const n: u32 = @intFromFloat(std.math.clamp(@ceil(longest / 2), 1, 8));
    const nf: f32 = @floatFromInt(n);
    var passing: u32 = 0;
    for (0..n) |i| for (0..n - i) |j| for (0..2) |half| {
        if (half == 1 and i + j + 1 >= n) continue;
        const o: f32 = if (half == 0) 1.0 / 3.0 else 2.0 / 3.0;
        const a = (@as(f32, @floatFromInt(i)) + o) / nf;
        const b = (@as(f32, @floatFromInt(j)) + o) / nf;
        const g = 1 - a - b;
        const alpha = bilinearAlpha(image.pixels, image.width, image.height, g * c[0].u + a * c[1].u + b * c[2].u, g * c[0].v + a * c[1].v + b * c[2].v, 255) / 255;
        passing += @intFromBool(alpha * m.base_color_factor[3] >= m.alpha_cutoff);
    };
    return @as(f64, @floatFromInt(passing)) / (nf * nf);
}

fn bilinearAlpha(pixels: []const u8, w: u32, h: u32, u: f32, v: f32, scale: u32) f32 {
    const x = u * @as(f32, @floatFromInt(w)) - 0.5;
    const y = v * @as(f32, @floatFromInt(h)) - 0.5;
    const x0 = @floor(x);
    const y0 = @floor(y);
    var sum: f32 = 0;
    for ([_][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |d| {
        const wx = if (d[0] == 0) 1 - (x - x0) else x - x0;
        const wy = if (d[1] == 0) 1 - (y - y0) else y - y0;
        const ix: usize = @intCast(@mod(@as(i64, @intFromFloat(x0 + d[0])), w));
        const iy: usize = @intCast(@mod(@as(i64, @intFromFloat(y0 + d[1])), h));
        sum += wx * wy * @as(f32, @floatFromInt(scaled(pixels[(iy * w + ix) * 4 + 3], scale)));
    }
    return sum;
}

fn alphaUsage(gpa: std.mem.Allocator, input: Input, texture: u32, w: u32, h: u32) ![]f32 {
    var areas: std.AutoArrayHashMapUnmanaged([6]u32, f64) = .empty;
    defer areas.deinit(gpa);
    for (0..input.indices.len / 3) |t| {
        const m = input.materials[materialOf(input, t)];
        if (m.base_color_texture != texture or m.alpha_cutoff <= 0) continue;
        const c = input.indices[t * 3 ..][0..3];
        const uv: [6]f32 = .{ input.vertices[c[0]].u, input.vertices[c[0]].v, input.vertices[c[1]].u, input.vertices[c[1]].v, input.vertices[c[2]].u, input.vertices[c[2]].v };
        const e = try areas.getOrPut(gpa, @bitCast(uv));
        if (!e.found_existing) e.value_ptr.* = 0;
        e.value_ptr.* += surfaceArea(input.vertices, c);
    }
    const usage = try gpa.alloc(f32, @as(usize, w) * h);
    @memset(usage, 0);
    const size: [2]f32 = .{ @floatFromInt(w), @floatFromInt(h) };
    for (areas.keys(), areas.values()) |key, area| {
        const uv: [6]f32 = @bitCast(key);
        var p: [3][2]f32 = undefined;
        for (&p, 0..) |*q, k| q.* = .{ uv[k * 2] * size[0], uv[k * 2 + 1] * size[1] };
        const twice = (p[1][0] - p[0][0]) * (p[2][1] - p[0][1]) - (p[2][0] - p[0][0]) * (p[1][1] - p[0][1]);
        const lo: [2]f32 = .{ @floor(@min(p[0][0], p[1][0], p[2][0]) - 0.5), @floor(@min(p[0][1], p[1][1], p[2][1]) - 0.5) };
        const hi: [2]f32 = .{ @ceil(@max(p[0][0], p[1][0], p[2][0]) - 0.5), @ceil(@max(p[0][1], p[1][1], p[2][1]) - 0.5) };
        var inside: f64 = 0;
        for (0..2) |pass| {
            var y = lo[1];
            while (y <= hi[1]) : (y += 1) {
                var x = lo[0];
                while (x <= hi[0]) : (x += 1) {
                    const q: [2]f32 = .{ x + 0.5, y + 0.5 };
                    var in = twice != 0;
                    for (0..3) |k| {
                        const a = p[k];
                        const b = p[(k + 1) % 3];
                        in = in and ((b[0] - a[0]) * (q[1] - a[1]) - (q[0] - a[0]) * (b[1] - a[1])) * twice >= 0;
                    }
                    if (!in) continue;
                    if (pass == 0) inside += 1 else usage[texelAt(x, y, w, h)] += @floatCast(area / inside);
                }
            }
            if (inside == 0) {
                usage[texelAt(@floor((p[0][0] + p[1][0] + p[2][0]) / 3), @floor((p[0][1] + p[1][1] + p[2][1]) / 3), w, h)] += @floatCast(area);
                break;
            }
        }
    }
    return usage;
}

fn texelAt(x: f32, y: f32, w: u32, h: u32) usize {
    const ix: usize = @intCast(@mod(@as(i64, @intFromFloat(x)), w));
    const iy: usize = @intCast(@mod(@as(i64, @intFromFloat(y)), h));
    return iy * w + ix;
}

fn surfaceArea(vertices: []align(1) const baked.Vertex, indices: []align(1) const u32) f64 {
    const V = @Vector(3, f32);
    var sum: f64 = 0;
    for (0..indices.len / 3) |t| {
        const a: V = vertices[indices[t * 3]].position;
        const b: V = vertices[indices[t * 3 + 1]].position;
        const c: V = vertices[indices[t * 3 + 2]].position;
        const e = b - a;
        const f = c - a;
        sum += length(.{ e[1] * f[2] - e[2] * f[1], e[2] * f[0] - e[0] * f[2], e[0] * f[1] - e[1] * f[0] }) / 2;
    }
    return sum;
}

fn seamLocks(gpa: std.mem.Allocator, input: Input) ![]u8 {
    const many = std.math.maxInt(u32);
    var owner: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    defer owner.deinit(gpa);
    for (input.indices, 0..) |i, k| {
        const m = materialOf(input, k / 3);
        const e = try owner.getOrPut(gpa, @bitCast(input.vertices[i].position));
        if (!e.found_existing) e.value_ptr.* = m else if (e.value_ptr.* != m) e.value_ptr.* = many;
    }
    const locks = try gpa.alloc(u8, input.vertices.len);
    for (input.vertices, locks) |v, *l| l.* = if (owner.get(@bitCast(v.position)) == many) meshopt.vertex_lock else 0;
    return locks;
}

/// The weight meshoptimizer's README suggests, 1 / sqrt(mean texture area of a triangle).
fn uvWeight(vertices: []const baked.Vertex, indices: []const u32) f32 {
    var area: f64 = 0;
    for (0..indices.len / 3) |t| {
        const a = vertices[indices[t * 3]];
        const b = vertices[indices[t * 3 + 1]];
        const c = vertices[indices[t * 3 + 2]];
        area += @abs((b.u - a.u) * (c.v - a.v) - (c.u - a.u) * (b.v - a.v)) / 2;
    }
    if (!(area > 0)) return 0;
    return @floatCast(1 / @sqrt(area / @as(f64, @floatFromInt(indices.len / 3))));
}

/// Castaño 2010, "Computing Alpha Mipmaps".
fn mipChain(gpa: std.mem.Allocator, texels: *std.ArrayList(u8), image: png.Image, srgb: bool, format: baked.Format, use: bc.Use, usage: []const f32, usage_level: u32, coverage: []f32) ![4]u64 {
    const alpha_threshold = use.alpha_threshold;
    var w = image.width;
    var h = image.height;
    var level = image.pixels;
    defer if (level.ptr != image.pixels.ptr) gpa.free(level);
    const out = try gpa.alloc(u8, level.len);
    defer gpa.free(out);
    const decoded = try gpa.alloc(u8, level.len);
    defer gpa.free(decoded);
    var weights: std.ArrayList([]f32) = .empty;
    defer {
        for (weights.items[@min(1, weights.items.len)..]) |x| gpa.free(x);
        weights.deinit(gpa);
    }
    if (alpha_threshold != null) {
        try weights.append(gpa, @constCast(usage));
        var ww = @max(1, w >> @intCast(usage_level));
        var wh = @max(1, h >> @intCast(usage_level));
        while (ww > 1 or wh > 1) {
            const next = try gpa.alloc(f32, @as(usize, @max(1, ww / 2)) * @max(1, wh / 2));
            sumHalve(weights.getLast(), ww, wh, next);
            try weights.append(gpa, next);
            ww = @max(1, ww / 2);
            wh = @max(1, wh / 2);
        }
    }
    var target: f64 = 0;
    var sse: [4]u64 = @splat(0);
    for (0..baked.mipCount(w, h)) |k| {
        if (k > 0) {
            const next = try gpa.alloc(u8, @as(usize, @max(1, w / 2)) * @max(1, h / 2) * 4);
            halve(level, w, h, next, srgb);
            if (level.ptr != image.pixels.ptr) gpa.free(level);
            level = next;
            w = @max(1, w / 2);
            h = @max(1, h / 2);
        }
        const texture = out[0..level.len];
        const points: u32 = std.math.clamp(256 / @max(w, h), 2, 8);
        const log_points = std.math.log2_int(u32, points);
        const j = @max(@as(u32, @intCast(k)) -| log_points, usage_level);
        const sub = if (j >= k) points << @intCast(j - k) else points >> @intCast(k - j);
        const fine = if (alpha_threshold != null) weights.items[j - usage_level] else &.{};
        const fw = @max(1, image.width >> @intCast(j));
        const fh = @max(1, image.height >> @intCast(j));
        if (k == 0) if (alpha_threshold) |t| {
            target = passingShare(fine, fw, fh, sub, level, w, h, t, 255);
        };
        var want = target;
        const start = texels.items.len;
        var first: ?struct { err: f64, share: f32, bytes: []u8 } = null;
        defer if (first) |f| gpa.free(f.bytes);
        for (0..2) |attempt| {
            @memcpy(texture, level);
            if (alpha_threshold) |t| if (k > 0) {
                const s = alphaScale(fine, fw, fh, sub, level, w, h, t, want, target);
                for (0..texture.len / 4) |i| texture[i * 4 + 3] = scaled(texture[i * 4 + 3], s);
            };
            texels.shrinkRetainingCapacity(start);
            const read = decoded[0..level.len];
            if (format.compressed()) {
                try texels.resize(gpa, start + @as(usize, (w + 3) / 4) * ((h + 3) / 4) * 16);
                const e = bc.encodeLevel(format, texture, w, h, texels.items[start..], use);
                if (k == 0) sse = e;
                if (alpha_threshold != null) baked.decodeLevel(format, texels.items[start..], w, h, read);
            } else {
                try texels.appendSlice(gpa, texture);
                @memcpy(read, texture);
            }
            const t = alpha_threshold orelse break;
            const got = passingShare(fine, fw, fh, sub, read, w, h, t, 255);
            const err = @abs(got - target);
            if (first) |f| if (f.err <= err) {
                @memcpy(texels.items[start..], f.bytes);
                coverage[k] = f.share;
                break;
            };
            coverage[k] = if (target > 0) @floatCast(got / target) else 1;
            if (k == 0 or attempt == 1 or got == 0 or err <= alpha_tolerance * target) break;
            first = .{ .err = err, .share = coverage[k], .bytes = try gpa.dupe(u8, texels.items[start..]) };
            want = @min(1, want * target / got);
        }
    }
    return sse;
}

const alpha_tolerance = 0.01;

fn passingShare(weights: []const f32, ww: u32, wh: u32, sub: u32, pixels: []const u8, w: u32, h: u32, threshold: u8, scale: u32) f64 {
    const job: Share = .{ .weights = weights, .ww = ww, .wh = wh, .sub = sub, .pixels = pixels, .w = w, .h = h, .threshold = threshold, .scale = scale };
    var sums: [Share.chunks][2]f64 = undefined;
    const threads: usize = @min(Share.chunks, wh, 16, std.Thread.getCpuCount() catch 1);
    var running: [16]?std.Thread = @splat(null);
    for (0..threads) |t| {
        if (t + 1 < threads) running[t] = std.Thread.spawn(.{}, Share.run, .{ job, t, threads, &sums }) catch null;
        if (running[t] == null) job.run(t, threads, &sums);
    }
    for (running[0..threads]) |r| if (r) |thread| thread.join();
    var total: [2]f64 = .{ 0, 0 };
    for (sums) |x| {
        total[0] += x[0];
        total[1] += x[1];
    }
    return if (total[0] > 0) total[1] / total[0] else 0;
}

const Share = struct {
    weights: []const f32,
    ww: u32,
    wh: u32,
    sub: u32,
    pixels: []const u8,
    w: u32,
    h: u32,
    threshold: u8,
    scale: u32,

    const chunks = 64;

    fn run(j: Share, first: usize, step: usize, sums: *[chunks][2]f64) void {
        const pw: f32 = @floatFromInt(j.ww * j.sub);
        const ph: f32 = @floatFromInt(j.wh * j.sub);
        var c = first;
        while (c < chunks) : (c += step) {
            var sum: f64 = 0;
            var passing: f64 = 0;
            for (j.wh * c / chunks..j.wh * (c + 1) / chunks) |y| for (0..j.ww) |x| {
                const weight = j.weights[y * j.ww + x];
                if (weight == 0) continue;
                sum += weight;
                var parts: u32 = 0;
                for (0..j.sub) |sy| for (0..j.sub) |sx| {
                    const px = x * j.sub + sx;
                    const py = y * j.sub + sy;
                    const r = std.hash.int(@as(u64, py) << 32 | px);
                    const u = (@as(f32, @floatFromInt(px)) + @as(f32, @floatFromInt(r & 0xffff)) / 65536) / pw;
                    const v = (@as(f32, @floatFromInt(py)) + @as(f32, @floatFromInt(r >> 16 & 0xffff)) / 65536) / ph;
                    parts += @intFromBool(bilinearAlpha(j.pixels, j.w, j.h, u, v, j.scale) >= @as(f32, @floatFromInt(j.threshold)));
                };
                passing += weight * @as(f64, @floatFromInt(parts)) / @as(f64, @floatFromInt(j.sub * j.sub));
            };
            sums[c] = .{ sum, passing };
        }
    }
};

fn alphaScale(weights: []const f32, ww: u32, wh: u32, sub: u32, level: []const u8, w: u32, h: u32, threshold: u8, want: f64, target: f64) u32 {
    if (@abs(passingShare(weights, ww, wh, sub, level, w, h, threshold, 255) - want) <= alpha_tolerance * target) return 255;
    var lo: u32 = 0;
    var hi: u32 = 255 * 64;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (passingShare(weights, ww, wh, sub, level, w, h, threshold, mid) >= want) hi = mid else lo = mid + 1;
    }
    if (lo > 0 and want - passingShare(weights, ww, wh, sub, level, w, h, threshold, lo - 1) < passingShare(weights, ww, wh, sub, level, w, h, threshold, lo) - want) return lo - 1;
    return lo;
}

fn sumHalve(src: []const f32, w: u32, h: u32, dst: []f32) void {
    const nw = @max(1, w / 2);
    for (0..@max(1, h / 2)) |y| for (0..nw) |x| {
        var sum: f32 = 0;
        for ([_][2]usize{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |d| sum += src[@min(2 * y + d[1], h - 1) * w + @min(2 * x + d[0], w - 1)];
        dst[y * nw + x] = sum;
    };
}

fn scaled(alpha: u8, scale: u32) u8 {
    return @intCast(@min(255, (@as(u32, alpha) * scale + 127) / 255));
}

fn reduce(gpa: std.mem.Allocator, t: Texture, max: u32) !png.Image {
    var image = t.image;
    while (@max(image.width, image.height) > max) {
        const w = @max(1, image.width / 2);
        const h = @max(1, image.height / 2);
        const smaller: png.Image = .{ .width = w, .height = h, .pixels = try gpa.alloc(u8, @as(usize, w) * h * 4) };
        halve(image.pixels, image.width, image.height, smaller.pixels, t.srgb);
        if (image.pixels.ptr != t.image.pixels.ptr) gpa.free(image.pixels);
        image = smaller;
    }
    return image;
}

fn halve(src: []const u8, w: u32, h: u32, dst: []u8, srgb: bool) void {
    const nw = @max(1, w / 2);
    const nh = @max(1, h / 2);
    for (0..nh) |y| for (0..nw) |x| for (0..4) |c| {
        var sum: f32 = 0;
        for ([_][2]usize{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |d| {
            const sx = @min(2 * x + d[0], w - 1);
            const sy = @min(2 * y + d[1], h - 1);
            const s = src[(sy * w + sx) * 4 + c];
            sum += if (srgb and c < 3) srgb_to_linear[s] else @as(f32, @floatFromInt(s)) / 255;
        }
        dst[(y * nw + x) * 4 + c] = if (srgb and c < 3) linearToSrgb(sum / 4) else @intFromFloat(@round(sum / 4 * 255));
    };
}

pub const srgb_to_linear = blk: {
    @setEvalBranchQuota(1_000_000);
    var table: [256]f32 = undefined;
    for (&table, 0..) |*l, i| {
        const s = @as(f32, @floatFromInt(i)) / 255;
        l.* = if (s <= 0.04045) s / 12.92 else std.math.pow(f32, (s + 0.055) / 1.055, 2.4);
    }
    break :blk table;
};

fn linearToSrgb(l: f32) u8 {
    const s = if (l <= 0.0031308) l * 12.92 else 1.055 * std.math.pow(f32, l, 1.0 / 2.4) - 0.055;
    return @intFromFloat(@round(std.math.clamp(s, 0, 1) * 255));
}

fn bounds(vertices: []const baked.Vertex, clusters: []const baked.Cluster) [4]f32 {
    const V = @Vector(3, f32);
    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for (vertices) |v| {
        lo = @min(lo, @as(V, v.position));
        hi = @max(hi, @as(V, v.position));
    }
    const centre = (lo + hi) * @as(V, @splat(0.5));
    var radius: f32 = 0;
    for (vertices) |v| radius = @max(radius, length(@as(V, v.position) - centre));
    for (clusters) |c| for ([_][4]f32{ c.self_sphere, c.parent_sphere }) |s| {
        radius = @max(radius, length(@as(V, s[0..3].*) - centre) + s[3]);
    };
    return .{ centre[0], centre[1], centre[2], radius * 1.0001 };
}

fn length(v: @Vector(3, f32)) f32 {
    return @sqrt(@reduce(.Add, v * v));
}

fn sphere(b: meshopt.Bounds) [4]f32 {
    return .{ b.center[0], b.center[1], b.center[2], b.radius };
}

const Output = struct {
    gpa: std.mem.Allocator,
    groups: std.ArrayList(meshopt.Group) = .empty,
    clusters: std.ArrayList(Pending) = .empty,
    indices: std.ArrayList(u32) = .empty,
    original: []const baked.Vertex,
    work: []const baked.Vertex,
    material: u32 = 0,
    vertices: std.ArrayList(baked.Vertex) = .empty,
    sources: std.ArrayList(u32) = .empty,
    copies: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    failed: bool = false,

    const Pending = struct { refined: c_int, group: u32, bounds: meshopt.Bounds, index_offset: u32, triangle_count: u32, material: u32 };

    fn deinit(o: *Output) void {
        o.groups.deinit(o.gpa);
        o.clusters.deinit(o.gpa);
        o.indices.deinit(o.gpa);
        o.vertices.deinit(o.gpa);
        o.sources.deinit(o.gpa);
        o.copies.deinit(o.gpa);
    }

    fn callback(context: ?*anyopaque, group: meshopt.Group, clusters: [*]const meshopt.Cluster, count: usize) callconv(.c) c_int {
        const o: *Output = @ptrCast(@alignCast(context));
        const id: u32 = @intCast(o.groups.items.len);
        o.add(id, group, clusters[0..count]) catch {
            o.failed = true;
        };
        return @intCast(id);
    }

    fn add(o: *Output, id: u32, group: meshopt.Group, clusters: []const meshopt.Cluster) !void {
        try o.groups.append(o.gpa, group);
        for (clusters) |c| {
            try o.clusters.append(o.gpa, .{
                .refined = c.refined,
                .group = id,
                .bounds = c.bounds,
                .index_offset = @intCast(o.indices.items.len),
                .triangle_count = @intCast(c.index_count / 3),
                .material = o.material,
            });
            o.copies.clearRetainingCapacity();
            for (c.indices[0..c.index_count]) |i| {
                if (std.meta.eql(o.work[i].position, o.original[i].position)) {
                    try o.indices.append(o.gpa, i);
                    continue;
                }
                const copy = try o.copies.getOrPut(o.gpa, i);
                if (!copy.found_existing) {
                    copy.value_ptr.* = @intCast(o.vertices.items.len);
                    try o.vertices.append(o.gpa, o.work[i]);
                    try o.sources.append(o.gpa, i);
                }
                try o.indices.append(o.gpa, copy.value_ptr.*);
            }
        }
    }
};

const testing = std.testing;

test "materials never share a cluster, and their seam stays closed" {
    const gpa = testing.allocator;
    const n = 64;
    var vertices: [(n + 1) * (n + 1)]baked.Vertex = undefined;
    for (0..n + 1) |y| for (0..n + 1) |x| {
        vertices[y * (n + 1) + x] = .{ .position = .{ @floatFromInt(x), @floatFromInt(y), 0 }, .normal = .{ 0, 0, 1 } };
    };
    var indices: [n * n * 6]u32 = undefined;
    var materials: [n * n * 2]u32 = undefined;
    for (0..n) |y| for (0..n) |x| {
        const a: u32 = @intCast(y * (n + 1) + x);
        @memcpy(indices[(y * n + x) * 6 ..][0..6], &[_]u32{ a, a + 1, a + n + 2, a, a + n + 2, a + n + 1 });
        @memset(materials[(y * n + x) * 2 ..][0..2], @intFromBool(x >= n / 2));
    };
    const result = try bake(gpa, .{ .vertices = &vertices, .indices = &indices, .triangle_materials = &materials, .materials = &.{ .{}, .{ .two_sided = 1 } } });
    defer result.deinit(gpa);
    const mesh = try baked.read(result.blob);
    for (mesh.clusters) |c| for (mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3]) |i| {
        const x = mesh.vertices[i].position[0];
        try testing.expect(if (c.material() == 0) x <= n / 2 else x >= n / 2);
    };
    var seam: std.AutoHashMapUnmanaged(u32, void) = .empty;
    defer seam.deinit(gpa);
    for (mesh.clusters) |c| if (c.parent_error == std.math.floatMax(f32)) for (mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3]) |i| {
        if (mesh.vertices[i].position[0] == n / 2) try seam.put(gpa, i, {});
    };
    try testing.expectEqual(@as(u32, n + 1), seam.count());
}

test "mip chains: box filtered, sRGB in linear light" {
    const gpa = testing.allocator;
    var pixels = [_]u8{ 0, 0, 0, 0, 255, 255, 255, 255, 9, 9, 9, 9, 255, 255, 255, 255, 0, 0, 0, 0, 9, 9, 9, 9 };
    var texels: std.ArrayList(u8) = .empty;
    defer texels.deinit(gpa);
    for ([_]bool{ false, true }) |srgb| _ = try mipChain(gpa, &texels, .{ .width = 3, .height = 2, .pixels = &pixels }, srgb, if (srgb) .rgba8_srgb else .rgba8_unorm, .{}, &.{}, 0, &.{});
    try testing.expectEqual(@as(usize, 2 * (24 + 4)), texels.items.len);
    try testing.expectEqualSlices(u8, &pixels, texels.items[0..24]);
    try testing.expectEqualSlices(u8, &.{ 128, 128, 128, 128 }, texels.items[24..28]);
    try testing.expectEqualSlices(u8, &.{ 188, 188, 188, 128 }, texels.items[52..56]);
}

test "texture coordinates survive simplification" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const n = 96;
    const vertices = try gpa.alloc(baked.Vertex, (n + 1) * (n + 1));
    for (0..n + 1) |i| for (0..n + 1) |j| {
        const s = @as(f32, @floatFromInt(i)) / n;
        const t = @as(f32, @floatFromInt(j)) / n;
        const u = 2 * std.math.pi * s;
        const v = 2 * std.math.pi * t;
        const r = 1.5 + 0.15 * @sin(9 * u) * @cos(7 * v);
        vertices[i * (n + 1) + j] = .{
            .position = .{ (4 + r * @cos(v)) * @cos(u), r * @sin(v), (4 + r * @cos(v)) * @sin(u) },
            .normal = .{ @cos(v) * @cos(u), @sin(v), @cos(v) * @sin(u) },
            .u = s,
            .v = t,
        };
    };
    var indices: std.ArrayList(u32) = .empty;
    for (0..n) |i| for (0..n) |j| {
        const a: u32 = @intCast(i * (n + 1) + j);
        try indices.appendSlice(gpa, &.{ a, a + n + 1, a + n + 2, a, a + n + 2, a + 1 });
    };
    const mesh = try baked.read((try bake(gpa, .{ .vertices = vertices, .indices = indices.items })).blob);

    const coarsest = mesh.clusters[0].self_error;
    for (0..8) |k| {
        const threshold = coarsest * @as(f32, @floatFromInt(k)) / 8;
        var worst: f32 = 0;
        for (mesh.clusters) |c| if (c.parent_error > threshold and c.self_error <= threshold) for (0..c.triangleCount()) |t| {
            const tri = mesh.indices[c.index_offset + t * 3 ..][0..3];
            var p: @Vector(3, f32) = @splat(0);
            var uv: @Vector(2, f32) = @splat(0);
            for (tri) |i| {
                p += mesh.vertices[i].position;
                uv += .{ mesh.vertices[i].u, mesh.vertices[i].v };
            }
            p /= @splat(3);
            uv /= @splat(3);
            const ring = @sqrt(p[0] * p[0] + p[2] * p[2]);
            const want: @Vector(2, f32) = .{ std.math.atan2(p[2], p[0]) / (2 * std.math.pi), std.math.atan2(p[1], ring - 4) / (2 * std.math.pi) };
            const d = uv - want;
            const wrapped = d - @round(d);
            worst = @max(worst, @sqrt(std.math.pow(f32, wrapped[0] * 2 * std.math.pi * ring, 2) + std.math.pow(f32, wrapped[1] * 2 * std.math.pi * 1.5, 2)));
        };
        try testing.expect(worst <= if (k == 0) 0.004 else 0.35 * threshold);
    }
}

test "planks with places of their own in an atlas keep them while they can be told apart" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const n = 32;
    const vertices = try gpa.alloc(baked.Vertex, n * n * 4);
    const indices = try gpa.alloc(u32, n * n * 6);
    const slot = struct {
        fn of(plank: usize) usize {
            return plank * 389 % (n * n);
        }
    }.of;
    for (0..n * n) |i| {
        for (0..4) |k| {
            const x: f32 = @floatFromInt(k & 1);
            const y: f32 = @floatFromInt(k >> 1);
            vertices[4 * i + k] = .{
                .position = .{ @as(f32, @floatFromInt(i % n)) + x, @as(f32, @floatFromInt(i / n)) + y, 0 },
                .normal = .{ 0, 0, 1 },
                .u = (@as(f32, @floatFromInt(slot(i) % n)) + 0.1 + 0.8 * x) / n,
                .v = (@as(f32, @floatFromInt(slot(i) / n)) + 0.1 + 0.8 * y) / n,
            };
        }
        for (indices[6 * i ..][0..6], [_]u32{ 0, 1, 2, 2, 1, 3 }) |*out, k| out.* = @intCast(4 * i + k);
    }
    const mesh = try baked.read((try bake(gpa, .{ .vertices = vertices, .indices = indices })).blob);
    try testing.expect(mesh.clusters[0].self_error > 1);
    for (mesh.clusters) |c| if (c.self_error < 1) for (0..c.triangleCount()) |t| {
        var sum: @Vector(4, f32) = @splat(0);
        for (mesh.indices[c.index_offset + t * 3 ..][0..3]) |i| {
            const v = mesh.vertices[i];
            sum += .{ v.position[0], v.position[1], v.u * n, v.v * n };
        }
        const at: [4]usize = @as(@Vector(4, usize), @intFromFloat(sum / @as(@Vector(4, f32), @splat(3))));
        try testing.expectEqual(slot(at[1] * n + at[0]), at[3] * n + at[2]);
    };
}

fn filteredShare(pixels: []const u8, w: u32, h: u32, lo: [2]f32, size: f32) f64 {
    var passing: usize = 0;
    for (0..256) |y| for (0..256) |x| {
        const u = lo[0] + size * (@as(f32, @floatFromInt(x)) + 0.5) / 256;
        const v = lo[1] + size * (@as(f32, @floatFromInt(y)) + 0.5) / 256;
        passing += @intFromBool(bilinearAlpha(pixels, w, h, u, v, 255) >= 128);
    };
    return @as(f64, @floatFromInt(passing)) / (256 * 256);
}

const test_square = [_]baked.Vertex{
    .{ .position = .{ 0, 0, 0 }, .normal = .{ 0, 0, 1 }, .u = 0, .v = 0 },
    .{ .position = .{ 1, 0, 0 }, .normal = .{ 0, 0, 1 }, .u = 1, .v = 0 },
    .{ .position = .{ 0, 1, 0 }, .normal = .{ 0, 0, 1 }, .u = 0, .v = 1 },
    .{ .position = .{ 1, 1, 0 }, .normal = .{ 0, 0, 1 }, .u = 1, .v = 1 },
};

const test_triangle = [_]baked.Vertex{ .{ .position = .{ 0, 0, 0 }, .normal = .{ 0, 0, 1 } }, .{ .position = .{ 1, 0, 0 }, .normal = .{ 0, 0, 1 } }, .{ .position = .{ 0, 1, 0 }, .normal = .{ 0, 0, 1 } } };

test "the texture size limit halves larger textures with the mip chain's own filter" {
    const gpa = testing.allocator;
    var pixels: [32 * 16 * 4]u8 = undefined;
    for (&pixels, 0..) |*p, i| p.* = @intCast(i * 37 % 256);
    var input: Input = .{ .vertices = &test_triangle, .indices = &.{ 0, 1, 2 }, .materials = &.{.{ .base_color_texture = 0 }}, .textures = &.{.{ .image = .{ .width = 32, .height = 16, .pixels = &pixels }, .srgb = true }} };
    const full = try bake(gpa, input);
    defer full.deinit(gpa);
    input.max_texture_size = 15;
    const small = try bake(gpa, input);
    defer small.deinit(gpa);
    const a = try baked.read(full.blob);
    const b = try baked.read(small.blob);
    try testing.expectEqual(baked.Format.bc7_srgb, b.textures[0].format);
    try testing.expectEqual([2]u32{ 8, 4 }, [2]u32{ b.textures[0].width, b.textures[0].height });
    try testing.expectEqualSlices(u8, a.texture_data[a.texture_data.len - b.texture_data.len ..], b.texture_data);
    input.max_texture_size = 3;
    const tiny = try bake(gpa, input);
    defer tiny.deinit(gpa);
    try testing.expectEqual(baked.Format.rgba8_srgb, (try baked.read(tiny.blob)).textures[0].format);
    input.max_texture_size = 0;
    try testing.expectError(error.InvalidMesh, bake(gpa, input));
    input.max_texture_size = 3;
    input.triangle_budget = 0;
    try testing.expectError(error.InvalidMesh, bake(gpa, input));
}

test "textures are stored by their use, and alpha-tested ones keep their coverage in every level" {
    const gpa = testing.allocator;
    const side = 64;
    var pixels: [side * side * 4]u8 = undefined;
    for (0..side * side) |i| {
        const dx = @as(i32, @intCast(i % side * 2)) - (side - 1);
        const dy = @as(i32, @intCast(i / side * 2)) - (side - 1);
        const t = @mod(dx * dx + dy * dy, 1200);
        pixels[i * 4 ..][0..4].* = .{ 90, 140, 40, @intCast(std.math.clamp(510 - @divTrunc(t * 255, 150), 0, 255)) };
    }
    const source_share = filteredShare(&pixels, side, side, .{ 0, 0 }, 1);
    const leaf: baked.Material = .{ .base_color_texture = 0, .normal_texture = 1, .metallic_roughness_texture = 2, .alpha_cutoff = 0.5, .two_sided = 1 };
    const result = try bake(gpa, .{
        .vertices = &test_square,
        .indices = &.{ 0, 1, 3, 0, 3, 2 },
        .materials = &.{leaf},
        .textures = &.{ .{ .image = .{ .width = side, .height = side, .pixels = &pixels }, .srgb = true }, .{ .image = .{ .width = side, .height = side, .pixels = &pixels }, .srgb = false }, .{ .image = .{ .width = side, .height = side, .pixels = &pixels }, .srgb = false } },
    });
    defer result.deinit(gpa);
    const mesh = try baked.read(result.blob);
    try testing.expectEqual([3]baked.Format{ .bc7_srgb, .bc5_unorm, .bc7_unorm }, [3]baked.Format{ mesh.textures[0].format, mesh.textures[1].format, mesh.textures[2].format });
    var decoded: [side * side * 4]u8 = undefined;
    for (0..3) |level| {
        const s = mesh.textures[0].levelSize(@intCast(level));
        baked.decodeLevel(.bc7_srgb, mesh.textureLevel(0, @intCast(level)), s[0], s[1], &decoded);
        const share = filteredShare(decoded[0 .. s[0] * s[1] * 4], s[0], s[1], .{ 0, 0 }, 1);
        if (@abs(share - source_share) > 0.02) {
            std.debug.print("level {d}: {d:.3} pass the alpha test, against {d:.3} in the source\n", .{ level, share, source_share });
            return error.TestUnexpectedResult;
        }
    }
    const p = result.texture_psnr;
    try testing.expect(p[0].colour > 40 and p[0].alpha.? > 40 and p[1].colour > 40 and p[1].alpha == null and p[2].colour > 40);
}

const LeavesAndTorus = struct { vertices: []baked.Vertex, indices: []u32, materials: []u32, leaf_triangles: usize };

fn leavesAndTorus(gpa: std.mem.Allocator, leaves: usize) !LeavesAndTorus {
    const rim = 24;
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    var indices: std.ArrayList(u32) = .empty;
    var materials: std.ArrayList(u32) = .empty;
    var rng: std.Random.DefaultPrng = .init(5);
    const random = rng.random();
    const V = @Vector(3, f32);
    for (0..leaves) |_| {
        const centre: V = .{ random.float(f32) * 4, random.float(f32) * 4, random.float(f32) * 4 };
        var n: V = .{ random.float(f32) - 0.5, random.float(f32) - 0.5, random.float(f32) - 0.5 };
        n /= @splat(length(n));
        const t0: V = if (@abs(n[1]) < 0.9) .{ 0, 1, 0 } else .{ 1, 0, 0 };
        var u: V = .{ n[1] * t0[2] - n[2] * t0[1], n[2] * t0[0] - n[0] * t0[2], n[0] * t0[1] - n[1] * t0[0] };
        u /= @splat(length(u));
        const w: V = .{ n[1] * u[2] - n[2] * u[1], n[2] * u[0] - n[0] * u[2], n[0] * u[1] - n[1] * u[0] };
        const first: u32 = @intCast(vertices.items.len);
        try vertices.append(gpa, .{ .position = centre, .normal = n, .u = 0.5, .v = 0.5 });
        for (0..rim) |k| {
            const a = @as(f32, @floatFromInt(k)) * 2 * std.math.pi / rim;
            const p = centre + u * @as(V, @splat(0.05 * @cos(a))) + w * @as(V, @splat(0.05 * @sin(a))) + n * @as(V, @splat(0.01));
            try vertices.append(gpa, .{ .position = p, .normal = n, .u = 0.5 + 0.5 * @cos(a), .v = 0.5 + 0.5 * @sin(a) });
        }
        for (0..rim) |k| try indices.appendSlice(gpa, &.{ first, first + 1 + @as(u32, @intCast(k)), first + 1 + @as(u32, @intCast((k + 1) % rim)) });
        try materials.appendNTimes(gpa, 0, rim);
    }
    const leaf_triangles = indices.items.len / 3;
    const ring = 96;
    const first: u32 = @intCast(vertices.items.len);
    for (0..ring) |i| for (0..ring / 2) |j| {
        const a = 2 * std.math.pi * @as(f32, @floatFromInt(i)) / ring;
        const b = 2 * std.math.pi * @as(f32, @floatFromInt(j)) / (ring / 2);
        const r = 0.5 + 0.05 * @sin(7 * a) * @cos(5 * b);
        try vertices.append(gpa, .{ .position = .{ 8 + (2 + r * @cos(b)) * @cos(a), r * @sin(b), (2 + r * @cos(b)) * @sin(a) }, .normal = .{ @cos(b) * @cos(a), @sin(b), @cos(b) * @sin(a) } });
    };
    for (0..ring) |i| for (0..ring / 2) |j| {
        const at = struct {
            fn f(x: usize, y: usize) u32 {
                return @intCast(x % ring * (ring / 2) + y % (ring / 2));
            }
        }.f;
        try indices.appendSlice(gpa, &.{ first + at(i, j), first + at(i, j + 1), first + at(i + 1, j + 1), first + at(i, j), first + at(i + 1, j + 1), first + at(i + 1, j) });
        try materials.appendNTimes(gpa, 1, 2);
    };
    return .{ .vertices = vertices.items, .indices = indices.items, .materials = materials.items, .leaf_triangles = leaf_triangles };
}

test "a triangle budget is taken from wood before leaves, and leaves keep their area" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const mesh_in = try leavesAndTorus(gpa, 1500);
    const vertices = mesh_in.vertices;
    const indices = mesh_in.indices;
    const leaf_triangles = mesh_in.leaf_triangles;
    const triangles = indices.len / 3;
    const joints = try gpa.alloc(baked.Joints, vertices.len);
    for (joints, 0..) |*j, i| j.* = .{ .twig = @intCast(i) };
    var input: Input = .{
        .vertices = vertices,
        .indices = indices,
        .triangle_materials = mesh_in.materials,
        .materials = &.{ .{ .two_sided = 1, .alpha_cutoff = 0.5 }, .{} },
        .joints = joints,
        .triangle_budget = triangles / 4,
    };
    const area_before = surfaceArea(vertices, indices[0 .. leaf_triangles * 3]);
    var kept: [2]f64 = undefined;
    for ([_]baked.Material{ .{ .two_sided = 1, .alpha_cutoff = 0.5 }, .{} }, &kept) |leaf, *k| {
        input.materials = &.{ leaf, .{} };
        const result = try bake(gpa, input);
        const mesh = try baked.read(result.blob);
        var finest: [2]usize = .{ 0, 0 };
        var finest_leaf_area: f64 = 0;
        for (mesh.clusters) |c| if (c.self_error == 0) {
            finest[c.material()] += c.triangleCount();
            if (c.material() == 0) finest_leaf_area += surfaceArea(mesh.vertices, mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3]);
        };
        try testing.expectEqual(result.triangles, finest[0] + finest[1]);
        try testing.expect(result.triangles <= triangles / 4);
        const leaves = if (dilates(leaf)) @min(leaf_triangles, triangles / 4 - triangles / 16) else leaf_triangles / 4;
        try testing.expect(finest[0] > leaves * 9 / 10 and finest[0] <= leaves);
        try testing.expect(finest[1] > (triangles / 4 - leaves) * 9 / 10);
        try testing.expectEqual(mesh.vertices.len, mesh.joints.len);
        if (!dilates(leaf)) for (mesh.vertices, mesh.joints) |v, j| try testing.expectEqual(vertices[j.twig].position, v.position);
        k.* = finest_leaf_area / area_before;
        if (dilates(leaf)) try testing.expectApproxEqAbs(result.budget.?.leaf_area.?, @as(f32, @floatCast(k.*)), 1e-4) else try testing.expect(result.budget.?.leaf_area == null);
    }
    try testing.expect(kept[0] > 0.95 and kept[0] < 1.05 and kept[1] < 0.9);
}

test "an alpha test that passes over a material's whole area is dropped; a real cut-out keeps it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var vertices: [8]baked.Vertex = undefined;
    for (&vertices, 0..) |*v, i| {
        const x: f32 = @floatFromInt(i % 2);
        const y: f32 = @floatFromInt(i / 2 % 2);
        v.* = .{ .position = .{ x, y, @floatFromInt(i / 4) }, .normal = .{ 0, 0, 1 }, .u = x, .v = y };
    }
    const indices = [_]u32{ 0, 1, 3, 0, 3, 2, 4, 5, 7, 4, 7, 6 };
    var solid: [4 * 4 * 4]u8 = undefined;
    var stripes: [8 * 8 * 4]u8 = undefined;
    for (0..16) |i| solid[i * 4 ..][0..4].* = .{ 90, 140, 40, 255 };
    for (0..64) |i| stripes[i * 4 ..][0..4].* = .{ 90, 140, 40, if (i % 2 == 0) 255 else 0 };
    var input: Input = .{
        .vertices = &vertices,
        .indices = &indices,
        .triangle_materials = &.{ 0, 0, 1, 1 },
        .materials = &.{ .{ .base_color_texture = 0, .alpha_cutoff = 0.5, .two_sided = 1 }, .{ .base_color_texture = 1, .alpha_cutoff = 0.5, .two_sided = 1 } },
        .textures = &.{ .{ .image = .{ .width = 4, .height = 4, .pixels = &solid }, .srgb = true }, .{ .image = .{ .width = 8, .height = 8, .pixels = &stripes }, .srgb = true } },
    };
    const result = try bake(gpa, input);
    const mesh = try baked.read(result.blob);
    try testing.expectEqual(@as(?f32, 1), result.alpha_shares[0]);
    try testing.expectApproxEqAbs(@as(f32, 0.5), result.alpha_shares[1].?, 0.02);
    try testing.expectEqual(@as(f32, -0.5), mesh.materials[0].alpha_cutoff);
    try testing.expectEqual(@as(u32, 1), mesh.materials[0].two_sided);
    try testing.expectEqual(@as(f32, 0.5), mesh.materials[1].alpha_cutoff);
    const as_opaque = input.materials[1..];
    input.materials = &.{ .{ .base_color_texture = 0, .two_sided = 1 }, as_opaque[0] };
    try testing.expect(!std.mem.eql(u8, (try bake(gpa, input)).blob, result.blob));
    input.materials = &.{ .{ .base_color_texture = 0, .alpha_cutoff = 0.5 }, as_opaque[0] };
    const one_sided = try bake(gpa, input);
    try testing.expectEqual(@as(?f32, 1), one_sided.alpha_shares[0]);
    input.materials = &.{ .{ .base_color_texture = 0 }, as_opaque[0] };
    try testing.expectEqualSlices(u8, (try bake(gpa, input)).blob, one_sided.blob);
}

fn foliageTestInput(gpa: std.mem.Allocator, foliage_error: f32) !Input {
    const m = try leavesAndTorus(gpa, 300);
    const pixels = try gpa.dupe(u8, &.{ 90, 140, 40, 255, 90, 140, 40, 0 });
    return .{
        .vertices = m.vertices,
        .indices = m.indices,
        .triangle_materials = m.materials,
        .materials = &.{ .{ .base_color_texture = 0, .two_sided = 1, .alpha_cutoff = 0.5 }, .{} },
        .textures = try gpa.dupe(Texture, &.{.{ .image = .{ .width = 2, .height = 1, .pixels = pixels }, .srgb = true }}),
        .foliage_error = foliage_error,
    };
}

test "foliage error 1 bakes the same bytes as before it existed" {
    if (builtin.cpu.arch != .aarch64) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const result = try bake(gpa, try foliageTestInput(gpa, 1));
    try testing.expectEqual(@as(u64, 0xd67542a5f7271da7), std.hash.Wyhash.hash(0, result.blob));
}

const ClusterRecord = struct {
    material: u32,
    spheres: [8]f32,
    errors: [2]f32,

    fn of(gpa: std.mem.Allocator, mesh: baked.Mesh) ![]ClusterRecord {
        const records = try gpa.alloc(ClusterRecord, mesh.clusters.len);
        for (records, mesh.clusters) |*r, c| r.* = .{ .material = c.material(), .spheres = c.self_sphere ++ c.parent_sphere, .errors = .{ c.self_error, c.parent_error } };
        std.mem.sort(ClusterRecord, records, {}, less);
        return records;
    }

    fn less(_: void, x: ClusterRecord, y: ClusterRecord) bool {
        if (x.material != y.material) return x.material < y.material;
        const spheres = std.mem.order(u8, std.mem.asBytes(&x.spheres), std.mem.asBytes(&y.spheres));
        return if (spheres != .eq) spheres == .lt else x.errors[0] < y.errors[0] or (x.errors[0] == y.errors[0] and x.errors[1] < y.errors[1]);
    }
};

test "foliage error scales exactly the foliage clusters' errors, and keeps the hierarchy whole" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const one = try baked.read((try bake(gpa, try foliageTestInput(gpa, 1))).blob);
    const coarser = try baked.read((try bake(gpa, try foliageTestInput(gpa, 1.5))).blob);
    var groups: std.AutoHashMapUnmanaged([5]u32, void) = .empty;
    for (coarser.clusters) |c| try groups.put(gpa, @bitCast(c.parent_sphere ++ [1]f32{c.parent_error}), {});
    for (coarser.clusters) |c| {
        try testing.expect(c.parent_error >= c.self_error);
        if (c.self_error > 0) try testing.expect(groups.contains(@bitCast(c.self_sphere ++ [1]f32{c.self_error})));
    }
    const a = try ClusterRecord.of(gpa, one);
    const b = try ClusterRecord.of(gpa, coarser);
    try testing.expectEqual(a.len, b.len);
    var foliage: usize = 0;
    for (a, b) |x, y| {
        try testing.expectEqual(x.material, y.material);
        try testing.expectEqual(x.spheres, y.spheres);
        const want: [2]f32 = if (x.material == 1) x.errors else .{ x.errors[0] / 1.5, if (x.errors[1] == std.math.floatMax(f32)) x.errors[1] else x.errors[1] / 1.5 };
        try testing.expectEqual(want, y.errors);
        foliage += @intFromBool(x.material == 0 and x.errors[0] > 0);
    }
    try testing.expect(foliage > 100);
    try testing.expectEqual(@as(f32, 1.5), coarser.materials[0].error_scale);
    try testing.expectEqual(@as(f32, 1), coarser.materials[1].error_scale);
}

test "needles keep to their own foliage error" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var input = try foliageTestInput(gpa, default_foliage_error);
    input.needles = &.{ true, false };
    try testing.expectEqualSlices(u8, (try bake(gpa, try foliageTestInput(gpa, needle_error))).blob, (try bake(gpa, input)).blob);
}

test "hair keeps its area, takes no foliage error, and is mostly no wider than its own" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var input = try foliageTestInput(gpa, 1);
    input.materials = &.{ .{ .two_sided = 1, .finish = .{ .hair = 1 } }, .{} };
    const one = try bake(gpa, input);
    input.foliage_error = 1.5;
    try testing.expectEqualSlices(u8, one.blob, (try bake(gpa, input)).blob);
    for (one.coverage) |c| if (c.material == 0) try testing.expectApproxEqAbs(1, c.share, 0.1);
    const mesh = try baked.read(one.blob);
    var all: f64 = 0;
    var wide: f64 = 0;
    for (mesh.clusters) |c| if (c.material() == 0 and c.self_error > 0) {
        try testing.expect(c.parent_error >= c.self_error);
        for (0..c.triangleCount()) |t| {
            var corners: [3]baked.Vertex = undefined;
            for (&corners, mesh.indices[c.index_offset + t * 3 ..][0..3]) |*to, i| to.* = mesh.vertices[i];
            const area = surfaceArea(&corners, &.{ 0, 1, 2 });
            all += area;
            if (strandWidth(&corners, &.{ 0, 1, 2 }) > hair_error * c.self_error * 1.0001) wide += area;
        }
    };
    try testing.expect(all > 0 and wide <= 0.25 * all);
    input.materials = &.{ .{ .two_sided = 1, .finish = .{ .hair = 0.5 } }, .{} };
    const painted = try baked.read((try bake(gpa, input)).blob);
    var left: [2]f64 = @splat(0);
    for ([_]baked.Mesh{ mesh, painted }, &left) |of, *sum| for (of.clusters) |c| if (c.material() == 0 and c.parent_error == std.math.floatMax(f32)) {
        for (0..c.triangleCount()) |t| {
            var corners: [3]baked.Vertex = undefined;
            for (&corners, of.indices[c.index_offset + t * 3 ..][0..3]) |*to, i| to.* = of.vertices[i];
            sum.* += surfaceArea(&corners, &.{ 0, 1, 2 });
        }
    };
    try testing.expect(left[1] < 0.3 * left[0]);
}

test "wood error scales exactly the other materials' clusters' errors" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const one = try baked.read((try bake(gpa, try foliageTestInput(gpa, 1))).blob);
    var input = try foliageTestInput(gpa, 1);
    input.wood_error = 2;
    const coarser = try baked.read((try bake(gpa, input)).blob);
    const a = try ClusterRecord.of(gpa, one);
    const b = try ClusterRecord.of(gpa, coarser);
    try testing.expectEqual(a.len, b.len);
    var wood: usize = 0;
    for (a, b) |x, y| {
        try testing.expectEqual(x.material, y.material);
        try testing.expectEqual(x.spheres, y.spheres);
        const want: [2]f32 = if (x.material == 0) x.errors else .{ x.errors[0] / 2, if (x.errors[1] == std.math.floatMax(f32)) x.errors[1] else x.errors[1] / 2 };
        try testing.expectEqual(want, y.errors);
        wood += @intFromBool(x.material == 1 and x.errors[0] > 0);
    }
    try testing.expect(wood > 10);
}

test "covered area by level: a flat square half cut out, and dilated leaves" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const n = 64;
    var vertices: [(n + 1) * (n + 1)]baked.Vertex = undefined;
    for (0..n + 1) |y| for (0..n + 1) |x| {
        const u = @as(f32, @floatFromInt(x)) / n;
        const v = @as(f32, @floatFromInt(y)) / n;
        vertices[y * (n + 1) + x] = .{ .position = .{ @floatFromInt(x), @floatFromInt(y), 0 }, .normal = .{ 0, 0, 1 }, .u = u, .v = v };
    };
    var indices: [n * n * 6]u32 = undefined;
    for (0..n) |y| for (0..n) |x| {
        const a: u32 = @intCast(y * (n + 1) + x);
        @memcpy(indices[(y * n + x) * 6 ..][0..6], &[_]u32{ a, a + 1, a + n + 2, a, a + n + 2, a + n + 1 });
    };
    const pixels = try gpa.dupe(u8, &.{ 90, 140, 40, 255, 90, 140, 40, 0 });
    const textures: []const Texture = &.{.{ .image = .{ .width = 2, .height = 1, .pixels = pixels }, .srgb = true }};
    const material: baked.Material = .{ .base_color_texture = 0, .alpha_cutoff = 0.5 };
    try testing.expectEqual([2]f64{ n * n, n * n / 2 }, keptArea(&vertices, &indices, material, textures));
    const square = try bake(gpa, .{ .vertices = &vertices, .indices = &indices, .materials = &.{material}, .textures = textures });
    try testing.expect(square.coverage.len >= 5);
    for (square.coverage) |c| try testing.expect(c.share > 0.95 and c.share < 1.1);
    const leaves = try leavesAndTorus(gpa, 300);
    const cloud = try bake(gpa, .{ .vertices = leaves.vertices, .indices = leaves.indices, .triangle_materials = leaves.materials, .materials = &.{ .{ .two_sided = 1, .alpha_cutoff = 0.5 }, .{} } });
    try testing.expectEqual(@as(f32, -0.5), (try baked.read(cloud.blob)).materials[0].alpha_cutoff);
    try testing.expect(cloud.coverage.len >= 6);
    for (cloud.coverage) |c| try testing.expect(c.material == 0 and c.share > 0.99);
    const thin = try bake(gpa, .{ .vertices = leaves.vertices, .indices = leaves.indices, .triangle_materials = leaves.materials, .materials = &.{ material, .{} }, .textures = textures });
    const c = thin.coverage;
    try testing.expect(c.len >= 6 and c[0].share > 0.95 and c[1].share < 0.85 and c[c.len - 1].share < 0.1);
}

fn cardAtlas(gpa: std.mem.Allocator, cards: usize) !Input {
    const side = 256;
    const pixels = try gpa.alloc(u8, side * side * 4);
    for (0..side) |y| for (0..side) |x| {
        const cx: f32 = @floatFromInt(x % 128);
        const cy: f32 = @floatFromInt(y % 128);
        const alpha: f32 = if (y >= 128) (if (x >= 128) 255 else 0) else if (x < 128)
            255 * std.math.clamp(2 - @abs(@mod(cx + 0.5 * cy, 16) - 8), 0, 1)
        else
            255 * std.math.clamp(50 - @sqrt((cx - 64) * (cx - 64) + (cy - 64) * (cy - 64)), 0, 1);
        pixels[(y * side + x) * 4 ..][0..4].* = .{ 60, 110, 40, @intFromFloat(@round(alpha)) };
    };
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    var indices: std.ArrayList(u32) = .empty;
    var rng: std.Random.DefaultPrng = .init(11);
    const random = rng.random();
    const V = @Vector(3, f32);
    for (0..cards) |k| {
        const centre: V = .{ random.float(f32) * 4, random.float(f32) * 4, random.float(f32) * 4 };
        var n: V = .{ random.float(f32) - 0.5, random.float(f32) - 0.5, random.float(f32) - 0.5 };
        n /= @splat(length(n));
        const t0: V = if (@abs(n[1]) < 0.9) .{ 0, 1, 0 } else .{ 1, 0, 0 };
        var a: V = .{ n[1] * t0[2] - n[2] * t0[1], n[2] * t0[0] - n[0] * t0[2], n[0] * t0[1] - n[1] * t0[0] };
        a /= @splat(length(a));
        const b: V = .{ n[1] * a[2] - n[2] * a[1], n[2] * a[0] - n[0] * a[2], n[0] * a[1] - n[1] * a[0] };
        const cell: f32 = if (k % 10 == 9) 0.5 else 0;
        const first: u32 = @intCast(vertices.items.len);
        for ([_][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |q| {
            const p = centre + a * @as(V, @splat(0.3 * (q[0] - 0.5))) + b * @as(V, @splat(0.3 * (q[1] - 0.5)));
            try vertices.append(gpa, .{ .position = p, .normal = n, .u = cell + 0.5 * q[0], .v = 0.5 * q[1] });
        }
        try indices.appendSlice(gpa, &.{ first, first + 1, first + 3, first, first + 3, first + 2 });
    }
    return .{
        .vertices = vertices.items,
        .indices = indices.items,
        .materials = try gpa.dupe(baked.Material, &.{.{ .base_color_texture = 0, .alpha_cutoff = 0.5, .two_sided = 1 }}),
        .textures = try gpa.dupe(Texture, &.{.{ .image = .{ .width = side, .height = side, .pixels = pixels }, .srgb = true }}),
    };
}

test "leaves become fewer where they stand, small ones and long ones too, and bristle no more than a pixel" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const input = try cardAtlas(gpa, 4000);
    for ([_]f32{ 1, 0.15 }) |slim| {
        const vertices = try gpa.dupe(baked.Vertex, input.vertices);
        for (0..vertices.len / 4) |card| {
            const V = @Vector(3, f32);
            const four = vertices[card * 4 ..][0..4];
            const middle = (@as(V, four[0].position) + @as(V, four[3].position)) * @as(V, @splat(0.5));
            const narrow = 1 - 0.25 * middle[1];
            for (four, input.vertices[card * 4 ..][0..4], 0..) |*v, was, i| {
                const across = (@as(V, was.position) - @as(V, input.vertices[card * 4 + (i ^ 1)].position)) * @as(V, @splat(0.5));
                const from = @as(V, was.position) - middle - across * @as(V, @splat(1 - slim));
                v.position = V{ (middle[0] - 2) * narrow, middle[1], (middle[2] - 2) * narrow } + from * @as(V, @splat(1 - 0.2 * middle[1]));
                v.u = if (i % 2 == 1) 0.5 else 0;
            }
        }
        var leaves = input;
        leaves.vertices = vertices;
        const mesh = try baked.read((try bake(gpa, leaves)).blob);
        var first: f64 = 0;
        var reach: [23]f32 = @splat(0);
        for ([_]f32{ 0, 0.1, 0.14, 0.2 }) |e| {
            var upper: f64 = 0;
            var drawn: usize = 0;
            var past: f32 = 0;
            for (mesh.clusters) |c| if (c.self_error <= e and c.parent_error > e) {
                drawn += c.triangleCount();
                for (0..c.triangleCount()) |t| {
                    const tri = mesh.indices[c.index_offset + t * 3 ..][0..3];
                    if (mesh.vertices[tri[0]].position[1] > 2) upper += surfaceArea(mesh.vertices, tri);
                    for (tri) |v| {
                        const p = mesh.vertices[v].position;
                        const out = @max(@abs(p[0]), @abs(p[2]));
                        const band: usize = @intFromFloat(std.math.clamp(p[1] * 5 + 1, 1, 21));
                        if (e == 0) reach[band] = @max(reach[band], out) else past = @max(past, out - @max(reach[band - 1], reach[band], reach[band + 1]));
                    }
                }
            };
            if (e == 0) first = upper;
            try testing.expect(e == 0 or drawn < 8000);
            try testing.expectApproxEqRel(first, upper, 0.06);
            try testing.expect(past <= e);
        }
    }
}

test "a leaf that nothing cuts out becomes one triangle of its area before any goes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const cards = 1000;
    var input = try cardAtlas(gpa, cards);
    for ([_]bool{ true, false }) |whole| {
        if (!whole) input = try cardAtlas(gpa, cards) else for (0..input.textures[0].image.pixels.len / 4) |i| {
            @constCast(input.textures[0].image.pixels)[i * 4 + 3] = 255;
        }
        const mesh = try baked.read((try bake(gpa, input)).blob);
        const e = 0.11 / default_foliage_error;
        var drawn: usize = 0;
        var area: f64 = 0;
        for (mesh.clusters) |c| if (c.self_error <= e and c.parent_error > e) {
            drawn += c.triangleCount();
            area += surfaceArea(mesh.vertices, mesh.indices[c.index_offset..][0 .. c.triangleCount() * 3]);
        };
        try testing.expectEqual(@as(usize, if (whole) cards else 2 * cards), drawn);
        try testing.expectApproxEqRel(cards * 0.09, area, 0.01);
    }
}

test "a mesh of many places has a last part that is all of it in one piece" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var input = try cardAtlas(gpa, 600);
    input.parts = &.{.{ .triangles = input.indices.len / 3 }};
    var places: [stand_in_places]baked.Place = undefined;
    for (&places, 0..) |*p, i| p.* = .{ .position = .{ @floatFromInt(i % 8 * 5), @floatFromInt(i / 8 * 5), 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 }, .part = 0 };
    input.places = places[1..];
    try testing.expectEqual(null, (try baked.read((try bake(gpa, input)).blob)).standIn());
    input.places = &places;
    const mesh = try baked.read((try bake(gpa, input)).blob);
    try testing.expectEqual(1, mesh.standIn());
    var areas: [2]f64 = .{ 0, 0 };
    var triangles: usize = 0;
    for (&areas, 0..) |*area, k| {
        const part = mesh.part(k);
        for (part.clusters) |c| if (c.self_error == 0) for (0..c.triangleCount()) |t| {
            area.* += surfaceArea(part.vertices, part.indices[c.index_offset + t * 3 ..][0..3]);
            triangles += k;
        };
    }
    try testing.expect(triangles <= stand_in_triangles);
    try testing.expectApproxEqRel(stand_in_places * areas[0], areas[1], 0.15);
}

test "a card atlas keeps the area its alpha test passes over in every mip level, as compressed and filtered" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const input = try cardAtlas(gpa, 2000);
    const mesh = try baked.read((try bake(gpa, input)).blob);
    const t = mesh.textures[0];
    const source = input.textures[0].image;
    const want = 0.9 * filteredShare(source.pixels, source.width, source.height, .{ 0, 0 }, 0.5) + 0.1 * filteredShare(source.pixels, source.width, source.height, .{ 0.5, 0 }, 0.5);
    for (0..t.mip_count - 5) |level| {
        const s = t.levelSize(@intCast(level));
        const decoded = try gpa.alloc(u8, s[0] * s[1] * 4);
        baked.decodeLevel(t.format, mesh.textureLevel(0, @intCast(level)), s[0], s[1], decoded);
        const share = (0.9 * filteredShare(decoded, s[0], s[1], .{ 0, 0 }, 0.5) + 0.1 * filteredShare(decoded, s[0], s[1], .{ 0.5, 0 }, 0.5)) / want;
        if (@abs(share - 1) > 0.1) {
            std.debug.print("mip {d}: the alpha test passes over {d:.3} of the area it does in the source\n", .{ level, share });
            return error.TestUnexpectedResult;
        }
    }
}

test "alpha-tested cards keep the area they cover at every level of their hierarchy" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const result = try bake(gpa, try cardAtlas(gpa, 2000));
    try testing.expect(result.coverage.len >= 5);
    for (result.coverage) |c| {
        if (@abs(c.share - 1) > 0.1) {
            std.debug.print("level {d}: the cards cover {d:.3} of the area full detail does\n", .{ c.level, c.share });
            return error.TestUnexpectedResult;
        }
    }
}
