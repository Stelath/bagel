//! A baked world's canopy: the forest past the hand-over, where instances give way to it (`lod.Far.handover`), drawn
//! as a layer on the terrain from two of the world's maps (src/world/format.zig): no instance, and nothing per
//! instance, past the hand-over's band. The terrain's patches that reach past the hand-over are drawn again at twice
//! its grid, lifted to the crown tops (shaders/canopy.slang), in the visibility pass and again in the forward pass,
//! as the terrain is.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const shared = @import("shared.zig");
const terrain = @import("terrain.zig");

/// The canopy draws twice the terrain's quads a patch side.
const grid = 2 * terrain.grid;

pub const Canopy = struct {
    /// The world's maps with mip chains: the shape (`rgba8_unorm`, half the map spacing) and look (`rgba8_unorm_srgb`).
    shape: gpu.Texture,
    look: gpu.Texture,
    sampler: gpu.Sampler,
    /// The terrain's patches that reach past the hand-over, rewritten each frame.
    patches: std.ArrayList(terrain.Patch),
    patch_buffer: gpu.Buffer,
    args: gpu.Buffer,
    indices: gpu.Buffer,
    /// The highest crown top above the ground, metres.
    top: f32,
    pipeline: gpu.RenderPipeline,
    group: gpu.BindGroup,
    id_pipeline: gpu.RenderPipeline,
    id_group: gpu.BindGroup,

    /// Bindings of shaders/canopy.slang before the sky's; the id pipeline takes the first `id_bindings`.
    pub const bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .texture, .texture, .sampler, .texture };
    pub const id_bindings = 6;

    /// `shape` and `look` are the world's canopy maps as `format.readMap` checks them; `view_buffer` is the frame's
    /// `shared.View`, the hand-over's and the dither's with it.
    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, t: *const terrain.Terrain, view_buffer: gpu.Buffer, shape: []const u8, look: []const u8, comptime sky: anytype, sky_resources: [sky.len]gpu.Resource) !Canopy {
        const texels = t.selection.uniform.map_texels;
        if (shape.len != @as(usize, 16) * texels * texels or look.len != @as(usize, 4) * texels * texels) return error.CanopyMapSize;
        var top: u8 = 0;
        for (0..shape.len / 4) |i| top = @max(top, shape[4 * i]);
        var c: Canopy = .{
            .shape = try mipTexture(d, allocator, shape, 2 * texels, .rgba8_unorm, true),
            .look = try mipTexture(d, allocator, look, texels, .rgba8_unorm_srgb, false),
            .sampler = try d.createSampler(.{ .address_mode = .clamp_to_edge }),
            .patches = try .initCapacity(allocator, terrain.max_patches),
            .patch_buffer = try d.createBuffer(.{ .size = terrain.max_patches * @sizeOf(terrain.Patch), .usage = .{ .storage = true, .copy_dst = true } }),
            .args = try d.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .indirect = true, .copy_dst = true } }),
            .indices = undefined,
            .top = @as(f32, @floatFromInt(top)) * format.canopy_height_unit,
            .pipeline = undefined,
            .group = undefined,
            .id_pipeline = undefined,
            .id_group = undefined,
        };
        errdefer c.patches.deinit(allocator);
        const indices = try allocator.alloc(u32, grid * grid * 6);
        defer allocator.free(indices);
        // As the terrain's: one diagonal everywhere, so a fully morphed patch is the next level's grid.
        for (0..grid) |k| for (0..grid) |i| {
            const a: u32 = @intCast(k * (grid + 1) + i);
            const south = a + grid + 1;
            indices[(k * grid + i) * 6 ..][0..6].* = .{ a, south, south + 1, a, south + 1, a + 1 };
        };
        c.indices = try d.createBuffer(.{ .size = indices.len * 4, .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(c.indices, 0, std.mem.sliceAsBytes(indices));
        const module = try d.createShaderModule(@embedFile("shaders/canopy"));
        c.pipeline = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .back,
            .bindings = &(bindings ++ sky),
        });
        c.id_pipeline = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_id",
            .color_format = .r32_uint,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .back,
            .bindings = bindings[0..id_bindings],
        });
        const own = [bindings.len]gpu.Resource{ .{ .buffer = view_buffer }, .{ .buffer = t.uniform_buffer }, .{ .buffer = c.patch_buffer }, .{ .texture = t.heights }, .{ .texture = c.shape }, .{ .sampler = c.sampler }, .{ .texture = c.look } };
        c.group = try d.createBindGroup(c.pipeline, &(own ++ sky_resources));
        c.id_group = try d.createBindGroup(c.id_pipeline, own[0..id_bindings]);
        return c;
    }

    pub fn deinit(c: *Canopy, allocator: std.mem.Allocator) void {
        c.patches.deinit(allocator);
    }

    /// After `Terrain.prepare`: of its patches, those with a point farther than `handover` from `eye`.
    pub fn prepare(c: *Canopy, d: *gpu.Device, t: *const terrain.Terrain, eye: math.Vec3, handover: f32) void {
        c.patches.clearRetainingCapacity();
        const u = t.selection.uniform;
        const dy = @max(@abs(eye[1] - u.low), @abs(eye[1] - u.high - c.top));
        for (t.selection.patches.items) |p| {
            const dx = @max(@abs(eye[0] - p.origin[0]), @abs(eye[0] - p.origin[0] - p.size));
            const dz = @max(@abs(eye[2] - p.origin[1]), @abs(eye[2] - p.origin[1] - p.size));
            if (dx * dx + dy * dy + dz * dz > handover * handover) c.patches.appendAssumeCapacity(p);
        }
        if (c.patches.items.len > 0) d.writeBuffer(c.patch_buffer, 0, std.mem.sliceAsBytes(c.patches.items));
        d.writeBuffer(c.args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = grid * grid * 6, .instance_count = @intCast(c.patches.items.len) }));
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

/// A square `rgba8` texture of `side` texels from `texels`, with a mip chain of 2x2 averages; with `shape`, red, the
/// crown tops, takes the 2x2's highest instead.
fn mipTexture(d: *gpu.Device, allocator: std.mem.Allocator, texels: []const u8, side: u32, texture_format: gpu.TextureFormat, shape: bool) !gpu.Texture {
    const levels = std.math.log2_int(u32, side) + 1;
    const texture = try d.createTexture(.{ .width = side, .height = side, .mip_levels = levels, .format = texture_format, .usage = .{ .sampled = true, .copy_dst = true } });
    const work = try allocator.dupe(u8, texels);
    defer allocator.free(work);
    const t = std.mem.bytesAsSlice([4]u8, work);
    var s: usize = side;
    for (0..levels) |level| {
        d.writeTexture(texture, @intCast(level), 0, work[0 .. s * s * 4]);
        // Halved in place: each texel of the next level only reads texels at or after its own index.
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
            // Far forest's outline against the sky is its tallest crowns', not the mean.
            if (shape) out[0] = top;
        };
        s = half;
    }
    return texture;
}
