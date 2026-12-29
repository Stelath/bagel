//! TRIAL (milestone 11, throwaway): grass blades generated every frame on the GPU around the camera from the
//! terrain's height field and one ground layer's weights (shaders/grassgen.slang), drawn either into the visibility
//! buffer with an id and shaded by a second draw over the pixels they won (`.vis`), or shaded forward after the
//! resolve (`.forward`); contact shadows in screen space for the terrain and grass (shaders/contact.slang).

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const lod = @import("lod.zig");
const Terrain = @import("terrain.zig").Terrain;

pub const Mode = enum { off, vis, forward };

pub const Settings = struct {
    mode: Mode = .off,
    /// Blades per square metre within `near`.
    density: f32 = 400,
    /// 0: density falls as 1/d past `near`, width grows as d; 1: density as 1/d^2, width as d; 2: constant.
    rule: u32 = 0,
    radius: f32 = 60,
    /// Contact shadow steps, 0 for none.
    contact_steps: u32 = 0,
    contact_len: f32 = 0.5,
    near: f32 = 4,
    /// Blades per drawn instance.
    batch: u32 = 1,
};

/// Mirrors GrassParams in shaders/grassgen.slang, grass.slang and contact.slang.
pub const Params = extern struct {
    colour: [4]f32,
    far_colour: [4]f32,
    sun: [4]f32,
    tile: f32,
    density: f32,
    near: f32,
    radius: f32,
    fade: f32,
    height: f32,
    width: f32,
    lod1: f32,
    lod2: f32,
    rule: u32,
    layer: u32,
    capacity: u32,
    tiles: u32,
    shadow_len: f32,
    shadow_steps: u32,
    batch: u32 = 1,
};

pub const DrawArgsAlias = shared.DrawArgs;
const Tile = extern struct { origin: [2]f32, candidates: u32, seed: u32 };
const Lod = extern struct { base: u32, segments: u32, _p: [2]u32 = @splat(0) };

const tile_side = 4;
const max_tiles = 4096;
/// Blades each LOD list holds.
pub const capacity = 1 << 19;
const segments = [3]u32{ 7, 3, 1 };
const max_batch = 32;
/// The ground layer that grows grass: the forest sample's meadow.
const layer = 1;

pub const Grass = struct {
    settings: Settings = .{},
    params: Params,
    gen: gpu.ComputePipeline,
    clamp: gpu.ComputePipeline,
    id_pipeline: gpu.RenderPipeline,
    pipeline: gpu.RenderPipeline,
    forward_pipeline: gpu.RenderPipeline,
    contact_pipeline: gpu.RenderPipeline,
    params_buffer: gpu.Buffer,
    tile_buffer: gpu.Buffer,
    blades: gpu.Buffer,
    args: gpu.Buffer,
    indices: gpu.Buffer,
    first_index: [3]u32,
    lod_buffers: [3]gpu.Buffer,
    gen_group: gpu.BindGroup,
    id_groups: [3]gpu.BindGroup,
    groups: [3]gpu.BindGroup = undefined,
    forward_groups: [3]gpu.BindGroup = undefined,
    contact_group: ?gpu.BindGroup = null,
    contact: ?gpu.Texture = null,
    contact_size: [2]u32 = .{ 0, 0 },
    tiles: std.ArrayList(Tile) = .empty,
    /// Set to read the blade counts back with the next frame.
    read: bool = false,
    counts: ?[3]u32 = null,

    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, t: *const Terrain, view_buffer: gpu.Buffer, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !Grass {
        const genm = try d.createShaderModule(@embedFile("shaders/grassgen"));
        const drawm = try d.createShaderModule(@embedFile("shaders/grass"));
        const contactm = try d.createShaderModule(@embedFile("shaders/contact"));
        const gen_bindings = [_]gpu.Binding{ .uniform, .uniform, .uniform, .storage, .texture, .texture, .sampler, .storage, .storage };
        const draw_bindings = [_]gpu.Binding{ .uniform, .uniform, .uniform, .storage, .texture } ++ sky;
        var g: Grass = .{
            .params = undefined,
            .gen = try d.createComputePipeline(.{ .module = genm, .entry = "cs_main", .workgroup_size = 64, .bindings = &gen_bindings }),
            .clamp = try d.createComputePipeline(.{ .module = genm, .entry = "cs_clamp", .workgroup_size = 64, .bindings = &gen_bindings }),
            .id_pipeline = try d.createRenderPipeline(.{ .module = drawm, .vertex_entry = "vs_main", .fragment_entry = "fs_id", .color_format = .r32_uint, .depth = .{ .compare = .greater, .write = true }, .cull_mode = .none, .bindings = draw_bindings[0..4] }),
            .pipeline = try d.createRenderPipeline(.{ .module = drawm, .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .depth = .{ .compare = .greater_equal, .write = false }, .cull_mode = .none, .bindings = &draw_bindings }),
            .forward_pipeline = try d.createRenderPipeline(.{ .module = drawm, .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba16_float, .depth = .{ .compare = .greater, .write = true }, .cull_mode = .none, .bindings = &draw_bindings }),
            .contact_pipeline = try d.createRenderPipeline(.{ .module = contactm, .vertex_entry = "vs_main", .fragment_entry = "fs_main", .color_format = .rgba8_unorm, .cull_mode = .none, .bindings = &.{ .uniform, .uniform, .texture, .texture } }),
            .params_buffer = try d.createBuffer(.{ .size = @sizeOf(Params), .usage = .{ .uniform = true, .copy_dst = true } }),
            .tile_buffer = try d.createBuffer(.{ .size = max_tiles * @sizeOf(Tile), .usage = .{ .storage = true, .copy_dst = true } }),
            .blades = try d.createBuffer(.{ .size = 3 * capacity * 32, .usage = .{ .storage = true } }),
            .args = try d.createBuffer(.{ .size = 6 * @sizeOf(shared.DrawArgs), .usage = .{ .storage = true, .indirect = true, .copy_src = true, .copy_dst = true } }),
            .indices = undefined,
            .first_index = undefined,
            .lod_buffers = undefined,
            .gen_group = undefined,
            .id_groups = undefined,
        };
        g.tiles = try .initCapacity(allocator, max_tiles);
        // A strip per LOD: two triangles a segment, the last a single triangle to the tip vertex 2s.
        var idx: std.ArrayList(u32) = .empty;
        defer idx.deinit(allocator);
        for (segments, 0..) |s, l| {
            g.first_index[l] = @intCast(idx.items.len);
            for (0..max_batch) |k_| for (0..s) |r_| {
                const r: u32 = @intCast(r_);
                const o: u32 = @as(u32, @intCast(k_)) * (2 * s + 1);
                if (r + 1 < s) try idx.appendSlice(allocator, &.{ o + 2 * r, o + 2 * r + 1, o + 2 * r + 2, o + 2 * r + 1, o + 2 * r + 3, o + 2 * r + 2 }) else try idx.appendSlice(allocator, &.{ o + 2 * r, o + 2 * r + 1, o + 2 * s });
            };
        }
        g.indices = try d.createBuffer(.{ .size = idx.items.len * 4, .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(g.indices, 0, std.mem.sliceAsBytes(idx.items));
        const tr = t.resources();
        g.gen_group = try d.createBindGroup(g.gen, &.{ .{ .buffer = view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = tr[1].buffer }, .{ .buffer = g.tile_buffer }, .{ .texture = t.heights }, .{ .texture = t.weights }, .{ .sampler = t.sampler }, .{ .buffer = g.blades }, .{ .buffer = g.args } });
        for (&g.lod_buffers, &g.id_groups, 0..) |*b, *ig, l| {
            b.* = try d.createBuffer(.{ .size = @sizeOf(Lod), .usage = .{ .uniform = true, .copy_dst = true } });
            d.writeBuffer(b.*, 0, std.mem.asBytes(&Lod{ .base = @intCast(l * capacity), .segments = segments[l] }));
            ig.* = try d.createBindGroup(g.id_pipeline, &.{ .{ .buffer = view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = b.* }, .{ .buffer = g.blades } });
        }
        try g.buildGroups(d, t, view_buffer, sky, sky_resources);
        return g;
    }

    fn buildGroups(g: *Grass, d: *gpu.Device, t: *const Terrain, view_buffer: gpu.Buffer, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !void {
        const tex = g.contact orelse t.contact;
        for (&g.groups, &g.forward_groups, g.lod_buffers) |*gr, *fg, b| {
            const res = [_]gpu.Resource{ .{ .buffer = view_buffer }, .{ .buffer = g.params_buffer }, .{ .buffer = b }, .{ .buffer = g.blades }, .{ .texture = tex } } ++ sky_resources;
            gr.* = try d.createBindGroup(g.pipeline, &res);
            fg.* = try d.createBindGroup(g.forward_pipeline, &res);
        }
    }

    /// The contact target at `size`, its pass's group, and the terrain's and grass's groups reading it.
    pub fn ensureContact(g: *Grass, d: *gpu.Device, t: *Terrain, view_buffer: gpu.Buffer, depth: gpu.Texture, ids: gpu.Texture, size: [2]u32, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !void {
        if (g.contact != null and std.meta.eql(g.contact_size, size)) return;
        g.contact = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba8_unorm, .usage = .{ .render_target = true, .sampled = true } });
        g.contact_size = size;
        g.contact_group = try d.createBindGroup(g.contact_pipeline, &.{ .{ .buffer = view_buffer }, .{ .buffer = g.params_buffer }, .{ .texture = depth }, .{ .texture = ids } });
        try t.setContact(d, g.contact.?, sky, sky_resources);
        try g.buildGroups(d, t, view_buffer, sky, sky_resources);
    }

    pub fn on(g: *const Grass) bool {
        return g.settings.mode != .off;
    }

    /// Picks the tiles near `v`'s eye in its frustum and writes what generation reads.
    pub fn prepare(g: *Grass, d: *gpu.Device, t: *const Terrain, v: lod.View, sun: math.Vec3) void {
        const s = g.settings;
        const ground = t.selection.ground;
        g.params = .{
            .colour = .{ 0.075, 0.13, 0.03, 0 },
            .far_colour = t.ground.mean[layer],
            .sun = .{ sun[0], sun[1], sun[2], 0 },
            .tile = tile_side,
            .density = s.density,
            .near = s.near,
            .radius = s.radius,
            .fade = 0.25 * s.radius,
            .height = 0.35,
            .width = 0.012,
            .lod1 = 6,
            .lod2 = 18,
            .rule = s.rule,
            .layer = layer,
            .capacity = capacity,
            .tiles = 0,
            .shadow_len = s.contact_len,
            .shadow_steps = s.contact_steps,
            .batch = @min(s.batch, max_batch),
        };
        g.tiles.clearRetainingCapacity();
        const e = v.eye;
        const r = s.radius;
        const x0: i32 = @intFromFloat(@floor((e[0] - r) / tile_side));
        const x1: i32 = @intFromFloat(@floor((e[0] + r) / tile_side));
        const z0: i32 = @intFromFloat(@floor((e[2] - r) / tile_side));
        const z1: i32 = @intFromFloat(@floor((e[2] + r) / tile_side));
        var tz = z0;
        while (tz <= z1) : (tz += 1) {
            var tx = x0;
            while (tx <= x1) : (tx += 1) {
                const ox = @as(f32, @floatFromInt(tx)) * tile_side;
                const oz = @as(f32, @floatFromInt(tz)) * tile_side;
                const h = ground.height(ox + tile_side / 2, oz + tile_side / 2);
                const lo: math.Vec3 = .{ ox, h - 3, oz };
                const hi: math.Vec3 = .{ ox + tile_side, h + 3, oz + tile_side };
                const c = std.math.clamp(e, lo, hi) - e;
                const dist = math.length(c);
                if (dist > r) continue;
                if (!boxInFrustum(.{ lo, hi }, v.planes)) continue;
                if (g.tiles.items.len == max_tiles) break;
                const n = @max(dist, s.near);
                const dens = switch (s.rule) {
                    0 => s.density * s.near / n,
                    1 => s.density * (s.near / n) * (s.near / n),
                    else => s.density,
                };
                const seed = @as(u32, @bitCast(tx)) *% 73856093 ^ @as(u32, @bitCast(tz)) *% 19349663;
                g.tiles.appendAssumeCapacity(.{ .origin = .{ ox, oz }, .candidates = @min(65536, @as(u32, @intFromFloat(@ceil(dens * tile_side * tile_side)))), .seed = seed });
            }
        }
        g.params.tiles = @intCast(g.tiles.items.len);
        d.writeBuffer(g.params_buffer, 0, std.mem.asBytes(&g.params));
        if (g.tiles.items.len > 0) d.writeBuffer(g.tile_buffer, 0, std.mem.sliceAsBytes(g.tiles.items));
        var args: [6]shared.DrawArgs = undefined;
        for (&args, 0..) |*a, i| a.* = .{ .index_count = 3 * (2 * segments[i % 3] - 1) * g.params.batch, .instance_count = 0, .first_index = g.first_index[i % 3] };
        d.writeBuffer(g.args, 0, std.mem.asBytes(&args));
    }

    pub fn generate(g: *const Grass, frame: *gpu.Frame) void {
        if (g.tiles.items.len == 0) return;
        var c = frame.beginComputePass();
        c.setPipeline(g.gen);
        c.setBindGroup(g.gen_group);
        c.dispatch(@intCast(g.tiles.items.len));
        c.end();
        c = frame.beginComputePass();
        c.setPipeline(g.clamp);
        c.setBindGroup(g.gen_group);
        c.dispatch(1);
        c.end();
    }

    pub fn drawIds(g: *const Grass, pass: *gpu.RenderPass) void {
        pass.setIndexBuffer(g.indices);
        for (g.id_groups, 0..) |group, l| {
            pass.setPipeline(g.id_pipeline);
            pass.setBindGroup(group);
            pass.drawIndexedIndirect(g.args, l * @sizeOf(shared.DrawArgs));
        }
    }

    pub fn drawShaded(g: *const Grass, pass: *gpu.RenderPass) void {
        const forward = g.settings.mode == .forward;
        pass.setIndexBuffer(g.indices);
        for (if (forward) g.forward_groups else g.groups, 0..) |group, l| {
            pass.setPipeline(if (forward) g.forward_pipeline else g.pipeline);
            pass.setBindGroup(group);
            pass.drawIndexedIndirect(g.args, l * @sizeOf(shared.DrawArgs));
        }
    }

    pub fn drawContact(g: *const Grass, frame: *gpu.Frame) void {
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = g.contact.?, .clear = .{ 1, 1, 1, 1 } } });
        pass.setPipeline(g.contact_pipeline);
        pass.setBindGroup(g.contact_group.?);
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
