const std = @import("std");
const bagel = @import("bagel");
const math = @import("math");
const format = @import("world_format");
const gpu = bagel.gpu;
const Shading = bagel.Shading;
const terrain = @import("terrain.zig");

pub const Blades = struct {
    density: f32 = 400,
    height: f32 = 0.35,
    rosettes: bool = false,
    mixed: bool = false,
    colour: [3]f32 = .{ 0.075, 0.13, 0.03 },
    /// Cereal: stems of one height with a bearded ear on top, over few leaves.
    ears: ?Ears = null,

    pub const Ears = struct { long: f32 = 0.17, colour: [3]f32 = .{ 0.2, 0.28, 0.07 } };
};

pub const Params = extern struct {
    layers: [terrain.max_layers]extern struct { colour: [4]f32, far: [4]f32, flowers: [4]f32 = @splat(0), ears: [4]f32 = @splat(0) },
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
};

pub const Tile = extern struct { origin: [2]f32, first: u32, end: u32, bank: [4]f32 };

pub const tile_side = format.stream_level_side;
pub const max_tiles = 8192;
const chunk = 512;
pub const capacity = [3]u32{ 33 << 10, 80 << 10, 396 << 10 };
const segments = [3]u32{ 7, 3, 1 };
const batch = 16;
const near = 5;
const radius = 60;
const lod1 = 6;
const lod2 = 18;
const reference_px = 935.3;
const weight_from = 0.1;
const weight_to = 0.7;
const tallest = 3.7;

fn offsets(scale: f32) [4]u32 {
    var first: [4]u32 = @splat(0);
    const s = std.math.clamp(scale, 1, 2);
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
    on: bool = true,
    range_scale: f32 = 1,
    shelter: []u8 = &.{},
    params: Params,
    growing: []const u8,
    ramps: []const u8,
    texels: u32,
    tallest: f32,
    clamp: gpu.ComputePipeline,
    contact_pipeline: gpu.RenderPipeline,
    still: Pipelines,
    windy: ?Pipelines = null,
    wind: bool = false,
    params_buffer: gpu.Buffer,
    tile_buffer: gpu.Buffer,
    blades: gpu.Buffer,
    light: gpu.Buffer,
    args: gpu.Buffer,
    indices: gpu.Buffer,
    gen_group: gpu.BindGroup,
    clamp_group: gpu.BindGroup,
    id_group: gpu.BindGroup,
    bound: ?struct { draw: gpu.BindGroup, light: gpu.BindGroup } = null,
    view_buffer: gpu.Buffer,
    contact: ?struct { texture: gpu.Texture, renewed: u32, group: gpu.BindGroup } = null,
    tiles: std.ArrayList(Tile),
    picked: u32 = 0,
    read: bool = false,

    pub const Pipelines = struct {
        gen: gpu.ComputePipeline,
        id: gpu.RenderPipeline,
        draw: Shading,
        weather_draw: Shading,
        light: gpu.ComputePipeline,
        weather_light: gpu.ComputePipeline,
    };

    pub const bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .texture };
    pub const id_bindings = 4;
    pub const light_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .storage, .storage };
    pub const gen_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .uniform, .uniform, .storage, .texture, .texture };
    pub const contact_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture };

    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, t: *const terrain.Terrain, layers: []const terrain.Layer, view_buffer: gpu.Buffer) !?Grass {
        var growing: std.ArrayList(u8) = .empty;
        defer growing.deinit(allocator);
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
            if (b.ears) |e| params.layers[i].ears = .{ e.colour[0], e.colour[1], e.colour[2], e.long };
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
        const still = try makePipelines(d, "");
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
            .blades = try d.createBuffer(.{ .size = @as(u64, first[3]) * 16, .usage = .{ .storage = true, .copy_src = true } }),
            .light = try d.createBuffer(.{ .size = @as(u64, first[3] - first[1]) * 16, .usage = .{ .storage = true } }),
            .args = try d.createBuffer(.{ .size = 6 * @sizeOf(bagel.DrawArgs), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } }),
            .indices = undefined,
            .gen_group = undefined,
            .clamp_group = undefined,
            .id_group = undefined,
            .view_buffer = view_buffer,
            .tiles = try .initCapacity(allocator, max_tiles),
        };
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
        return g;
    }

    pub fn bind(g: *Grass, d: *gpu.Device, contact: gpu.Texture, light: bagel.Lighting) !void {
        if (g.bound != null) return;
        const own = [_]gpu.Resource{ .{ .buffer = g.view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = g.blades } };
        g.bound = .{
            .draw = try d.createBindGroup(g.still.draw.light, &(own ++ [_]gpu.Resource{ .{ .buffer = g.light }, .{ .texture = contact } } ++ light.resources())),
            .light = try d.createBindGroup(g.still.light, &(own ++ [_]gpu.Resource{ .{ .buffer = g.args }, .{ .buffer = g.light } } ++ light.resources())),
        };
    }

    pub fn makePipelines(d: *gpu.Device, comptime wind: []const u8) !Pipelines {
        const drawm = try d.createShaderModule(@embedFile("shaders/grass" ++ wind));
        const forward: gpu.RenderPipelineDesc = .{
            .module = drawm,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .none,
            .bindings = &(bindings ++ bagel.light_bindings),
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
            .draw = try .with(d, forward, @embedFile("shaders/grass" ++ wind), if (Shading.guides) @embedFile("shaders/grass" ++ wind ++ "_raw") else ""),
            .weather_draw = try .with(d, forward, @embedFile("shaders/grass_weather" ++ wind), if (Shading.guides) @embedFile("shaders/grass_weather" ++ wind ++ "_raw") else ""),
            .light = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grasslight" ++ wind)), .entry = "cs_main", .workgroup_size = 64, .bindings = &(light_bindings ++ bagel.light_bindings) }),
            .weather_light = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/grasslight_weather" ++ wind)), .entry = "cs_main", .workgroup_size = 64, .bindings = &(light_bindings ++ bagel.light_bindings) }),
        };
    }

    pub fn pipelines(g: *const Grass) *const Pipelines {
        return if (g.wind) &g.windy.? else &g.still;
    }

    pub fn lists(g: *const Grass) [3]u32 {
        const f = g.params.first;
        return .{ f[1] - f[0], f[2] - f[1], f[3] - f[2] };
    }

    pub fn setQuality(g: *Grass, quality: bagel.Quality) void {
        g.range_scale = switch (quality) {
            .high => 1.15,
            .fast => 0.75,
            .balanced => 0.9,
            else => 1,
        };
    }

    pub fn deinit(g: *Grass, allocator: std.mem.Allocator) void {
        g.tiles.deinit(allocator);
        allocator.free(g.shelter);
        allocator.free(g.ramps);
        allocator.free(g.growing);
    }

    pub fn takeShelter(g: *Grass, allocator: std.mem.Allocator, shape: []const u8) !void {
        const shelter = try allocator.alloc(u8, @as(usize, g.texels) * g.texels);
        allocator.free(g.shelter);
        g.shelter = shelter;
        for (shelter, 0..) |*v, i| v.* = format.canopyCover(shape, g.texels, i);
    }

    pub fn prepare(g: *Grass, d: *gpu.Device, t: *const terrain.Terrain, v: bagel.LodView, sun: math.Vec3, w: bagel.Wind, levels: *const format.StreamLevels) !void {
        g.tiles.clearRetainingCapacity();
        g.picked = 0;
        const scale = @min(2, v.proj_px / reference_px);
        g.params.first = offsets(scale);
        g.params.radius = radius * @min(scale, 1) * std.math.clamp(g.range_scale, 0.5, 2.6);
        g.params.near = near * @max(scale, 1);
        g.params.lod1 = lod1 * scale;
        g.params.lod2 = lod2 * scale;
        g.params.sun = .{ sun[0], sun[1], sun[2], for (g.params.layers) |l| {
            if (l.flowers[3] > 0 or l.ears[3] > 0) break 1;
        } else 0 };
        g.wind = w.field[1] > 0;
        if (g.wind and g.windy == null) g.windy = try makePipelines(d, "_wind");
        if (g.on) g.pick(t, v, w.field, levels);
        d.writeBuffer(g.params_buffer, 0, std.mem.asBytes(&g.params));
        if (g.tiles.items.len == 0) return;
        d.writeBuffer(g.tile_buffer, 0, std.mem.sliceAsBytes(g.tiles.items));
        var args: [6]bagel.DrawArgs = undefined;
        for (&args, 0..) |*a, i| a.* = .{ .index_count = 3 * (2 * segments[i % 3] - 1) * batch, .instance_count = 0, .first_index = firstIndex(i % 3) };
        d.writeBuffer(g.args, 0, std.mem.asBytes(&args));
    }

    fn firstIndex(level: usize) u32 {
        var first: u32 = 0;
        for (segments[0..level]) |s| first += 3 * (2 * s - 1) * batch;
        return first;
    }

    fn pick(g: *Grass, t: *const terrain.Terrain, v: bagel.LodView, wind: [4]f32, levels: *const format.StreamLevels) void {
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
        var ring: i32 = 0;
        while (ring <= rings) : (ring += 1) {
            var tz = cz - ring;
            while (tz <= cz + ring) : (tz += 1) {
                var tx = cx - ring;
                while (tx <= cx + ring) : (tx += if (@abs(tz - cz) == ring) 1 else 2 * ring) {
                    const ox = @as(f32, @floatFromInt(tx)) * tile_side;
                    const oz = @as(f32, @floatFromInt(tz)) * tile_side;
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
                    const level = levels.get(.{ tx, tz }) orelse -std.math.floatMax(f32);
                    var shelter: f32 = 0;
                    if (g.wind) {
                        const x = ox + 0.5 * tile_side;
                        const z = oz + 0.5 * tile_side;
                        for ([_]f32{ 2, 6, 10 }) |distance| {
                            const wind_x = x - distance * wind[0];
                            const wind_z = z - distance * wind[2];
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
                        if (g.tiles.items.len == max_tiles) return;
                        g.tiles.appendAssumeCapacity(.{ .origin = .{ ox, oz }, .bank = .{ level, @round(shelter), 0, 0 }, .first = first, .end = @min(first + chunk, candidates) });
                    }
                    g.picked += 1;
                }
            }
        }
    }

    pub fn drawn(g: *const Grass) bool {
        return g.tiles.items.len > 0;
    }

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
        if (g.read) frame.readBuffer(g.args, 0, 6 * @sizeOf(bagel.DrawArgs));
        g.read = false;
    }

    pub fn counts(bytes: []const u8) [3]u32 {
        const a = std.mem.bytesAsSlice(bagel.DrawArgs, bytes[0 .. 6 * @sizeOf(bagel.DrawArgs)]);
        return .{ a[3].instance_count, a[4].instance_count, a[5].instance_count };
    }

    pub fn lightBlades(g: *const Grass, frame: *gpu.Frame, weather: bool) void {
        var c = frame.beginComputePass();
        c.setPipeline(if (weather) g.pipelines().weather_light else g.pipelines().light);
        c.setBindGroup(g.bound.?.light);
        c.dispatch((g.params.first[3] - g.params.first[1] + 63) / 64);
        c.end();
    }

    pub fn draw(g: *const Grass, pass: *gpu.RenderPass, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.setIndexBuffer(g.indices);
        for (0..3) |l| pass.drawIndexedIndirect(g.args, l * @sizeOf(bagel.DrawArgs));
    }

    pub fn drawContact(g: *Grass, s: *const bagel.Stage, t: *terrain.Terrain, seen: bagel.Seen) !void {
        const d = s.device;
        const size = s.size;
        if (g.contact == null or g.contact.?.renewed != s.renewed) {
            if (g.contact) |c| d.destroyTexture(c.texture);
            const texture = try d.createTexture(.{ .width = (size[0] + 1) / 2, .height = (size[1] + 1) / 2, .format = .rgba8_unorm, .usage = .{ .render_target = true, .sampled = true } });
            g.contact = .{ .texture = texture, .renewed = s.renewed, .group = try d.createBindGroup(g.contact_pipeline, &.{ .{ .buffer = g.view_buffer }, .{ .buffer = g.params_buffer }, .{ .texture = seen.depth }, .{ .texture = seen.ids } }) };
            g.bound = null;
        }
        t.setContact(d, g.contact.?.texture);
        s.passes.label("contact");
        var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = g.contact.?.texture, .clear = .{ 1, 1, 1, 1 } } });
        pass.setPipeline(g.contact_pipeline);
        pass.setBindGroup(g.contact.?.group);
        pass.draw(3, 1);
        pass.end();
    }
};

test "shaders repeat these constants" {
    try bagel.expectConstants("grassgen.slang", @embedFile("grassgen.slang"), .{ .{ "WEIGHT_FROM", weight_from }, .{ "WEIGHT_TO", weight_to }, .{ "TALLEST", tallest } });
}

test "layouts match slangc's reflection" {
    inline for (.{ "metal", "spirv", "wgsl" }) |kind| {
        const gen = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/grassgen/" ++ kind), .{});
        defer gen.deinit();
        try bagel.expectLayout(Params, gen.value, "grass");
        try bagel.expectLayout(Tile, gen.value, "tiles");
    }
}
