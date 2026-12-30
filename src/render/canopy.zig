const std = @import("std");
const gpu = @import("../gpu.zig");
const Shading = @import("shading.zig").Shading;
const math = @import("../math/math.zig");
const format = @import("world_format");
const shared = @import("shared.zig");
const terrain = @import("terrain.zig");
const lod = @import("lod.zig");
const baked = @import("baked");

const grid = terrain.grid;
const skyline_from = 2 * terrain.first_range;

pub const Canopy = struct {
    shape: gpu.Texture,
    look: gpu.Texture,
    horizons: gpu.Texture,
    sampler: gpu.Sampler,
    patches: std.ArrayList(terrain.Patch),
    dropped: u32 = 0,
    patch_buffer: gpu.Buffer,
    uniform: terrain.Uniform,
    uniform_buffer: gpu.Buffer,
    ranges: [terrain.max_levels]f32 = @splat(0),
    tops: []f32,
    args: gpu.Buffer,
    indices: gpu.Buffer,
    pipeline: Shading,
    weather_pipeline: Shading,
    group: gpu.BindGroup,
    id_pipeline: gpu.RenderPipeline,
    id_group: gpu.BindGroup,

    pub const bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .texture, .texture, .sampler, .texture };
    pub const id_bindings = 6;

    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, t: *const terrain.Terrain, view_buffer: gpu.Buffer, shape: []const u8, look: []const u8, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !Canopy {
        const texels = t.selection.uniform.map_texels;
        if (shape.len != @as(usize, 16) * texels * texels or look.len != @as(usize, 4) * texels * texels) return error.CanopyMapSize;
        const tops = try cellTops(allocator, &t.selection, shape);
        errdefer allocator.free(tops);
        const field = try horizonsAtGround(allocator, t.selection.ground, shape, texels, t.selection.uniform.map_spacing);
        defer allocator.free(field);
        const horizons = try d.createTexture(.{ .width = texels, .height = texels, .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
        d.writeTexture(horizons, 0, 0, field);
        var c: Canopy = .{
            .horizons = horizons,
            .uniform = t.selection.uniform,
            .uniform_buffer = try d.createBuffer(.{ .size = @sizeOf(terrain.Uniform), .usage = .{ .uniform = true, .copy_dst = true } }),
            .tops = tops,
            .shape = try mipTexture(d, allocator, shape, 2 * texels, .rgba8_unorm, true),
            .look = try mipTexture(d, allocator, look, texels, .rgba8_unorm_srgb, false),
            .sampler = try d.createSampler(.{ .address_mode = .clamp_to_edge }),
            .patches = try .initCapacity(allocator, terrain.max_patches),
            .patch_buffer = try d.createBuffer(.{ .size = terrain.max_patches * @sizeOf(terrain.Patch), .usage = .{ .storage = true, .copy_dst = true } }),
            .args = try d.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .indirect = true, .copy_dst = true } }),
            .indices = undefined,
            .pipeline = undefined,
            .weather_pipeline = undefined,
            .group = undefined,
            .id_pipeline = undefined,
            .id_group = undefined,
        };
        errdefer c.patches.deinit(allocator);
        const indices = try allocator.alloc(u32, grid * grid * 6);
        defer allocator.free(indices);
        for (0..grid) |k| for (0..grid) |i| {
            const a: u32 = @intCast(k * (grid + 1) + i);
            const south = a + grid + 1;
            indices[(k * grid + i) * 6 ..][0..6].* = .{ a, south, south + 1, a, south + 1, a + 1 };
        };
        c.indices = try d.createBuffer(.{ .size = indices.len * 4, .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(c.indices, 0, std.mem.sliceAsBytes(indices));
        const module = try d.createShaderModule(@embedFile("shaders/canopy"));
        const shading: gpu.RenderPipelineDesc = .{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .back,
            .blend = .over,
            .bindings = &(bindings ++ sky),
        };
        c.pipeline = try .init(d, shading, "canopy");
        c.weather_pipeline = try .init(d, shading, "canopy_weather");
        c.id_pipeline = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_id",
            .color_format = .r32_uint,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .back,
            .bindings = bindings[0..id_bindings],
        });
        const own = [bindings.len]gpu.Resource{ .{ .buffer = view_buffer }, .{ .buffer = c.uniform_buffer }, .{ .buffer = c.patch_buffer }, .{ .texture = t.heights }, .{ .texture = c.shape }, .{ .sampler = c.sampler }, .{ .texture = c.look } };
        c.group = try d.createBindGroup(c.pipeline.light, &(own ++ sky_resources));
        c.id_group = try d.createBindGroup(c.id_pipeline, own[0..id_bindings]);
        return c;
    }

    pub fn deinit(c: *Canopy, allocator: std.mem.Allocator) void {
        c.patches.deinit(allocator);
        allocator.free(c.tops);
    }

    pub fn prepare(c: *Canopy, d: *gpu.Device, sel: *const terrain.Selection, v: lod.View, handover: f32) void {
        const scale = v.proj_px / terrain.reference_proj_px;
        var previous: f32 = 0;
        for (0..terrain.max_levels) |l| {
            if (l + 1 >= sel.levels) {
                c.ranges[l] = std.math.inf(f32);
                c.uniform.morph[l] = .{ 1e30, 0, 0, 0 };
                continue;
            }
            const plain = terrain.first_range * scale * @as(f32, @floatFromInt(@as(u32, 1) << @intCast(l)));
            const range = if (plain > skyline_from * scale) 2 * plain else plain;
            const start = range - (range - previous) * terrain.morph_share;
            c.ranges[l] = range;
            c.uniform.morph[l] = .{ start, 1 / (range - start), 0, 0 };
            previous = range;
        }
        c.patches.clearRetainingCapacity();
        c.dropped = 0;
        _ = c.node(sel, v, handover, 0, 0, sel.levels - 1);
        d.writeBuffer(c.uniform_buffer, 0, std.mem.asBytes(&c.uniform));
        if (c.patches.items.len > 0) d.writeBuffer(c.patch_buffer, 0, std.mem.sliceAsBytes(c.patches.items));
        d.writeBuffer(c.args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = grid * grid * 6, .instance_count = @intCast(c.patches.items.len) }));
    }

    fn node(c: *Canopy, sel: *const terrain.Selection, v: lod.View, handover: f32, cx: u32, cz: u32, level: u32) bool {
        const b = c.box(sel, level + 1, cx, cz) orelse return true;
        if (b[0][0] >= sel.end or b[0][2] >= sel.end) return true;
        if (!terrain.boxInSphere(b, v.eye, c.ranges[level])) return false;
        if (!terrain.boxInFrustum(b, v.planes) or within(b, v.eye, handover)) return true;
        const finest = level == 0 or !terrain.boxInSphere(b, v.eye, c.ranges[level - 1]);
        for (0..4) |q| {
            const qx = 2 * cx + @as(u32, @intCast(q % 2));
            const qz = 2 * cz + @as(u32, @intCast(q / 2));
            if (!finest and c.node(sel, v, handover, qx, qz, level - 1)) continue;
            const p = c.box(sel, level, qx, qz) orelse continue;
            if (p[0][0] >= sel.end or p[0][2] >= sel.end or !terrain.boxInFrustum(p, v.planes) or within(p, v.eye, handover)) continue;
            if (c.patches.items.len == terrain.max_patches) {
                c.dropped += 1;
                continue;
            }
            c.patches.appendAssumeCapacity(.{ .origin = .{ p[0][0], p[0][2] }, .size = p[1][0] - p[0][0], .level = level });
        }
        return true;
    }

    fn box(c: *const Canopy, sel: *const terrain.Selection, level: usize, cx: u32, cz: u32) ?[2]math.Vec3 {
        const at = sel.starts[level] + cz * sel.cells[level] + cx;
        if (c.tops[at] == 0) return null;
        const side = sel.root / @as(f32, @floatFromInt(sel.cells[level]));
        const b = sel.bounds[at];
        const x = sel.ground.origin + @as(f32, @floatFromInt(cx)) * side;
        const z = sel.ground.origin + @as(f32, @floatFromInt(cz)) * side;
        return .{ .{ x, b[0], z }, .{ x + side, b[1] + c.tops[at], z + side } };
    }

    pub fn draw(c: *const Canopy, pass: *gpu.RenderPass, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.setIndexBuffer(c.indices);
        pass.drawIndexedIndirect(c.args, 0);
    }

    pub fn triangles(c: *const Canopy) u32 {
        return @intCast(c.patches.items.len * grid * grid * 2);
    }
};

pub const Leaves = struct {
    sum: [3]f64 = @splat(0),
    weight: f64 = 0,

    pub fn add(l: *Leaves, mesh: baked.Mesh, count: u32) void {
        if (mesh.voxel_levels.len == 0) return;
        const finest = mesh.voxel_levels[0];
        const end = if (mesh.voxel_levels.len > 1) mesh.voxel_levels[1].first_voxel else mesh.voxels.len;
        for (mesh.voxels[finest.first_voxel..end]) |v| {
            const m = v.moment_diagonal;
            const trace = @as(u32, m[0]) + m[1] + m[2];
            if (trace < 192) continue;
            const w = @as(f64, @floatFromInt(v.coverage[1])) * finest.voxel_size * finest.voxel_size * @as(f64, @floatFromInt(count));
            for (&l.sum, [3]u32{ m[1], trace, v.roughness }) |*s, x| s.* += w * @as(f64, @floatFromInt(x));
            l.weight += w;
        }
    }

    pub fn mean(l: Leaves) u32 {
        if (l.weight == 0) return 85 | 255 << 8 | 255 << 16;
        var out: u32 = 0;
        for (l.sum, 0..) |s, i| out |= @as(u32, @intFromFloat(@min(255, @round(s / l.weight)))) << @intCast(8 * i);
        return out;
    }
};

test "the mean leaf weighs kinds by number and size, and leaves out wood" {
    const leaf: baked.Voxel = .{ .albedo = @splat(0), .coverage = @splat(255), .moment_diagonal = .{ 50, 100, 90 }, .moment_off_diagonal = @splat(0), .mean_normal = @splat(0), .roughness = 200 };
    var flat = leaf;
    flat.moment_diagonal = .{ 20, 200, 20 };
    flat.roughness = 100;
    var wood = leaf;
    wood.moment_diagonal = .{ 60, 8, 60 };
    var mesh: baked.Mesh = undefined;
    var level = [_]baked.VoxelLevel{.{ .origin = @splat(0), .voxel_size = 1, .dims = @splat(1), .first_brick = 0, .first_voxel = 0 }};
    mesh.voxel_levels = &level;
    mesh.voxels = &.{ leaf, wood };
    var l: Leaves = .{};
    try std.testing.expectEqual(85 | 255 << 8 | 255 << 16, l.mean());
    l.add(mesh, 4);
    level[0].voxel_size = 2;
    mesh.voxels = &.{flat};
    l.add(mesh, 3);
    try std.testing.expectEqual(175 | 240 << 8 | 125 << 16, l.mean());
}

fn within(b: [2]math.Vec3, p: math.Vec3, radius: f32) bool {
    const far = @max(@abs(b[0] - p), @abs(b[1] - p));
    return math.dot(far, far) < radius * radius;
}

fn cellTops(allocator: std.mem.Allocator, sel: *const terrain.Selection, shape: []const u8) ![]f32 {
    var total: usize = 0;
    for (0..sel.levels + 1) |j| total += @as(usize, sel.cells[j]) * sel.cells[j];
    const tops = try allocator.alloc(f32, total);
    errdefer allocator.free(tops);
    @memset(tops, 0);
    const n0 = sel.cells[0];
    const own = try allocator.alloc(f32, @as(usize, n0) * n0);
    defer allocator.free(own);
    @memset(own, 0);
    const side = sel.root / @as(f32, @floatFromInt(n0));
    const texels = 2 * sel.uniform.map_texels;
    const h = sel.uniform.map_spacing / 2;
    for (0..texels) |k| for (0..texels) |i| {
        const t = shape[(k * texels + i) * 4 ..][0..4];
        if (t[1] == 0) continue;
        const cx: usize = @intFromFloat(@as(f32, @floatFromInt(i)) * h / side);
        const cz: usize = @intFromFloat(@as(f32, @floatFromInt(k)) * h / side);
        if (cx >= n0 or cz >= n0) continue;
        const at = cz * n0 + cx;
        own[at] = @max(own[at], @as(f32, @floatFromInt(t[0])) * format.canopy_height_unit);
    };
    for (0..n0) |cz| for (0..n0) |cx| {
        var m: f32 = 0;
        for (cz -| 1..@min(n0, cz + 2)) |z| for (cx -| 1..@min(n0, cx + 2)) |x| {
            m = @max(m, own[z * n0 + x]);
        };
        tops[cz * n0 + cx] = m;
    };
    for (1..sel.levels + 1) |j| {
        const n = sel.cells[j];
        for (0..n) |cz| for (0..n) |cx| {
            var m: f32 = 0;
            for (0..4) |q| m = @max(m, tops[sel.starts[j - 1] + (2 * cz + q / 2) * 2 * n + 2 * cx + q % 2]);
            tops[sel.starts[j] + cz * n + cx] = m;
        };
    }
    return tops;
}

pub fn mipTexture(d: *gpu.Device, allocator: std.mem.Allocator, texels: []const u8, side: u32, texture_format: gpu.TextureFormat, shape: bool) !gpu.Texture {
    const levels = std.math.log2_int(u32, side) + 1;
    const texture = try d.createTexture(.{ .width = side, .height = side, .mip_levels = levels, .format = texture_format, .usage = .{ .sampled = true, .copy_dst = true } });
    const work = try allocator.dupe(u8, texels);
    defer allocator.free(work);
    const t = std.mem.bytesAsSlice([4]u8, work);
    var s: usize = side;
    for (0..levels) |level| {
        d.writeTexture(texture, @intCast(level), 0, work[0 .. s * s * 4]);
        const half = @max(1, s / 2);
        for (0..half) |y| for (0..half) |x| {
            var sum: [4]u32 = @splat(0);
            var top: u8 = 0;
            for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
                const src = t[@min(2 * y + dy, s - 1) * s + @min(2 * x + dx, s - 1)];
                inline for (0..4) |ch| sum[ch] += src[ch];
                top = @max(top, src[0]);
            };
            const out = &t[y * half + x];
            inline for (0..4) |ch| out[ch] = @intCast((sum[ch] + 2) / 4);
            if (shape) out[0] = top;
        };
        s = half;
    }
    return texture;
}

test "the cells' crown tops reach one cell past the crowns and up the quadtree" {
    const testing = std.testing;
    var sel: terrain.Selection = .{
        .ground = undefined,
        .levels = 2,
        .root = 128,
        .end = 128,
        .bounds = &.{},
        .cells = undefined,
        .starts = undefined,
        .uniform = undefined,
        .patches = .empty,
    };
    sel.cells[0..3].* = .{ 4, 2, 1 };
    sel.starts[0..3].* = .{ 0, 16, 20 };
    sel.uniform.map_spacing = 2;
    sel.uniform.map_texels = 64;
    var shape: [128 * 128 * 4]u8 = @splat(0);
    shape[(40 * 128 + 5) * 4 ..][0..2].* = .{ 40, 255 };
    const tops = try cellTops(testing.allocator, &sel, &shape);
    defer testing.allocator.free(tops);
    for (0..4) |cz| for (0..4) |cx| {
        try testing.expectEqual(@as(f32, if (cx <= 1 and cz <= 2) 10 else 0), tops[cz * 4 + cx]);
    };
    try testing.expectEqualSlices(f32, &.{ 10, 0, 10, 0, 10 }, tops[16..21]);
}

fn horizonsAtGround(a: std.mem.Allocator, ground: format.Ground, shape: []const u8, n: usize, spacing: f32) ![]u8 {
    const points = try a.alloc(struct { y: f32, crown: f32, cover: f32 }, n * n);
    defer a.free(points);
    const field = try a.alloc(u8, n * n * 4);
    for (points, 0..) |*p, i| {
        const x = i % n;
        const z = i / n;
        const t = 8 * (2 * z * n + x);
        const height = @max(shape[t], shape[t + 4], shape[t + 8 * n], shape[t + 8 * n + 4]);
        p.* = .{
            .y = ground.height(ground.origin + spacing * @as(f32, @floatFromInt(x)), ground.origin + spacing * @as(f32, @floatFromInt(z))),
            .crown = @as(f32, @floatFromInt(height)) * format.canopy_height_unit,
            .cover = @as(f32, @floatFromInt(format.canopyCover(shape, n, i))) / 255,
        };
    }
    for (points, 0..) |p, i| {
        const x = i % n;
        const z = i / n;
        for ([_]usize{ n - x - 1, x, n - z - 1, z }, 0..) |extent, dir| {
            var blocked = p.cover * 0.55;
            for ([_]usize{ 1, 2, 4, 8, 16 }) |k| {
                if (k > extent) break;
                const step = if (dir < 2) k else k * n;
                const q = points[if (dir % 2 == 0) i + step else i - step];
                const d = @as(f32, @floatFromInt(k)) * spacing;
                const rise = q.y - p.y - 0.5;
                const rock = @max(rise, 0);
                const top = @max(rise + q.crown, 0);
                blocked = @max(blocked, rock / @sqrt(rock * rock + d * d), q.cover * top / @sqrt(top * top + d * d));
            }
            field[i * 4 + dir] = @intFromFloat(@round(255 * @min(1, blocked)));
        }
    }
    return field;
}

test "a ridge blocks sky on its own side only" {
    const a = std.testing.allocator;
    const g = try format.Ground.fromSamples(a, &.{ 0, 0, 4, 0, 0, 4, 0, 0, 4 }, 3, 1, 0, 1, 0);
    defer g.deinit(a);
    const field = try horizonsAtGround(a, g, &@as([144]u8, @splat(0)), 3, 1);
    defer a.free(field);
    try std.testing.expect(field[16] > 220);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0 }, field[17..20]);
}
