//! Grass: blades made every frame on the GPU around the camera from the terrain's height field and the ground
//! layers' weights, for the layers that grow them, and kept nowhere between frames. The CPU picks the tiles of
//! `tile_side` metres near the eye that are in the frustum and grow anything (`prepare`); shaders/grassgen.slang
//! makes each tile's blades into three lists by distance; shaders/grass.slang draws them into the visibility buffer
//! with their own id and shades the pixels they won in the forward pass, as the terrain is drawn. While any tile
//! is near, shaders/contact.slang adds contact shadows in screen space, which the terrain and the grass read.

const std = @import("std");
const gpu = @import("../gpu.zig");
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
    /// Linear base colour.
    colour: [3]f32 = .{ 0.075, 0.13, 0.03 },
};

/// Mirrors `Grass` in shaders/shared.slang.
pub const Params = extern struct {
    layers: [terrain.max_layers]extern struct { colour: [4]f32, far: [4]f32 },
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

/// Mirrors `Tile` in shaders/grassgen.slang.
pub const Tile = extern struct { origin: [2]f32, first: u32, end: u32 };

pub const tile_side = 4;
/// Workgroups a frame at most: a radius of 60 m at 1080 pixels tall picks about 200 tiles in about 500.
pub const max_tiles = 4096;
/// Candidates a workgroup at most, so the nearest tiles' thousands spread over many and none holds the pass up.
const chunk = 512;
/// Most blades each level's list holds, near to far: 16 bytes a blade, 5.2 MB in all.
pub const capacity = [3]u32{ 16 << 10, 64 << 10, 256 << 10 };
/// Segments a blade has at each level, shaders/grass.slang's SEGMENTS.
const segments = [3]u32{ 7, 3, 1 };
/// Blades a drawn instance.
const batch = 16;
/// Metres within which density and width are those of `Blades`; past it density falls as near / d and width grows
/// as d / near, so a blade keeps its width in pixels.
const near = 4;
/// At 1080 pixels tall with a 60 degree field, metres from the eye where grass ends and where blades turn from
/// 7 segments to 3 and from 3 to 1, each scaled by the projection.
const radius = 60;
const lod1 = 6;
const lod2 = 18;
const reference_px = 935.3;
/// shaders/grassgen.slang's WEIGHT_FROM and WEIGHT_TO.
const weight_from = 0.1;
const weight_to = 0.7;
/// The tallest blade, as a share of its layer's mean height: grassgen.slang's clump and blade factors at their highest.
const tallest = 1.3 * 1.3;

pub const Grass = struct {
    /// Off for none, contact shadows with it.
    on: bool = true,
    params: Params,
    /// Per growing layer: its ground layer, and per map texel its weight's ramp (grassgen.slang's `growth`) in 255ths,
    /// rounded up, which bounds a tile's blades.
    growing: []const u8,
    ramps: []const u8,
    texels: u32,
    tallest: f32,
    gen: gpu.ComputePipeline,
    clamp: gpu.ComputePipeline,
    id_pipeline: gpu.RenderPipeline,
    pipeline: gpu.RenderPipeline,
    contact_pipeline: gpu.RenderPipeline,
    params_buffer: gpu.Buffer,
    tile_buffer: gpu.Buffer,
    blades: gpu.Buffer,
    /// A draw a level, then each level's blades as generation counted them, those past its capacity too.
    args: gpu.Buffer,
    indices: gpu.Buffer,
    gen_group: gpu.BindGroup,
    clamp_group: gpu.BindGroup,
    id_group: gpu.BindGroup,
    group: gpu.BindGroup,
    view_buffer: gpu.Buffer,
    /// The contact shadows at the scene's size, and their pass's group, made with the first frame that has tiles.
    contact: ?struct { texture: gpu.Texture, size: [2]u32, group: gpu.BindGroup } = null,
    tiles: std.ArrayList(Tile),
    /// Tiles picked this frame, each over one or more of `tiles`.
    picked: u32 = 0,
    /// Set to read `args` back with the next frame that generates, for `counts`.
    read: bool = false,

    /// The bindings of shaders/grass.slang before the sky's; the id pipeline takes the first `id_bindings`.
    pub const bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .texture };
    pub const id_bindings = 3;
    pub const gen_bindings = [_]gpu.Binding{ .uniform, .storage, .storage, .uniform, .uniform, .storage, .texture, .texture };
    pub const contact_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture };

    /// Null when no layer grows blades. `view_buffer` is the frame's `shared.View`; `sky` and `sky_resources` are
    /// the renderer's, which come last.
    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, t: *const terrain.Terrain, layers: []const terrain.Layer, view_buffer: gpu.Buffer, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !?Grass {
        var growing: std.ArrayList(u8) = .empty;
        defer growing.deinit(allocator);
        var params: Params = .{
            .layers = @splat(.{ .colour = @splat(0), .far = @splat(0) }),
            .sun = @splat(0),
            .first = .{ 0, capacity[0], capacity[0] + capacity[1], capacity[0] + capacity[1] + capacity[2] },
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
            params.layers[i] = .{ .colour = .{ b.colour[0], b.colour[1], b.colour[2], b.height }, .far = .{ m[0], m[1], m[2], b.density } };
            params.density = @max(params.density, b.density);
            high = @max(high, b.height * tallest);
        };
        if (growing.items.len == 0) return null;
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

        const genm = try d.createShaderModule(@embedFile("shaders/grassgen"));
        const drawm = try d.createShaderModule(@embedFile("shaders/grass"));
        const contactm = try d.createShaderModule(@embedFile("shaders/contact"));
        var g: Grass = .{
            .params = params,
            .growing = try allocator.dupe(u8, growing.items),
            .ramps = ramps,
            .texels = texels,
            .tallest = high,
            .gen = try d.createComputePipeline(.{ .module = genm, .entry = "cs_main", .workgroup_size = 64, .bindings = &gen_bindings }),
            .clamp = try d.createComputePipeline(.{ .module = genm, .entry = "cs_clamp", .workgroup_size = 64, .bindings = gen_bindings[0..3] }),
            .id_pipeline = try d.createRenderPipeline(.{
                .module = drawm,
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_id",
                .color_format = .r32_uint,
                .depth = .{ .compare = .greater, .write = true },
                .cull_mode = .none,
                .bindings = bindings[0..id_bindings],
            }),
            .pipeline = try d.createRenderPipeline(.{
                .module = drawm,
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                // Over the depth the id pipeline left, from the same vertex shader.
                .depth = .{ .compare = .greater_equal, .write = false },
                .cull_mode = .none,
                .bindings = &(bindings ++ sky),
            }),
            .contact_pipeline = try d.createRenderPipeline(.{ .module = contactm, .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba8_unorm, .cull_mode = .none, .bindings = &contact_bindings }),
            .params_buffer = try d.createBuffer(.{ .size = @sizeOf(Params), .usage = .{ .uniform = true, .copy_dst = true } }),
            .tile_buffer = try d.createBuffer(.{ .size = max_tiles * @sizeOf(Tile), .usage = .{ .storage = true, .copy_dst = true } }),
            // Copied out only by the self-test.
            .blades = try d.createBuffer(.{ .size = @as(u64, params.first[3]) * 16, .usage = .{ .storage = true, .copy_src = true } }),
            .args = try d.createBuffer(.{ .size = 6 * @sizeOf(shared.DrawArgs), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } }),
            .indices = undefined,
            .gen_group = undefined,
            .clamp_group = undefined,
            .id_group = undefined,
            .group = undefined,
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
            .{ .buffer = g.params_buffer }, .{ .buffer = g.blades },      .{ .buffer = g.args },     .{ .buffer = view_buffer },
            .{ .buffer = t.uniform_buffer }, .{ .buffer = g.tile_buffer }, .{ .texture = t.heights }, .{ .texture = t.weights },
        };
        g.gen_group = try d.createBindGroup(g.gen, &gen);
        g.clamp_group = try d.createBindGroup(g.clamp, gen[0..3]);
        g.id_group = try d.createBindGroup(g.id_pipeline, &.{ .{ .buffer = view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = g.blades } });
        g.group = try d.createBindGroup(g.pipeline, &([_]gpu.Resource{ .{ .buffer = view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = g.blades }, .{ .texture = t.contact } } ++ sky_resources));
        return g;
    }

    pub fn deinit(g: *Grass, allocator: std.mem.Allocator) void {
        g.tiles.deinit(allocator);
        allocator.free(g.ramps);
        allocator.free(g.growing);
    }

    /// Picks the tiles near `v`'s eye that are in its frustum and grow anything, and writes what generation reads.
    pub fn prepare(g: *Grass, d: *gpu.Device, t: *const terrain.Terrain, v: lod.View, sun: math.Vec3) void {
        g.tiles.clearRetainingCapacity();
        g.picked = 0;
        const scale = v.proj_px / reference_px;
        g.params.radius = radius * scale;
        g.params.lod1 = lod1 * scale;
        g.params.lod2 = lod2 * scale;
        g.params.sun = .{ sun[0], sun[1], sun[2], 0 };
        if (g.on) g.pick(t, v);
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

    fn pick(g: *Grass, t: *const terrain.Terrain, v: lod.View) void {
        const ground = t.selection.ground;
        const u = t.selection.uniform;
        const e = v.eye;
        const r = g.params.radius;
        const lean = g.tallest;
        const x0: i32 = @intFromFloat(@floor((e[0] - r) / tile_side));
        const x1: i32 = @intFromFloat(@floor((e[0] + r) / tile_side));
        const z0: i32 = @intFromFloat(@floor((e[2] - r) / tile_side));
        const z1: i32 = @intFromFloat(@floor((e[2] + r) / tile_side));
        const n = @as(usize, g.texels) * g.texels;
        const last: f32 = @floatFromInt(g.texels - 1);
        var tz = z0;
        while (tz <= z1) : (tz += 1) {
            var tx = x0;
            while (tx <= x1) : (tx += 1) {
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
                if (dist > r or !boxInFrustum(.{ box_lo, box_hi }, v.planes)) continue;
                const candidates: u32 = @intFromFloat(@min(@ceil(most * near / @max(dist, near) * tile_side * tile_side), 65536));
                var first: u32 = 0;
                while (first < candidates) : (first += chunk) {
                    // shortcut: workgroups past `max_tiles` are left out, nearest or not; sort by distance if a view ever picks that many.
                    if (g.tiles.items.len == max_tiles) return;
                    g.tiles.appendAssumeCapacity(.{ .origin = .{ ox, oz }, .first = first, .end = @min(first + chunk, candidates) });
                }
                g.picked += 1;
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
        c.setPipeline(g.gen);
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

    /// Each level's blades as generation counted them, from `args` read back; those past `capacity` were dropped.
    pub fn counts(bytes: []const u8) [3]u32 {
        const a = std.mem.bytesAsSlice(shared.DrawArgs, bytes[0 .. 6 * @sizeOf(shared.DrawArgs)]);
        return .{ a[3].instance_count, a[4].instance_count, a[5].instance_count };
    }

    pub fn draw(g: *const Grass, pass: *gpu.RenderPass, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
        pass.setPipeline(pipeline);
        pass.setBindGroup(group);
        pass.setIndexBuffer(g.indices);
        for (0..3) |l| pass.drawIndexedIndirect(g.args, l * @sizeOf(shared.DrawArgs));
    }

    /// The contact shadows of the scene in `depth` and `ids`, `size` pixels, into the texture the terrain and the
    /// grass read, which is made again, and their groups with it, when the size changes.
    pub fn drawContact(g: *Grass, d: *gpu.Device, frame: *gpu.Frame, t: *terrain.Terrain, depth: gpu.Texture, ids: gpu.Texture, size: [2]u32, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !void {
        if (g.contact == null or !std.meta.eql(g.contact.?.size, size)) {
            if (g.contact) |c| d.destroyTexture(c.texture);
            const texture = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba8_unorm, .usage = .{ .render_target = true, .sampled = true } });
            g.contact = .{ .texture = texture, .size = size, .group = try d.createBindGroup(g.contact_pipeline, &.{ .{ .buffer = g.view_buffer }, .{ .buffer = g.params_buffer }, .{ .texture = depth }, .{ .texture = ids } }) };
            try t.setContact(d, texture, sky, sky_resources);
            g.group = try d.createBindGroup(g.pipeline, &([_]gpu.Resource{ .{ .buffer = g.view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = g.blades }, .{ .texture = texture } } ++ sky_resources));
        } else if (t.ground.contact == 0) try t.setContact(d, g.contact.?.texture, sky, sky_resources);
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = g.contact.?.texture, .clear = .{ 1, 1, 1, 1 } } });
        pass.setPipeline(g.contact_pipeline);
        pass.setBindGroup(g.contact.?.group);
        pass.draw(3, 1);
        pass.end();
    }
};

fn boxInFrustum(b: [2]math.Vec3, planes: [6]math.Vec4) bool {
    for (planes) |p| {
        const corner: math.Vec3 = .{ if (p[0] >= 0) b[1][0] else b[0][0], if (p[1] >= 0) b[1][1] else b[0][1], if (p[2] >= 0) b[1][2] else b[0][2] };
        if (math.dot(math.xyz(p), corner) + p[3] < 0) return false;
    }
    return true;
}
