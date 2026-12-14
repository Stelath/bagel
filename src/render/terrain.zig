//! A baked world's terrain: a quadtree of square patches of one grid, chosen on the CPU every frame by distance
//! from the camera over a min/max height pyramid and culled to the frustum, then drawn as one instanced draw with
//! no vertex buffer (Strugar 2009, "Continuous Distance-Dependent Level of Detail for Rendering Heightmaps"; the
//! terrain trial in docs/plan.md). The vertex shader places every grid vertex on the world's height field and
//! morphs it into the next level's grid over the last third of each level's range (shaders/heightfield.slang);
//! `vertex` and `surface` here are the same arithmetic on the CPU, for checks. Drawn in the visibility pass, where
//! its depth hides what stands behind hills, and again in the forward pass, lit like everything else, over the
//! pixels it won (shaders/terrain.slang).

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const lod = @import("lod.zig");
const shared = @import("shared.zig");

/// Quads per patch side.
pub const grid = 32;
/// A patch of level 0 has quads of this many metres, the height map's spacing in the generated worlds; each
/// level doubles it.
pub const first_quad = 2;
/// Level 0's range in metres on a surface `reference_proj_px` tall in pixels (1080 at 60 degrees); every level's
/// is twice the one before. Ranges scale with the projection, so the error in pixels is the same at any size.
pub const first_range = 900;
pub const reference_proj_px: f32 = 1080.0 / (2.0 * @tan(std.math.pi / 6.0));
/// Of each level's range, the last share, over which its vertices morph into the next level's grid.
pub const morph_share = 1.0 / 3.0;
pub const max_levels = 8;
/// Patches drawn at most in a frame; more are dropped and counted in `dropped`.
pub const max_patches = 8192;

/// Mirrors `Terrain` in shaders/heightfield.slang.
pub const Uniform = extern struct {
    /// Level L: x where morphing starts, y 1 / (where it ends - x), 0 for a level that never morphs.
    morph: [max_levels][4]f32,
    origin: f32,
    spacing: f32,
    scale: f32,
    offset: f32,
    samples: u32,
    grid: u32,
    map_spacing: f32,
    map_texels: u32,
    low: f32,
    high: f32,
    _pad: [2]u32 = @splat(0),
};

/// Mirrors `Patch` in shaders/heightfield.slang.
pub const Patch = extern struct {
    /// World x and z of grid vertex (0, 0).
    origin: [2]f32,
    size: f32,
    level: u32,
};

/// The CPU half: the quadtree over the height field, and the patches chosen for a view.
pub const Selection = struct {
    /// The World's, borrowed.
    ground: format.Ground,
    levels: u32,
    /// The root patch's side in metres; the quadtree covers the square from the world's origin this wide.
    root: f32,
    /// The world's far edge on x and z; patches past it are not drawn.
    end: f32,
    /// This frame's ranges, from the projection.
    ranges: [max_levels]f32 = @splat(0),
    /// Min and max ground height over each cell, cell level j being the patches of level j: `cells[j]` a side,
    /// row by row, starting at `starts[j]`. Level `levels` is one cell, the whole quadtree.
    bounds: [][2]f32,
    cells: [max_levels + 1]u32,
    starts: [max_levels + 1]usize,
    uniform: Uniform,
    /// This frame's patches, and how many did not fit in `max_patches`.
    patches: std.ArrayList(Patch),
    dropped: u32 = 0,

    pub fn init(allocator: std.mem.Allocator, index: format.Index, ground: format.Ground) !Selection {
        const levels = std.math.log2_int_ceil(u32, @intFromFloat(@ceil(index.size / (2 * grid * first_quad)))) + 1;
        if (levels > max_levels) return error.WorldTooLargeForTerrain;
        var t: Selection = .{
            .ground = ground,
            .levels = levels,
            .root = 2 * grid * first_quad * @as(f32, @floatFromInt(@as(u32, 1) << @intCast(levels - 1))),
            .end = ground.origin + index.size,
            .bounds = &.{},
            .cells = undefined,
            .starts = undefined,
            .uniform = .{
                .morph = undefined,
                .origin = ground.origin,
                .spacing = ground.spacing,
                .scale = index.scale,
                .offset = index.offset,
                .samples = @intCast(ground.n),
                .grid = grid,
                .map_spacing = index.map_spacing,
                .map_texels = index.texels,
                .low = index.low,
                .high = index.high,
            },
            .patches = try .initCapacity(allocator, max_patches),
        };
        errdefer t.patches.deinit(allocator);
        try t.buildBounds(allocator);
        return t;
    }

    pub fn deinit(t: *Selection, allocator: std.mem.Allocator) void {
        t.patches.deinit(allocator);
        allocator.free(t.bounds);
    }

    /// The min/max pyramid: level 0 from the samples each cell touches, every other from its four children.
    fn buildBounds(t: *Selection, allocator: std.mem.Allocator) !void {
        var total: usize = 0;
        for (0..t.levels + 1) |j| {
            t.cells[j] = @as(u32, 1) << @intCast(t.levels - j);
            t.starts[j] = total;
            total += @as(usize, t.cells[j]) * t.cells[j];
        }
        t.bounds = try allocator.alloc([2]f32, total);
        const g = t.ground;
        const last = g.n - 1;
        const side = t.cellSide(0);
        for (0..t.cells[0]) |cz| for (0..t.cells[0]) |cx| {
            const x0 = @as(f32, @floatFromInt(cx)) * side;
            const z0 = @as(f32, @floatFromInt(cz)) * side;
            // Every sample whose bilinear cells meet this one, clamped as the heights are.
            const x_first = @min(last, @as(usize, @intFromFloat(@floor(x0 / g.spacing))));
            const x_last = @min(last, @as(usize, @intFromFloat(@ceil((x0 + side) / g.spacing))));
            const z_first = @min(last, @as(usize, @intFromFloat(@floor(z0 / g.spacing))));
            const z_last = @min(last, @as(usize, @intFromFloat(@ceil((z0 + side) / g.spacing))));
            var b: [2]f32 = .{ std.math.inf(f32), -std.math.inf(f32) };
            for (z_first..z_last + 1) |k| for (g.h[k * g.n + x_first ..][0 .. x_last - x_first + 1]) |h| {
                b = .{ @min(b[0], h), @max(b[1], h) };
            };
            t.bounds[cz * t.cells[0] + cx] = b;
        };
        for (1..t.levels + 1) |j| {
            const c = t.cells[j];
            for (0..c) |cz| for (0..c) |cx| {
                var b: [2]f32 = .{ std.math.inf(f32), -std.math.inf(f32) };
                for (0..4) |q| {
                    const child = t.bounds[t.starts[j - 1] + (2 * cz + q / 2) * 2 * c + 2 * cx + q % 2];
                    b = .{ @min(b[0], child[0]), @max(b[1], child[1]) };
                }
                t.bounds[t.starts[j] + cz * c + cx] = b;
            };
        }
    }

    fn cellSide(t: *const Selection, level: usize) f32 {
        return t.root / @as(f32, @floatFromInt(t.cells[level]));
    }

    /// The box of cell (cx, cz) of cell level `level`: min and max corners.
    fn box(t: *const Selection, level: usize, cx: u32, cz: u32) [2]math.Vec3 {
        const side = t.cellSide(level);
        const b = t.bounds[t.starts[level] + cz * t.cells[level] + cx];
        const x = t.ground.origin + @as(f32, @floatFromInt(cx)) * side;
        const z = t.ground.origin + @as(f32, @floatFromInt(cz)) * side;
        return .{ .{ x, b[0], z }, .{ x + side, b[1], z + side } };
    }

    /// This frame's ranges and morphs, from the projection, as both `select` and the vertex shader use them.
    pub fn setRanges(t: *Selection, proj_px: f32) void {
        const first = first_range * proj_px / reference_proj_px;
        var previous: f32 = 0;
        for (0..max_levels) |l| {
            if (l + 1 >= t.levels) {
                t.ranges[l] = std.math.inf(f32);
                t.uniform.morph[l] = .{ 1e30, 0, 0, 0 };
                continue;
            }
            const range = first * @as(f32, @floatFromInt(@as(u32, 1) << @intCast(l)));
            const start = range - (range - previous) * morph_share;
            t.ranges[l] = range;
            t.uniform.morph[l] = .{ start, 1 / (range - start), 0, 0 };
            previous = range;
        }
    }

    /// Chooses this frame's patches for `v`: each node whose box meets its level's range is drawn at that level
    /// where its quadrants are beyond the next finer level's range, finer where they are not.
    pub fn select(t: *Selection, v: lod.View) void {
        t.setRanges(v.proj_px);
        t.patches.clearRetainingCapacity();
        t.dropped = 0;
        _ = t.node(v, 0, 0, t.levels - 1);
    }

    /// False when the node is beyond its level's range, so its parent draws it instead.
    fn node(t: *Selection, v: lod.View, cx: u32, cz: u32, level: u32) bool {
        const b = t.box(level + 1, cx, cz);
        if (b[0][0] >= t.end or b[0][2] >= t.end) return true; // past the world: nothing to draw
        if (!boxInSphere(b, v.eye, t.ranges[level])) return false;
        if (!boxInFrustum(b, v.planes)) return true;
        const finest = level == 0 or !boxInSphere(b, v.eye, t.ranges[level - 1]);
        for (0..4) |q| {
            const qx = 2 * cx + @as(u32, @intCast(q % 2));
            const qz = 2 * cz + @as(u32, @intCast(q / 2));
            if (!finest and t.node(v, qx, qz, level - 1)) continue;
            const p = t.box(level, qx, qz);
            if (p[0][0] >= t.end or p[0][2] >= t.end or !boxInFrustum(p, v.planes)) continue;
            if (t.patches.items.len == max_patches) {
                t.dropped += 1;
                continue;
            }
            t.patches.appendAssumeCapacity(.{ .origin = .{ p[0][0], p[0][2] }, .size = p[1][0] - p[0][0], .level = level });
        }
        return true;
    }

    pub fn triangles(t: *const Selection) u32 {
        return @intCast(t.patches.items.len * grid * grid * 2);
    }

    /// Grid vertex (gx, gz) of `p` as the vertex shader places it, in world space.
    pub fn vertex(t: *const Selection, eye: math.Vec3, p: Patch, gx: u32, gz: u32) math.Vec3 {
        const quad = p.size / grid;
        var x = p.origin[0] + @as(f32, @floatFromInt(gx)) * quad;
        var z = p.origin[1] + @as(f32, @floatFromInt(gz)) * quad;
        const m = t.uniform.morph[p.level];
        const k = std.math.clamp((math.length(.{ x - eye[0], t.ground.height(x, z) - eye[1], z - eye[2] }) - m[0]) * m[1], 0, 1);
        x -= @as(f32, @floatFromInt(gx & 1)) * quad * k;
        z -= @as(f32, @floatFromInt(gz & 1)) * quad * k;
        return .{ x, t.ground.height(x, z), z };
    }

    /// The drawn surface's height at world (x, z) inside `p`, or null outside it. A morphed vertex stays in its
    /// 2 by 2 block of quads, so only that block's eight triangles are tried.
    pub fn surface(t: *const Selection, eye: math.Vec3, p: Patch, x: f32, z: f32) ?f32 {
        const quad = p.size / grid;
        const fx = (x - p.origin[0]) / quad;
        const fz = (z - p.origin[1]) / quad;
        if (!(fx >= 0 and fz >= 0 and fx <= grid and fz <= grid)) return null;
        const bx: u32 = @min(grid - 2, @as(u32, @intFromFloat(fx)) & ~@as(u32, 1));
        const bz: u32 = @min(grid - 2, @as(u32, @intFromFloat(fz)) & ~@as(u32, 1));
        var v: [3][3]math.Vec3 = undefined;
        for (0..3) |j| for (0..3) |i| {
            v[j][i] = t.vertex(eye, p, bx + @as(u32, @intCast(i)), bz + @as(u32, @intCast(j)));
        };
        for (0..2) |j| for (0..2) |i| {
            if (inTriangle(v[j][i], v[j + 1][i], v[j + 1][i + 1], x, z)) |y| return y;
            if (inTriangle(v[j][i], v[j + 1][i + 1], v[j][i + 1], x, z)) |y| return y;
        };
        return null;
    }

    /// The drawn surface's height at world (x, z), from the patch covering it, or null where none does.
    pub fn drawnHeight(t: *const Selection, eye: math.Vec3, x: f32, z: f32) ?f32 {
        for (t.patches.items) |p| if (t.surface(eye, p, x, z)) |y| return y;
        return null;
    }
};

/// The GPU half, drawing a `Selection`'s patches.
pub const Terrain = struct {
    selection: Selection,
    heights: gpu.Texture,
    maps: gpu.Texture,
    view_buffer: gpu.Buffer,
    uniform_buffer: gpu.Buffer,
    patch_buffer: gpu.Buffer,
    /// One `shared.DrawArgs`, rewritten every frame.
    args: gpu.Buffer,
    indices: gpu.Buffer,
    pipeline: gpu.RenderPipeline,
    group: gpu.BindGroup,
    /// The visibility pass's: depth, and the terrain's id.
    id_pipeline: gpu.RenderPipeline,
    id_group: gpu.BindGroup,

    /// The bindings of shaders/terrain.slang before the sky's; the id and the self-test's depth pipelines take the first four.
    pub const bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .texture, .texture, .sampler };

    /// `maps` are four of the world's maps, `index.texels` square: grass, flowers, moisture and rock, the channels
    /// of shaders/terrain.slang's material. `sky` and `sky_resources` are the renderer's, which come last.
    pub fn init(device: *gpu.Device, allocator: std.mem.Allocator, index: format.Index, ground: format.Ground, maps: [4][]const u8, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !Terrain {
        const d = device;
        const n = ground.n;
        var t: Terrain = .{
            .selection = try .init(allocator, index, ground),
            .heights = undefined,
            .maps = undefined,
            .view_buffer = undefined,
            .uniform_buffer = undefined,
            .patch_buffer = undefined,
            .args = undefined,
            .indices = undefined,
            .pipeline = undefined,
            .group = undefined,
            .id_pipeline = undefined,
            .id_group = undefined,
        };
        errdefer t.selection.deinit(allocator);

        // The stored samples again, from the decoded heights; a sample that does not decode back to its height
        // to the bit would make the GPU's ground differ from the CPU's.
        const samples = try allocator.alloc(u16, n * n);
        defer allocator.free(samples);
        for (samples, ground.h) |*s, h| {
            const v = @round((h - index.offset) / index.scale);
            if (!(v >= 0 and v <= 65535)) return error.HeightNotStoredExactly;
            s.* = @intFromFloat(v);
            if (index.offset + @as(f32, @floatFromInt(s.*)) * index.scale != h) return error.HeightNotStoredExactly;
        }
        t.heights = try d.createTexture(.{ .width = @intCast(n), .height = @intCast(n), .format = .r16_uint, .usage = .{ .sampled = true, .copy_dst = true } });
        d.writeTexture(t.heights, 0, 0, std.mem.sliceAsBytes(samples));
        t.maps = try mapTexture(d, allocator, index.texels, maps);

        t.view_buffer = try d.createBuffer(.{ .size = @sizeOf(shared.View), .usage = .{ .uniform = true, .copy_dst = true } });
        t.uniform_buffer = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        t.patch_buffer = try d.createBuffer(.{ .size = max_patches * @sizeOf(Patch), .usage = .{ .storage = true, .copy_dst = true } });
        t.args = try d.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .indirect = true, .copy_dst = true } });
        var indices: [grid * grid * 6]u32 = undefined;
        for (0..grid) |k| for (0..grid) |i| {
            // Counter-clockwise seen from above, split along the same diagonal everywhere so a fully morphed
            // patch is exactly the next level's grid.
            const a: u32 = @intCast(k * (grid + 1) + i);
            const south = a + grid + 1;
            indices[(k * grid + i) * 6 ..][0..6].* = .{ a, south, south + 1, a, south + 1, a + 1 };
        };
        t.indices = try d.createBuffer(.{ .size = @sizeOf(@TypeOf(indices)), .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(t.indices, 0, std.mem.asBytes(&indices));

        const module = try d.createShaderModule(@embedFile("shaders/terrain"));
        t.pipeline = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            // Over the depth the id pipeline left, from the same vertex shader.
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .back,
            .bindings = &(bindings ++ sky),
        });
        t.id_pipeline = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_id",
            .color_format = .r32_uint,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .back,
            .bindings = bindings[0..4],
        });
        const sampler = try d.createSampler(.{ .address_mode = .clamp_to_edge, .max_anisotropy = 8 });
        const own = [_]gpu.Resource{ .{ .buffer = t.view_buffer }, .{ .buffer = t.uniform_buffer }, .{ .buffer = t.patch_buffer }, .{ .texture = t.heights }, .{ .texture = t.maps }, .{ .sampler = sampler } };
        t.group = try d.createBindGroup(t.pipeline, &(own ++ sky_resources));
        t.id_group = try d.createBindGroup(t.id_pipeline, own[0..4]);
        return t;
    }

    pub fn deinit(t: *Terrain, allocator: std.mem.Allocator) void {
        t.selection.deinit(allocator);
    }

    /// The four maps as the channels of one `rgba8_unorm` texture, with a mip chain of 2x2 averages.
    fn mapTexture(d: *gpu.Device, allocator: std.mem.Allocator, side: u32, maps: [4][]const u8) !gpu.Texture {
        const levels = std.math.log2_int(u32, side) + 1;
        const texture = try d.createTexture(.{ .width = side, .height = side, .mip_levels = levels, .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
        var texels = try allocator.alloc([4]u8, side * side);
        defer allocator.free(texels);
        for (texels, 0..) |*texel, i| inline for (0..4) |c| {
            texel[c] = maps[c][i];
        };
        var s = side;
        for (0..levels) |level| {
            d.writeTexture(texture, @intCast(level), 0, std.mem.sliceAsBytes(texels[0 .. s * s]));
            // Halved in place: each texel of the next level only reads texels at or after its own index.
            const half = @max(1, s / 2);
            for (0..half) |y| for (0..half) |x| {
                var sum: [4]u32 = @splat(0);
                for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
                    const src = texels[@min(2 * y + dy, s - 1) * s + @min(2 * x + dx, s - 1)];
                    inline for (0..4) |c| sum[c] += src[c];
                };
                inline for (0..4) |c| texels[y * half + x][c] = @intCast((sum[c] + 2) / 4);
            };
            s = half;
        }
        return texture;
    }

    /// Selects for this frame and writes what the draw reads.
    pub fn prepare(t: *Terrain, d: *gpu.Device, view_proj: math.Mat4, v: lod.View, size: [2]u32) void {
        const sel = &t.selection;
        sel.select(v);
        d.writeBuffer(t.view_buffer, 0, std.mem.asBytes(&shared.View{
            .view_proj = @bitCast(view_proj),
            .planes = @bitCast(v.planes),
            .eye = .{ v.eye[0], v.eye[1], v.eye[2], 0 },
            .ray_x = @splat(0),
            .ray_y = @splat(0),
            .ray_z = @splat(0),
            .size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .proj_px = v.proj_px,
            .threshold_px = v.threshold_px,
            .near = v.near,
            .instance_total = 0,
            .capacity = 0,
            .stride = 0,
        }));
        d.writeBuffer(t.uniform_buffer, 0, std.mem.asBytes(&sel.uniform));
        if (sel.patches.items.len > 0) d.writeBuffer(t.patch_buffer, 0, std.mem.sliceAsBytes(sel.patches.items));
        d.writeBuffer(t.args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = grid * grid * 6, .instance_count = @intCast(sel.patches.items.len) }));
    }

    /// Draws the patches `prepare` chose, with `pipeline` and `group` (the terrain's, or the self-test's).
    pub fn draw(t: *const Terrain, pass: *gpu.RenderPass, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.setIndexBuffer(t.indices);
        pass.drawIndexedIndirect(t.args, 0);
    }
};

/// Height of triangle (a, b, c) at (x, z) if (x, z) is in its footprint, by a small margin; null if not, or if
/// the triangle has collapsed.
fn inTriangle(a: math.Vec3, b: math.Vec3, c: math.Vec3, x: f32, z: f32) ?f32 {
    const det = (b[0] - a[0]) * (c[2] - a[2]) - (c[0] - a[0]) * (b[2] - a[2]);
    if (@abs(det) < 1e-9) return null;
    const u = ((x - a[0]) * (c[2] - a[2]) - (c[0] - a[0]) * (z - a[2])) / det;
    const w = ((b[0] - a[0]) * (z - a[2]) - (x - a[0]) * (b[2] - a[2])) / det;
    const eps = 1e-5;
    if (u < -eps or w < -eps or u + w > 1 + eps) return null;
    return a[1] + (b[1] - a[1]) * u + (c[1] - a[1]) * w;
}

fn boxInSphere(b: [2]math.Vec3, centre: math.Vec3, radius: f32) bool {
    if (std.math.isInf(radius)) return true;
    const d = std.math.clamp(centre, b[0], b[1]) - centre;
    return math.dot(d, d) <= radius * radius;
}

fn boxInFrustum(b: [2]math.Vec3, planes: [6]math.Vec4) bool {
    for (planes) |p| {
        const corner: math.Vec3 = .{ if (p[0] >= 0) b[1][0] else b[0][0], if (p[1] >= 0) b[1][1] else b[0][1], if (p[2] >= 0) b[1][2] else b[0][2] };
        if (math.dot(math.xyz(p), corner) + p[3] < 0) return false;
    }
    return true;
}

test "patch selection covers the world once, finer near the eye, and morphs close every crack" {
    const testing = std.testing;
    const n = 257;
    const h = try testing.allocator.alloc(f32, n * n);
    defer testing.allocator.free(h);
    for (h, 0..) |*v, i| v.* = 100 + 20 * @sin(@as(f32, @floatFromInt(i % n)) * 0.05) * @cos(@as(f32, @floatFromInt(i / n)) * 0.07);
    var t: Selection = .{
        .ground = .{ .n = n, .spacing = 2, .origin = -256, .h = h },
        .levels = 3,
        .root = 512,
        .end = 256,
        .bounds = &.{},
        .cells = undefined,
        .starts = undefined,
        .uniform = undefined,
        .patches = try .initCapacity(testing.allocator, max_patches),
    };
    defer t.deinit(testing.allocator);
    try t.buildBounds(testing.allocator);
    // Everything in front and behind: no frustum.
    const everything: [6]math.Vec4 = @splat(.{ 0, 0, 0, 1 });
    const eye: math.Vec3 = .{ -200, 130, -200 };
    // A small projection, so the ranges (100 m, then 200 m) fall inside this 512 m world.
    t.select(.{ .planes = everything, .eye = eye, .proj_px = reference_proj_px / 9, .threshold_px = 1, .near = 0.1 });
    var area: f32 = 0;
    var levels: [3]u32 = @splat(0);
    for (t.patches.items) |p| {
        area += p.size * p.size;
        levels[p.level] += 1;
    }
    try testing.expectEqual(@as(f32, 512 * 512), area);
    for (levels) |l| try testing.expect(l > 0);
    // Along lines across the world, the drawn surface is found everywhere, and where two patches meet both
    // give the same height: no cracks.
    var x: f32 = -255.5;
    while (x < 255) : (x += 3.3) {
        var z: f32 = -255.5;
        while (z < 255) : (z += 3.7) {
            var found: ?f32 = null;
            for (t.patches.items) |p| if (t.surface(eye, p, x, z)) |y| {
                if (found) |f| try testing.expectApproxEqAbs(f, y, 1e-3);
                found = y;
            };
            try testing.expect(found != null);
        }
    }
}
