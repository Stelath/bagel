//! A baked world's terrain: a quadtree of square patches of one grid, chosen on the CPU every frame by distance
//! from the camera over a min/max height pyramid and culled to the frustum, then drawn as one instanced draw with
//! no vertex buffer (Strugar 2009, "Continuous Distance-Dependent Level of Detail for Rendering Heightmaps"; the
//! terrain trial in docs/plan.md). The vertex shader places every grid vertex on the world's height field and
//! morphs it into the next level's grid over the last third of each level's range (shaders/heightfield.slang);
//! `vertex` and `surface` here are the same arithmetic on the CPU, for checks. Drawn in the visibility pass, where
//! its depth hides what stands behind hills, and again in the forward pass, lit like everything else, over the
//! pixels it won (shaders/terrain.slang), from the game's ground layers: textures the build baked as ground sets,
//! blended by how much of each layer the world's maps put where.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const Shading = @import("shading.zig").Shading;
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
/// Ground layers at most: shaders/terrain.slang's MAX_LAYERS, two layers of four weights in the weight array.
pub const max_layers = 8;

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
    /// The canopy's leaves (`canopy.Leaves.mean`), which its shader alone reads.
    leaf: u32 = 0,
    _pad: u32 = 0,
};

/// One layer of the ground.
pub const Layer = struct {
    /// A ground set, as tools/bake/ground.zig bakes one: a tile whose side is the layer's repeat in metres, and
    /// one material whose base colour holds height in its alpha, a normal map, and roughness in green.
    set: baked.Mesh,
    /// One byte per map texel, `Index.texels` square, as the world's maps: how much of the ground there is this
    /// layer. Each texel's weights are divided by their sum, so they need not add up to 255.
    weights: []const u8,
    flowers: ?[]const u8 = null,
    /// Local height range in metres for parallax mapping. Zero uses the unshifted maps.
    relief: f32 = 0,
    /// Shift the texture about from place to place, so that no repeat shows; for ground without a pattern, as sand is.
    varied: bool = false,
    /// Suppress grass where this material covers the surface.
    excludes_grass: bool = false,
    /// What the layer grows, if anything: src/render/grass.zig's.
    blades: ?@import("grass.zig").Blades = null,
};

/// Mirrors `Ground` in shaders/terrain.slang.
pub const GroundUniform = extern struct {
    /// Per layer: its mean base colour, linear, in rgb; its mean height in a.
    mean: [max_layers][4]f32,
    /// Per layer: repeats per metre, mean roughness, flower plane and relief in repeats.
    tiling: [max_layers][4]f32,
    layers: u32,
    /// 1 while `Terrain.contact` holds contact shadows.
    contact: u32 = 0,
    excludes_grass: u32 = 0,
    /// The layers whose blades are of several species (`grass.Blades.mixed`), a bit each.
    mixed: u32 = 0,
    /// Of each square of marks (src/render/marks.zig): its corner, one over its side, 0 for none, and how much lighter loose ground is.
    marks: [2][4]f32 = @splat(@splat(0)),
    /// The layers with `Layer.varied`, a bit each.
    varied: u32 = 0,
    _pad1: [3]u32 = @splat(0),
};

/// The material fields of a ground set, with each array's format uncompressed and compressed, as the baked set
/// stores it compressed.
const set_kinds = .{
    .{ "base_color_texture", gpu.TextureFormat.rgba8_unorm_srgb, gpu.TextureFormat.bc7_rgba_unorm_srgb, baked.Format.bc7_srgb },
    .{ "normal_texture", gpu.TextureFormat.rgba8_unorm, gpu.TextureFormat.bc5_rg_unorm, baked.Format.bc5_unorm },
    .{ "metallic_roughness_texture", gpu.TextureFormat.rgba8_unorm, gpu.TextureFormat.bc7_rgba_unorm, baked.Format.bc7_unorm },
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
    range_scale: f32 = 1,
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
        const first = first_range * proj_px / reference_proj_px * t.range_scale;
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
    /// Off, the ground is not seen; it still shades, and lights, what is under and over it.
    on: bool = true,
    selection: Selection,
    heights: gpu.Texture,
    view_buffer: gpu.Buffer,
    uniform_buffer: gpu.Buffer,
    patch_buffer: gpu.Buffer,
    /// One `shared.DrawArgs`, rewritten every frame.
    args: gpu.Buffer,
    indices: gpu.Buffer,
    /// The layers' means and repeats, as `ground_buffer` holds them.
    ground: GroundUniform,
    ground_buffer: gpu.Buffer,
    /// Four layers' weights to a layer of the array, with mip levels.
    weights: gpu.Texture,
    /// Each of `set_kinds`, a layer per ground layer, all of one side.
    arrays: [set_kinds.len]gpu.Texture,
    sampler: gpu.Sampler,
    /// The grass's contact shadows (src/render/grass.zig), or a texel of white until it has any.
    contact: gpu.Texture,
    /// The squares of src/render/marks.zig, or a texel of none.
    marks: gpu.Texture,
    pipeline: Shading,
    /// `pipeline` under weather (shaders/terrain.slang built with WEATHER), with the same group.
    weather_pipeline: Shading,
    group: gpu.BindGroup,
    /// The visibility pass's: depth, and the terrain's id.
    id_pipeline: gpu.RenderPipeline,
    id_group: gpu.BindGroup,

    /// The bindings of shaders/terrain.slang before the sky's; the id and the self-test's depth pipelines take the
    /// first `height_bindings`, the self-test's ground pipeline all of these but the last, which only fs_main reads.
    pub const bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .texture, .uniform, .texture, .texture, .texture, .texture, .sampler, .texture, .texture };
    pub const height_bindings = 4;

    /// `layers` are the ground's, at least one, their weights `index.texels` square, each set's textures drawn at
    /// most `max_side` texels square. `sky` and `sky_resources` are the renderer's, which come last.
    pub fn init(device: *gpu.Device, allocator: std.mem.Allocator, index: format.Index, ground: format.Ground, layers: []const Layer, max_side: u32, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !Terrain {
        const d = device;
        const n = ground.n;
        if (layers.len == 0 or layers.len > max_layers) return error.GroundLayerCount;
        var t: Terrain = .{
            .selection = try .init(allocator, index, ground),
            .heights = undefined,
            .view_buffer = undefined,
            .uniform_buffer = undefined,
            .patch_buffer = undefined,
            .args = undefined,
            .indices = undefined,
            .ground = .{ .mean = @splat(@splat(0)), .tiling = @splat(@splat(0)), .layers = @intCast(layers.len) },
            .ground_buffer = undefined,
            .weights = undefined,
            .arrays = undefined,
            .sampler = undefined,
            .contact = undefined,
            .marks = undefined,
            .pipeline = undefined,
            .weather_pipeline = undefined,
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
        // Density planes follow the normalized weights in the same texture array.
        var plane: u32 = @intCast((layers.len + 3) / 4);
        t.weights = try weightTexture(d, allocator, index.texels, layers);
        t.arrays = try setArrays(d, allocator, layers, max_side);
        for (layers, 0..) |l, i| {
            const m = l.set.materials[0];
            var extent: f32 = 0;
            for (l.set.vertices) |v| extent = @max(extent, v.position[0]);
            const base = meanTexel(l.set, m.base_color_texture);
            t.ground.mean[i] = .{ srgbToLinear(base[0]), srgbToLinear(base[1]), srgbToLinear(base[2]), @as(f32, @floatFromInt(base[3])) / 255 };
            if (l.blades) |b| if (b.mixed) {
                t.ground.mixed |= @as(u32, 1) << @intCast(i);
            };
            if (l.varied) t.ground.varied |= @as(u32, 1) << @intCast(i);
            if (l.excludes_grass) t.ground.excludes_grass |= @as(u32, 1) << @intCast(i);
            t.ground.tiling[i] = .{ 1 / extent, @as(f32, @floatFromInt(meanTexel(l.set, m.metallic_roughness_texture)[1])) / 255 * m.roughness_factor, if (l.flowers != null) @floatFromInt(plane) else 0, l.relief / extent };
            if (l.flowers != null) plane += 1;
        }
        t.ground_buffer = try d.createBuffer(.{ .size = @sizeOf(GroundUniform), .usage = .{ .uniform = true, .copy_dst = true } });
        d.writeBuffer(t.ground_buffer, 0, std.mem.asBytes(&t.ground));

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
        const shading: gpu.RenderPipelineDesc = .{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            // Over the depth the id pipeline left, from the same vertex shader.
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .back,
            .bindings = &(bindings ++ sky),
        };
        t.pipeline = try .init(d, shading, "terrain");
        t.weather_pipeline = try .init(d, shading, "terrain_weather");
        t.id_pipeline = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_id",
            .color_format = .r32_uint,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .back,
            .bindings = bindings[0..height_bindings],
        });
        t.sampler = try d.createSampler(.{ .max_anisotropy = 8 });
        t.contact = try d.createTexture(.{ .width = 1, .height = 1, .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
        d.writeTexture(t.contact, 0, 0, &.{ 255, 255, 255, 255 });
        t.marks = try d.createTexture(.{ .width = 1, .height = 1, .dimension = .@"2d_array", .layers = 2, .format = .rg16_float, .usage = .{ .sampled = true, .copy_dst = true } });
        for (0..2) |k| d.writeTexture(t.marks, 0, @intCast(k), &@as([4]u8, @splat(0)));
        const own = t.resources();
        t.group = try d.createBindGroup(t.pipeline.light, &(own ++ sky_resources));
        t.id_group = try d.createBindGroup(t.id_pipeline, own[0..height_bindings]);
        return t;
    }

    pub fn deinit(t: *Terrain, allocator: std.mem.Allocator) void {
        t.selection.deinit(allocator);
    }

    /// The resources of `bindings`, in order.
    pub fn resources(t: *const Terrain) [bindings.len]gpu.Resource {
        return .{
            .{ .buffer = t.view_buffer },   .{ .buffer = t.uniform_buffer }, .{ .buffer = t.patch_buffer }, .{ .texture = t.heights },
            .{ .buffer = t.ground_buffer }, .{ .texture = t.weights },       .{ .texture = t.arrays[0] },   .{ .texture = t.arrays[1] },
            .{ .texture = t.arrays[2] },    .{ .sampler = t.sampler },       .{ .texture = t.marks },       .{ .texture = t.contact },
        };
    }

    /// Shades with the contact shadows in `contact` from now on, or without any for null; `sky` as for `init`.
    pub fn setContact(t: *Terrain, d: *gpu.Device, contact: ?gpu.Texture, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !void {
        t.ground.contact = @intFromBool(contact != null);
        d.writeBuffer(t.ground_buffer, 0, std.mem.asBytes(&t.ground));
        if (contact) |c| {
            t.contact = c;
            t.group = try d.createBindGroup(t.pipeline.light, &(t.resources() ++ sky_resources));
        }
    }

    /// Shades with the marks in `squares` from now on, once `GroundUniform.marks` says where they lie; `sky` as for `init`.
    pub fn setMarks(t: *Terrain, d: *gpu.Device, squares: gpu.Texture, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !void {
        t.marks = squares;
        t.group = try d.createBindGroup(t.pipeline.light, &(t.resources() ++ sky_resources));
    }

    /// The layers' weights, four to a layer of an `rgba8_unorm` array, with a mip chain of 2x2 averages.
    fn weightTexture(d: *gpu.Device, allocator: std.mem.Allocator, side: u32, layers: []const Layer) !gpu.Texture {
        const levels = std.math.log2_int(u32, side) + 1;
        const weights = (layers.len + 3) / 4;
        var planes: [max_layers][]const u8 = undefined;
        var count: usize = 0;
        for (layers) |l| if (l.flowers) |flowers| {
            if (flowers.len != @as(usize, side) * side) return error.InvalidMapSize;
            planes[count] = flowers;
            count += 1;
        };
        const array_layers: u32 = @intCast(weights + count);
        const texture = try d.createTexture(.{ .width = side, .height = side, .dimension = .@"2d_array", .layers = array_layers, .mip_levels = levels, .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
        var texels = try allocator.alloc([4]u8, side * side);
        defer allocator.free(texels);
        for (0..array_layers) |a| {
            for (texels, 0..) |*texel, i| inline for (0..4) |c| {
                texel[c] = if (a >= weights) planes[a - weights][i] else if (a * 4 + c < layers.len) layers[a * 4 + c].weights[i] else 0;
            };
            var s = side;
            for (0..levels) |level| {
                d.writeTexture(texture, @intCast(level), @intCast(a), std.mem.sliceAsBytes(texels[0 .. s * s]));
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
        }
        return texture;
    }

    /// One array per entry of `set_kinds`, a layer per ground layer, at the side of the smallest set's texture and
    /// at most `max_side`; larger textures lose their finest levels. Compressed where the device samples the
    /// format and every set is baked in it, else decoded.
    /// shortcut: one side for all layers; give the arrays size classes, as the material arrays have, when a game
    /// mixes small and large sets.
    fn setArrays(d: *gpu.Device, allocator: std.mem.Allocator, layers: []const Layer, max_side: u32) ![set_kinds.len]gpu.Texture {
        var arrays: [set_kinds.len]gpu.Texture = undefined;
        inline for (set_kinds, &arrays) |kind, *array| {
            var side = max_side;
            var compressed = d.supports(kind[2]);
            for (layers) |l| {
                if (l.set.materials.len == 0) return error.GroundSetIncomplete;
                const i = @field(l.set.materials[0], kind[0]);
                if (i == baked.no_texture) return error.GroundSetIncomplete;
                const tex = l.set.textures[i];
                side = @min(side, tex.width);
                compressed = compressed and tex.format == kind[3];
            }
            if (!std.math.isPowerOfTwo(side)) return error.InvalidTextureSize;
            compressed = compressed and side >= 4;
            const levels = baked.mipCount(side, side);
            array.* = try d.createTexture(.{ .width = side, .height = side, .dimension = .@"2d_array", .layers = @intCast(layers.len), .mip_levels = levels, .format = if (compressed) kind[2] else kind[1], .usage = .{ .sampled = true, .copy_dst = true } });
            const scratch = try allocator.alloc(u8, if (compressed) 0 else @as(usize, side) * side * 4);
            defer allocator.free(scratch);
            for (layers, 0..) |l, layer| {
                const i = @field(l.set.materials[0], kind[0]);
                const tex = l.set.textures[i];
                const skipped = std.math.log2_int(u32, tex.width / side);
                for (0..levels) |level| {
                    const data = l.set.textureLevel(i, @intCast(level + skipped));
                    const s = side >> @intCast(level);
                    if (tex.format.compressed() and !compressed) {
                        baked.decodeLevel(tex.format, data, s, s, scratch[0 .. s * s * 4]);
                        d.writeTexture(array.*, @intCast(level), @intCast(layer), scratch[0 .. s * s * 4]);
                    } else d.writeTexture(array.*, @intCast(level), @intCast(layer), data);
                }
            }
        }
        return arrays;
    }

    /// Selects for this frame and writes what the draw reads. `ray` is the view's (`render.View.ray`), `blows` the wind that far
    /// meadows lie down in.
    pub fn prepare(t: *Terrain, d: *gpu.Device, view_proj: math.Mat4, v: lod.View, ray: [3]math.Vec3, size: [2]u32, blows: shared.Wind) void {
        const sel = &t.selection;
        sel.select(v);
        d.writeBuffer(t.view_buffer, 0, std.mem.asBytes(&shared.View{
            .view_proj = @bitCast(view_proj),
            .planes = @bitCast(v.planes),
            .eye = .{ v.eye[0], v.eye[1], v.eye[2], 0 },
            .ray_x = .{ ray[0][0], ray[0][1], ray[0][2], 0 },
            .ray_y = .{ ray[1][0], ray[1][1], ray[1][2], 0 },
            .ray_z = .{ ray[2][0], ray[2][1], ray[2][2], 0 },
            .size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .proj_px = v.proj_px,
            .threshold_px = v.threshold_px,
            .near = v.near,
            .instance_total = 0,
            .capacity = 0,
            .stride = 0,
            .wind = blows,
        }));
        d.writeBuffer(t.uniform_buffer, 0, std.mem.asBytes(&sel.uniform));
        if (sel.patches.items.len > 0) d.writeBuffer(t.patch_buffer, 0, std.mem.sliceAsBytes(sel.patches.items));
        d.writeBuffer(t.args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = grid * grid * 6, .instance_count = @intCast(sel.patches.items.len) }));
    }

    /// Draws the patches `prepare` chose, with `pipeline` and `group` (the terrain's, or the self-test's).
    pub fn draw(t: *const Terrain, pass: *gpu.RenderPass, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        if (!t.on) return;
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.setIndexBuffer(t.indices);
        pass.drawIndexedIndirect(t.args, 0);
    }
};

/// Texture `i` of `set` averaged over the whole of it: its last level, one texel, as stored (sRGB for a base colour).
fn meanTexel(set: baked.Mesh, i: u32) [4]u8 {
    const t = set.textures[i];
    const data = set.textureLevel(i, t.mip_count - 1);
    if (!t.format.compressed()) return data[0..4].*;
    var out: [4]u8 = undefined;
    baked.decodeLevel(t.format, data, 1, 1, &out);
    return out;
}

pub fn srgbToLinear(c: u8) f32 {
    const v = @as(f32, @floatFromInt(c)) / 255;
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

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

pub fn boxInSphere(b: [2]math.Vec3, centre: math.Vec3, radius: f32) bool {
    if (std.math.isInf(radius)) return true;
    const d = std.math.clamp(centre, b[0], b[1]) - centre;
    return math.dot(d, d) <= radius * radius;
}

pub fn boxInFrustum(b: [2]math.Vec3, planes: [6]math.Vec4) bool {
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

test "shaders repeat these constants" {
    try shared.expectMirrored("terrain.slang", .{.{ "MAX_LAYERS", max_layers }});
}
