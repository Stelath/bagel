//! Grass: blades made every frame on the GPU around the camera from the terrain's height field and the ground
//! layers' weights, for the layers that grow them, and kept nowhere between frames. The CPU picks the tiles of
//! `tile_side` metres near the eye that are in the frustum and grow anything (`prepare`); shaders/grassgen.slang
//! makes each tile's blades into three lists by distance; shaders/grass.slang draws them into the visibility buffer
//! with their own id and shades the pixels they won in the forward pass, as the terrain is drawn, the second and
//! third levels with the light shaders/grasslight.slang gave each blade. While any tile is near,
//! shaders/contact.slang adds contact shadows in screen space, which the terrain and the grass read.

const std = @import("std");
const gpu = @import("../gpu.zig");
const Shading = @import("shading.zig").Shading;
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const lod = @import("lod.zig");
const terrain = @import("terrain.zig");

/// What a ground layer grows.
pub const Blades = struct {
    /// Blades a square metre within `near` of the eye, where the layer has all the weight.
    density: f32 = 400,
    /// Metres, a blade's mean height.
    height: f32 = 0.35,
    /// Group short, wide leaves into low rosettes instead of separate blades.
    rosettes: bool = false,
    /// Several species in patches (fine, long, stalks in seed, soft turf) instead of one; for a layer with flowers.
    mixed: bool = false,
    /// Linear base colour.
    colour: [3]f32 = .{ 0.075, 0.13, 0.03 },
};

/// Mirrors `Grass` in shaders/shared.slang.
pub const Params = extern struct {
    layers: [terrain.max_layers]extern struct { colour: [4]f32, far: [4]f32, flowers: [4]f32 = @splat(0) },
    sun: [4]f32,
    first: [4]u32,
    layer_count: u32,
    batch: u32,
    tile: f32,
    near: f32,
    density: f32,
    radius: f32,
    lod1: f32,
    lod2: f32,
    /// xz the wind's direction, for the variants with wind.
    wind: [4]f32 = @splat(0),
};

/// Mirrors `Tile` in shaders/grassgen.slang.
pub const Tile = extern struct { origin: [2]f32, first: u32, end: u32, bank: [4]f32 };

const water = @import("water.zig");
pub const tile_side = water.level_side;
/// Workgroups a frame at most: a radius of 60 m at 1080 pixels tall picks about 200 tiles in about 500, a mixed sward
/// of the longest range at 2160 some 6400.
pub const max_tiles = 8192;
/// Candidates a workgroup at most, so the nearest tiles' thousands spread over many and none holds the pass up.
const chunk = 512;
/// Most blades each level's list holds, near to far, at 1080 pixels tall; more on a taller surface (`offsets`). 16 bytes a
/// blade, and 16 more of light past the first level: 16 MB in all at 1080. Room for a dense mixed sward seen lengthways; ids leave 20 bits for a blade.
pub const capacity = [3]u32{ 33 << 10, 80 << 10, 396 << 10 };
/// Segments a blade has at each level, shaders/grass.slang's SEGMENTS.
const segments = [3]u32{ 7, 3, 1 };
/// Blades a drawn instance.
const batch = 16;
/// Metres within which density and width are those of `Blades` at 1080 pixels tall, more in taller pictures; past it
/// density falls as near / d and width grows as d / near, so a blade keeps its width in pixels.
const near = 5;
/// At 1080 pixels tall with a 60 degree field, metres from the eye where grass ends and where blades turn from
/// 7 segments to 3 and from 3 to 1, each scaled by the projection, the first no further than here.
const radius = 60;
const lod1 = 6;
const lod2 = 18;
const reference_px = 935.3;
/// shaders/grassgen.slang's WEIGHT_FROM and WEIGHT_TO.
const weight_from = 0.1;
const weight_to = 0.7;
/// The tallest blade, as a share of its layer's mean height: grassgen.slang's `TALLEST`.
const tallest = 3.7;

fn offsets(scale: f32) [4]u32 {
    var first: [4]u32 = @splat(0);
    const s = std.math.clamp(scale, 1, 2);
    // Of the two near levels, whose distances and density grow, as many more as there are pixels; the last ends where it did.
    for (capacity, [3]f32{ s * s, s * s, 0.7 + 0.3 * s }, 0..) |c, more, l| first[l + 1] = first[l] + @as(u32, @intFromFloat(@ceil(@as(f32, @floatFromInt(c)) * more / batch))) * batch;
    return first;
}

test "blade lists grow to the reserved limit and stay batch aligned" {
    const small = offsets(0.75);
    const tall = offsets(1964.0 / 1080.0);
    const limit = offsets(2);
    try std.testing.expect(limit[3] <= 1 << 20);
    try std.testing.expectEqual(limit, offsets(4));
    for (0..3) |i| {
        try std.testing.expect(tall[i + 1] - tall[i] > small[i + 1] - small[i]);
        try std.testing.expectEqual(0, tall[i + 1] % batch);
        try std.testing.expect(tall[i + 1] <= limit[i + 1]);
    }
}

pub const Grass = struct {
    /// Off for none, contact shadows with it.
    on: bool = true,
    range_scale: f32 = 1,
    shelter: []u8 = &.{},
    params: Params,
    /// Per growing layer: its ground layer, and per map texel its weight's ramp (grassgen.slang's `growth`) in 255ths,
    /// rounded up, which bounds a tile's blades.
    growing: []const u8,
    ramps: []const u8,
    texels: u32,
    tallest: f32,
    clamp: gpu.ComputePipeline,
    contact_pipeline: gpu.RenderPipeline,
    /// Generation, the ids' draw, the draw and the light without wind, then with it (shaders built with WIND), made
    /// with the first frame with wind; the draw's and the light's variants under weather (WEATHER). All on the same
    /// groups.
    still: Pipelines,
    windy: ?Pipelines = null,
    /// Whether this frame's blades lean in the wind, as `prepare` found.
    wind: bool = false,
    params_buffer: gpu.Buffer,
    tile_buffer: gpu.Buffer,
    blades: gpu.Buffer,
    /// Per blade past the first level, its light at its root and tip.
    light: gpu.Buffer,
    /// A draw a level, then each level's blades as generation counted them, those past its capacity too.
    args: gpu.Buffer,
    indices: gpu.Buffer,
    gen_group: gpu.BindGroup,
    clamp_group: gpu.BindGroup,
    id_group: gpu.BindGroup,
    group: gpu.BindGroup,
    light_group: gpu.BindGroup,
    view_buffer: gpu.Buffer,
    /// The contact shadows at the scene's size, and their pass's group, made with the first frame that has tiles.
    contact: ?struct { texture: gpu.Texture, size: [2]u32, group: gpu.BindGroup } = null,
    tiles: std.ArrayList(Tile),
    /// Tiles picked this frame, each over one or more of `tiles`.
    picked: u32 = 0,
    /// Set to read `args` back with the next frame that generates, for `counts`.
    read: bool = false,

    pub const Pipelines = struct {
        gen: gpu.ComputePipeline,
        id: gpu.RenderPipeline,
        draw: Shading,
        weather_draw: Shading,
        light: gpu.ComputePipeline,
        weather_light: gpu.ComputePipeline,
    };

    /// The bindings of shaders/grass.slang before the sky's; the id pipeline takes the first `id_bindings`.
    pub const bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .texture };
    pub const id_bindings = 4;
    /// shaders/grasslight.slang's, before the sky's.
    pub const light_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage };
    pub const gen_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .uniform, .uniform, .storage, .texture, .texture };
    pub const contact_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture };

    /// Null when no layer grows blades. `view_buffer` is the frame's `shared.View`; `sky` and `sky_resources` are
    /// the renderer's, which come last.
    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, t: *const terrain.Terrain, layers: []const terrain.Layer, view_buffer: gpu.Buffer, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !?Grass {
        var growing: std.ArrayList(u8) = .empty;
        defer growing.deinit(allocator);
        // Reserve for 2160 internal rows once. Repartition the active prefix on
        // resize without invalidating bind groups or buffers still in flight.
        const first = offsets(2);
        var params: Params = .{
            .layers = @splat(.{ .colour = @splat(0), .far = @splat(0) }),
            .sun = @splat(0),
            .first = first,
            .layer_count = @intCast(layers.len),
            .batch = batch,
            .tile = tile_side,
            .near = near,
            .density = 0,
            .radius = radius,
            .lod1 = lod1,
            .lod2 = lod2,
        };
        var high: f32 = 0;
        for (layers, 0..) |l, i| if (l.blades) |b| if (b.density > 0) {
            try growing.append(allocator, @intCast(i));
            const m = t.ground.mean[i];
            params.layers[i] = .{ .colour = .{ b.colour[0], b.colour[1], b.colour[2], b.height }, .flowers = .{ t.ground.tiling[i][2], @floatFromInt(@intFromBool(b.rosettes)), 0, @floatFromInt(@intFromBool(b.mixed)) }, .far = .{ m[0], m[1], m[2], b.density } };
            params.density = @max(params.density, b.density);
            high = @max(high, b.height * tallest * @as(f32, if (l.flowers != null) 1.52 else 1));
        };
        if (growing.items.len == 0) return null;
        for (layers, 0..) |l, i| if (l.excludes_grass) {
            params.layers[i].flowers[2] = 1;
        };
        const texels = t.selection.uniform.map_texels;
        const n = @as(usize, texels) * texels;
        const ramps = try allocator.alloc(u8, n * growing.items.len);
        errdefer allocator.free(ramps);
        for (0..n) |k| {
            var sum: f32 = 0;
            for (layers) |l| sum += @floatFromInt(l.weights[k]);
            for (growing.items, 0..) |l, g| {
                const w = if (sum > 0) @as(f32, @floatFromInt(layers[l].weights[k])) / sum else 0;
                ramps[g * n + k] = @intFromFloat(@ceil(std.math.clamp((w - weight_from) / (weight_to - weight_from), 0, 1) * 255));
            }
        }

        const contactm = try d.createShaderModule(@embedFile("shaders/contact"));
        const still = try makePipelines(d, sky, "");
        var g: Grass = .{
            .params = params,
            .growing = try allocator.dupe(u8, growing.items),
            .ramps = ramps,
            .texels = texels,
            .tallest = high,
            .clamp = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grassgen")), .entry = "cs_clamp", .workgroup_size = 64, .bindings = gen_bindings[0..3] }),
            .contact_pipeline = try d.createRenderPipeline(.{ .module = contactm, .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba8_unorm, .cull_mode = .none, .bindings = &contact_bindings }),
            .still = still,
            .params_buffer = try d.createBuffer(.{ .size = @sizeOf(Params), .usage = .{ .uniform = true, .copy_dst = true } }),
            .tile_buffer = try d.createBuffer(.{ .size = max_tiles * @sizeOf(Tile), .usage = .{ .storage = true, .copy_dst = true } }),
            // Copied out only by the self-test.
            .blades = try d.createBuffer(.{ .size = @as(u64, first[3]) * 16, .usage = .{ .storage = true, .copy_src = true } }),
            .light = try d.createBuffer(.{ .size = @as(u64, first[3] - first[1]) * 16, .usage = .{ .storage = true } }),
            .args = try d.createBuffer(.{ .size = 6 * @sizeOf(shared.DrawArgs), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } }),
            .indices = undefined,
            .gen_group = undefined,
            .clamp_group = undefined,
            .id_group = undefined,
            .group = undefined,
            .light_group = undefined,
            .view_buffer = view_buffer,
            .tiles = try .initCapacity(allocator, max_tiles),
        };
        // Per level, `batch` blades of 2s + 1 vertices: two triangles a segment, the last one a single triangle to
        // the tip, vertex 2s. The level is in the high half of each index.
        var indices: std.ArrayList(u32) = .empty;
        defer indices.deinit(allocator);
        for (segments, 0..) |s, level| for (0..batch) |k| for (0..s) |r_| {
            const r: u32 = @intCast(r_);
            const o: u32 = @as(u32, @intCast(level)) << 16 | @as(u32, @intCast(k)) * (2 * s + 1);
            if (r + 1 < s) try indices.appendSlice(allocator, &.{ o + 2 * r, o + 2 * r + 1, o + 2 * r + 2, o + 2 * r + 1, o + 2 * r + 3, o + 2 * r + 2 }) else try indices.appendSlice(allocator, &.{ o + 2 * r, o + 2 * r + 1, o + 2 * s });
        };
        g.indices = try d.createBuffer(.{ .size = indices.items.len * 4, .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(g.indices, 0, std.mem.sliceAsBytes(indices.items));
        const gen: [8]gpu.Resource = .{
            .{ .buffer = g.params_buffer },  .{ .buffer = g.blades },      .{ .buffer = g.args },     .{ .buffer = view_buffer },
            .{ .buffer = t.uniform_buffer }, .{ .buffer = g.tile_buffer }, .{ .texture = t.heights }, .{ .texture = t.weights },
        };
        g.gen_group = try d.createBindGroup(g.still.gen, &gen);
        g.clamp_group = try d.createBindGroup(g.clamp, gen[0..3]);
        g.id_group = try d.createBindGroup(g.still.id, &.{ .{ .buffer = view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = g.blades }, .{ .buffer = g.light } });
        g.group = try g.drawGroup(d, t.contact, sky, sky_resources);
        g.light_group = try d.createBindGroup(g.still.light, &([_]gpu.Resource{ .{ .buffer = view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = g.blades }, .{ .buffer = g.args }, .{ .buffer = g.light } } ++ sky_resources));
        return g;
    }

    fn drawGroup(g: *const Grass, d: *gpu.Device, contact: gpu.Texture, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !gpu.BindGroup {
        return d.createBindGroup(g.still.draw.light, &([_]gpu.Resource{ .{ .buffer = g.view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = g.blades }, .{ .buffer = g.light }, .{ .texture = contact } } ++ sky_resources));
    }

    /// Generation's, the draws' and the light's pipelines, from the Slang files built with `wind`: "" or "_wind".
    pub fn makePipelines(d: *gpu.Device, comptime sky: anytype, comptime wind: []const u8) !Pipelines {
        const drawm = try d.createShaderModule(@embedFile("shaders/grass" ++ wind));
        const forward: gpu.RenderPipelineDesc = .{
            .module = drawm,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            // Over the depth the id pipeline left, from the same vertex shader.
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .none,
            .bindings = &(bindings ++ sky),
        };
        return .{
            .gen = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grassgen" ++ wind)), .entry = "cs_main", .workgroup_size = 64, .bindings = &gen_bindings }),
            .id = try d.createRenderPipeline(.{
                .module = drawm,
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_id",
                .color_format = .r32_uint,
                .depth = .{ .compare = .greater, .write = true },
                .cull_mode = .none,
                .bindings = bindings[0..id_bindings],
            }),
            .draw = try .init(d, forward, "grass" ++ wind),
            .weather_draw = try .init(d, forward, "grass_weather" ++ wind),
            .light = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grasslight" ++ wind)), .entry = "cs_main", .workgroup_size = 64, .bindings = &(light_bindings ++ sky) }),
            .weather_light = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grasslight_weather" ++ wind)), .entry = "cs_main", .workgroup_size = 64, .bindings = &(light_bindings ++ sky) }),
        };
    }

    /// This frame's pipelines: with wind or without.
    pub fn pipelines(g: *const Grass) *const Pipelines {
        return if (g.wind) &g.windy.? else &g.still;
    }

    /// Most blades each level's list holds.
    pub fn lists(g: *const Grass) [3]u32 {
        const f = g.params.first;
        return .{ f[1] - f[0], f[2] - f[1], f[3] - f[2] };
    }

    pub fn deinit(g: *Grass, allocator: std.mem.Allocator) void {
        g.tiles.deinit(allocator);
        allocator.free(g.shelter);
        allocator.free(g.ramps);
        allocator.free(g.growing);
    }

    /// Picks the tiles near `v`'s eye that are in its frustum and grow anything, and writes what generation reads.
    /// `sky` is the renderer's bindings, for the wind's pipelines.
    pub fn prepare(g: *Grass, d: *gpu.Device, t: *const terrain.Terrain, v: lod.View, sun: math.Vec3, w: shared.Wind, levels: ?*const water.Levels, comptime sky: anytype) !void {
        g.tiles.clearRetainingCapacity();
        g.picked = 0;
        const scale = @min(2, v.proj_px / reference_px);
        g.params.first = offsets(scale);
        // A taller picture has finer blades, not farther ones: 100 m off they were as wide as a hand, with dark gaps between.
        g.params.radius = radius * @min(scale, 1) * std.math.clamp(g.range_scale, 0.5, 2.6);
        g.params.near = near * @max(scale, 1);
        g.params.lod1 = lod1 * scale;
        g.params.lod2 = lod2 * scale;
        g.params.sun = .{ sun[0], sun[1], sun[2], for (g.params.layers) |l| {
            if (l.flowers[3] > 0) break 1;
        } else 0 };
        g.params.wind = w.field;
        g.wind = w.field[1] > 0;
        if (g.wind and g.windy == null) g.windy = try makePipelines(d, sky, "_wind");
        if (g.on) g.pick(t, v, levels);
        d.writeBuffer(g.params_buffer, 0, std.mem.asBytes(&g.params));
        if (g.tiles.items.len == 0) return;
        d.writeBuffer(g.tile_buffer, 0, std.mem.sliceAsBytes(g.tiles.items));
        var args: [6]shared.DrawArgs = undefined;
        for (&args, 0..) |*a, i| a.* = .{ .index_count = 3 * (2 * segments[i % 3] - 1) * batch, .instance_count = 0, .first_index = firstIndex(i % 3) };
        d.writeBuffer(g.args, 0, std.mem.asBytes(&args));
    }

    fn firstIndex(level: usize) u32 {
        var first: u32 = 0;
        for (segments[0..level]) |s| first += 3 * (2 * s - 1) * batch;
        return first;
    }

    fn pick(g: *Grass, t: *const terrain.Terrain, v: lod.View, levels: ?*const water.Levels) void {
        const ground = t.selection.ground;
        const u = t.selection.uniform;
        const e = v.eye;
        const r = g.params.radius;
        const lean = g.tallest;
        const cx: i32 = @intFromFloat(@floor(e[0] / tile_side));
        const cz: i32 = @intFromFloat(@floor(e[2] / tile_side));
        const rings: i32 = @intFromFloat(@ceil(r / tile_side));
        const n = @as(usize, g.texels) * g.texels;
        const last: f32 = @floatFromInt(g.texels - 1);
        // In squares round the eye, so that running out of workgroups loses the farthest.
        var ring: i32 = 0;
        while (ring <= rings) : (ring += 1) {
            var tz = cz - ring;
            while (tz <= cz + ring) : (tz += 1) {
                var tx = cx - ring;
                while (tx <= cx + ring) : (tx += if (@abs(tz - cz) == ring) 1 else 2 * ring) {
                    const ox = @as(f32, @floatFromInt(tx)) * tile_side;
                    const oz = @as(f32, @floatFromInt(tz)) * tile_side;
                    // The most blades a square metre near the eye: each layer's density times the highest ramp of the
                    // map texels its bilinear weights read here.
                    const ia: usize = @intFromFloat(std.math.clamp(@floor((ox - u.origin) / u.map_spacing), 0, last));
                    const ib: usize = @intFromFloat(std.math.clamp(@ceil((ox + tile_side - u.origin) / u.map_spacing), 0, last));
                    const ka: usize = @intFromFloat(std.math.clamp(@floor((oz - u.origin) / u.map_spacing), 0, last));
                    const kb: usize = @intFromFloat(std.math.clamp(@ceil((oz + tile_side - u.origin) / u.map_spacing), 0, last));
                    var most: f32 = 0;
                    for (g.growing, 0..) |l, k| {
                        var ramp: u8 = 0;
                        for (ka..kb + 1) |mk| for (ia..ib + 1) |mi| {
                            ramp = @max(ramp, g.ramps[k * n + mk * g.texels + mi]);
                        };
                        most += @as(f32, @floatFromInt(ramp)) / 255 * g.params.layers[l].far[3];
                    }
                    if (most == 0) continue;
                    // The drawn ground's lowest and highest, at the height samples in and around the tile.
                    var lo: f32 = std.math.inf(f32);
                    var hi: f32 = -std.math.inf(f32);
                    var sz = oz - ground.spacing;
                    while (sz <= oz + tile_side + ground.spacing) : (sz += ground.spacing) {
                        var sx = ox - ground.spacing;
                        while (sx <= ox + tile_side + ground.spacing) : (sx += ground.spacing) {
                            const h = ground.height(sx, sz);
                            lo = @min(lo, h);
                            hi = @max(hi, h);
                        }
                    }
                    const box_lo: math.Vec3 = .{ ox - lean, lo, oz - lean };
                    const box_hi: math.Vec3 = .{ ox + tile_side + lean, hi + lean, oz + tile_side + lean };
                    const dist = math.length(std.math.clamp(e, box_lo, box_hi) - e);
                    if (dist > r or !terrain.boxInFrustum(.{ box_lo, box_hi }, v.planes)) continue;
                    const candidates: u32 = @intFromFloat(@min(@ceil(most * g.params.near / @max(dist, g.params.near) * tile_side * tile_side), 65536));
                    const level = if (levels) |map| map.get(.{ tx, tz }) orelse -std.math.floatMax(f32) else -std.math.floatMax(f32);
                    // A crown or rising ground just upwind shields the blades in this tile.
                    var shelter: f32 = 0;
                    if (g.wind) {
                        const x = ox + 0.5 * tile_side;
                        const z = oz + 0.5 * tile_side;
                        for ([_]f32{ 2, 6, 10 }) |distance| {
                            const wind_x = x - distance * g.params.wind[0];
                            const wind_z = z - distance * g.params.wind[2];
                            const rise = ground.height(wind_x, wind_z) - ground.height(x, z);
                            const ridge = std.math.clamp(rise / distance, 0, 1);
                            const i: usize = @intFromFloat(std.math.clamp(@round((wind_x - u.origin) / u.map_spacing), 0, last));
                            const j: usize = @intFromFloat(std.math.clamp(@round((wind_z - u.origin) / u.map_spacing), 0, last));
                            const cover: f32 = if (g.shelter.len == 0) 0 else @as(f32, @floatFromInt(g.shelter[j * g.texels + i])) / 255;
                            shelter += @max(ridge, cover);
                        }
                    }
                    var first: u32 = 0;
                    while (first < candidates) : (first += chunk) {
                        // shortcut: workgroups past `max_tiles` are left out; raise it if a view ever picks that many.
                        if (g.tiles.items.len == max_tiles) return;
                        g.tiles.appendAssumeCapacity(.{ .origin = .{ ox, oz }, .bank = .{ level, @round(shelter), 0, 0 }, .first = first, .end = @min(first + chunk, candidates) });
                    }
                    g.picked += 1;
                }
            }
        }
    }

    /// Whether this frame draws grass: `prepare` picked tiles.
    pub fn drawn(g: *const Grass) bool {
        return g.tiles.items.len > 0;
    }

    /// The blades, then each level's draw count; reads `args` back if `read` is set.
    pub fn generate(g: *Grass, frame: *gpu.Frame) void {
        var c = frame.beginComputePass();
        c.setPipeline(g.pipelines().gen);
        c.setBindGroup(g.gen_group);
        c.dispatch(@intCast(g.tiles.items.len));
        c.end();
        c = frame.beginComputePass();
        c.setPipeline(g.clamp);
        c.setBindGroup(g.clamp_group);
        c.dispatch(1);
        c.end();
        if (g.read) frame.readBuffer(g.args, 0, 6 * @sizeOf(shared.DrawArgs));
        g.read = false;
    }

    /// Each level's blades as generation counted them, from `args` read back; those past `lists` were dropped.
    pub fn counts(bytes: []const u8) [3]u32 {
        const a = std.mem.bytesAsSlice(shared.DrawArgs, bytes[0 .. 6 * @sizeOf(shared.DrawArgs)]);
        return .{ a[3].instance_count, a[4].instance_count, a[5].instance_count };
    }

    /// The second and third levels' light, after the shadow cascades and the indirect light are drawn.
    pub fn lightBlades(g: *const Grass, frame: *gpu.Frame, weather: bool) void {
        var c = frame.beginComputePass();
        c.setPipeline(if (weather) g.pipelines().weather_light else g.pipelines().light);
        c.setBindGroup(g.light_group);
        c.dispatch((g.params.first[3] - g.params.first[1] + 63) / 64);
        c.end();
    }

    pub fn draw(g: *const Grass, pass: *gpu.RenderPass, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.setIndexBuffer(g.indices);
        for (0..3) |l| pass.drawIndexedIndirect(g.args, l * @sizeOf(shared.DrawArgs));
    }

    /// The contact shadows of the scene in `depth` and `ids`, `size` pixels, into the half-size texture the terrain
    /// and the grass read, which is made again, and their groups with it, when the size changes.
    pub fn drawContact(g: *Grass, d: *gpu.Device, frame: *gpu.Frame, t: *terrain.Terrain, depth: gpu.Texture, ids: gpu.Texture, size: [2]u32, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !void {
        if (g.contact == null or !std.meta.eql(g.contact.?.size, size)) {
            if (g.contact) |c| d.destroyTexture(c.texture);
            const texture = try d.createTexture(.{ .width = (size[0] + 1) / 2, .height = (size[1] + 1) / 2, .format = .rgba8_unorm, .usage = .{ .render_target = true, .sampled = true } });
            g.contact = .{ .texture = texture, .size = size, .group = try d.createBindGroup(g.contact_pipeline, &.{ .{ .buffer = g.view_buffer }, .{ .buffer = g.params_buffer }, .{ .texture = depth }, .{ .texture = ids } }) };
            try t.setContact(d, texture, sky, sky_resources);
            g.group = try g.drawGroup(d, texture, sky, sky_resources);
        } else if (t.ground.contact == 0) try t.setContact(d, g.contact.?.texture, sky, sky_resources);
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = g.contact.?.texture, .clear = .{ 1, 1, 1, 1 } } });
        pass.setPipeline(g.contact_pipeline);
        pass.setBindGroup(g.contact.?.group);
        pass.draw(3, 1);
        pass.end();
    }
};

test "shaders repeat these constants" {
    try shared.expectMirrored("grassgen.slang", .{ .{ "WEIGHT_FROM", weight_from }, .{ "WEIGHT_TO", weight_to }, .{ "TALLEST", tallest } });
}
