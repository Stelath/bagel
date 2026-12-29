//! TRIAL (milestone 13, throwaway): the stream's water surface. A ribbon built on the CPU from the world's
//! `stream.bin` and its ground, drawn after the opaque scene is shaded into a copy of the scene target, reading the
//! scene's colour and depth (shaders/water.slang).

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const lod = @import("lod.zig");
const shared = @import("shared.zig");

/// Water stands this far over the bed, unless a bank is lower.
pub const depth: f32 = 0.3;
/// Below the lower bank crest by this much.
const freeboard: f32 = 0.04;
/// The ribbon reaches out to where the ground is this far over the water, for the wet band, plus `margin`.
const wet_height: f32 = 0.25;
const margin: f32 = 0.4;
const max_reach: f32 = 9;
/// A cross-section every this many stream points (0.5 m apart).
const point_step = 2;
const sections_per_chunk = 64;
const ripple_side = 256;

pub const Uniform = extern struct {
    absorption: [4]f32 = .{ 0.9, 0.35, 0.25, 0 }, // per metre
    scattering: [4]f32 = .{ 0.04, 0.05, 0.05, 0 }, // per metre, as albedo-weighted in-scatter
    time: f32 = 0,
    strength: f32 = 1,
    steps: u32 = 32,
    flags: u32 = 0, // bit 0: no reflection trace (sky only), bit 1: no wet band, bit 2: show the bed only
    near: f32 = 0.1,
    max_ray: f32 = 120,
    responsive: f32 = 0.3,
    _pad: f32 = 0,
};

/// A run of sections, with points on its centre line for the test against the hills.
const Chunk = struct { min: math.Vec3, max: math.Vec3, first: u32, count: u32, probes: [5]math.Vec3 = undefined, probe_count: u32 = 0 };

pub const Water = struct {
    vertices: gpu.Buffer,
    indices: gpu.Buffer,
    args: gpu.Buffer,
    chunks: []Chunk,
    visible: std.ArrayList(u32) = .empty,
    ripple: gpu.Texture,
    ripple_sampler: gpu.Sampler,
    uniform_buffer: gpu.Buffer,
    uniform: Uniform = .{},
    pipeline: gpu.RenderPipeline,
    copy_pipeline: gpu.RenderPipeline,
    /// The scene with water, at the scene's size; and what its groups were made for.
    scene: ?gpu.Texture = null,
    made_for: ?gpu.Texture = null,
    size: [2]u32 = .{ 0, 0 },
    group: gpu.BindGroup = undefined,
    copy_group: gpu.BindGroup = undefined,
    on: bool = true,
    ground: format.Ground,
    /// Whether to drop chunks the hills hide (TRIAL: --water-flags 128 turns it off).
    hills: bool = true,
    /// Stats: sections and triangles.
    sections: u32 = 0,
    stats_printed: bool = false,

    const clear = clearFn;

    pub const bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .texture, .texture, .texture, .sampler };

    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, stream_bytes: []const u8, ground: format.Ground, comptime sky: anytype) !Water {
        const s = try format.readStream(stream_bytes);
        var verts: std.ArrayList([8]f32) = .empty;
        defer verts.deinit(allocator);
        var indices: std.ArrayList(u32) = .empty;
        defer indices.deinit(allocator);
        var chunks: std.ArrayList(Chunk) = .empty;
        errdefer chunks.deinit(allocator);
        var it = s.lines();
        var floated: u32 = 0;
        var sections: u32 = 0;
        var level_lowered: u32 = 0;
        var dry: u32 = 0;
        var hollows: u32 = 0;
        var perched: u32 = 0;
        var floated_1cm: u32 = 0;
        var floated_3cm: u32 = 0;
        var worst: f32 = 0;
        var line_index: u32 = 0;
        while (it.next()) |line| : (line_index += 1) {
            var last_level = std.math.inf(f32);
            var k: usize = 0;
            var first_vertex: u32 = @intCast(verts.items.len);
            var in_chunk: u32 = 0;
            var chunk: Chunk = .{ .min = @splat(std.math.inf(f32)), .max = @splat(-std.math.inf(f32)), .first = @intCast(indices.items.len), .count = 0 };
            while (k < line.len) : (k += point_step) {
                const p = line[k];
                const a = line[k -| 4];
                const b = line[@min(k + 4, line.len - 1)];
                var t: [2]f32 = .{ b.x - a.x, b.z - a.z };
                const tl = @sqrt(t[0] * t[0] + t[1] * t[1]);
                if (tl > 0) t = .{ t[0] / tl, t[1] / tl };
                const n: [2]f32 = .{ -t[1], t[0] };
                // The lower bank crest within reach on either side, from the ground beyond the half width.
                var crest: [2]f32 = .{ -std.math.inf(f32), -std.math.inf(f32) };
                for (0..2) |side| {
                    const sg: f32 = if (side == 0) -1 else 1;
                    var u: f32 = p.half_width;
                    while (u <= max_reach - margin) : (u += 0.25) crest[side] = @max(crest[side], ground.height(p.x + sg * n[0] * u, p.z + sg * n[1] * u));
                }
                var level = p.bed + depth;
                const bank = @min(crest[0], crest[1]) - freeboard;
                if (bank < p.bed + 0.03) perched += 1;
                if (bank < level) {
                    level = @max(bank, p.bed + 0.03);
                    level_lowered += 1;
                }
                // Never rising downstream.
                level = @min(level, last_level);
                last_level = level;
                // Reach on each side: where the ground stands `wet_height` over the water, plus a margin.
                var reach: [2]f32 = undefined;
                for (0..2) |side| {
                    const sg: f32 = if (side == 0) -1 else 1;
                    // The first crossing of the water, then on to the wet height if that comes within reach.
                    var u: f32 = 0;
                    while (u < max_reach - margin and ground.height(p.x + sg * n[0] * u, p.z + sg * n[1] * u) <= level) : (u += 0.1) {}
                    const shore = u;
                    while (u < max_reach - margin and ground.height(p.x + sg * n[0] * u, p.z + sg * n[1] * u) <= level + wet_height) : (u += 0.1) {}
                    if (u >= max_reach - margin) u = shore;
                    reach[side] = u + margin;
                    // The ribbon ends before any hollow past the shore, which it would fill.
                    var w = shore;
                    while (w <= reach[side]) : (w += 0.05) {
                        if (ground.height(p.x + sg * n[0] * w, p.z + sg * n[1] * w) < level) {
                            reach[side] = @max(shore + 0.02, w - 0.1);
                            hollows += 1;
                            break;
                        }
                    }
                    const under = level - ground.height(p.x + sg * n[0] * reach[side], p.z + sg * n[1] * reach[side]);
                    if (under > 0) floated += 1;
                    if (under > 0.01) floated_1cm += 1;
                    if (under > 0.03) floated_3cm += 1;
                    worst = @max(worst, under);
                    if (ground.height(p.x, p.z) > level - 0.02) dry += 1;
                }
                const speed = 0.35 + 0.5 * p.half_width / 2.2;
                // left edge, centre, right edge: xyz, flow x, flow z, across, speed, unused
                const left: math.Vec3 = .{ p.x - n[0] * reach[0], level, p.z - n[1] * reach[0] };
                const right: math.Vec3 = .{ p.x + n[0] * reach[1], level, p.z + n[1] * reach[1] };
                const hw = p.half_width;
                // The last word is the distance to the ribbon's edge, so the centre is there twice, once per side.
                try verts.append(allocator, .{ left[0], level, left[2], t[0] * speed, t[1] * speed, -reach[0] / hw, speed, 0 });
                try verts.append(allocator, .{ p.x, level, p.z, t[0] * speed, t[1] * speed, 0, speed, reach[0] });
                try verts.append(allocator, .{ p.x, level, p.z, t[0] * speed, t[1] * speed, 0, speed, reach[1] });
                try verts.append(allocator, .{ right[0], level, right[2], t[0] * speed, t[1] * speed, reach[1] / hw, speed, 0 });
                for ([_]math.Vec3{ left, right }) |v| {
                    chunk.min = @min(chunk.min, v);
                    chunk.max = @max(chunk.max, v);
                }
                const v0: u32 = @intCast(verts.items.len - 4);
                if (v0 > first_vertex) {
                    const q = v0 - 4;
                    // Two quads: previous section (q..q+3), this one (v0..v0+3).
                    try indices.appendSlice(allocator, &.{ q, q + 1, v0 + 1, q, v0 + 1, v0, q + 2, q + 3, v0 + 3, q + 2, v0 + 3, v0 + 2 });
                    in_chunk += 1;
                    if (in_chunk == sections_per_chunk) {
                        chunk.count = @as(u32, @intCast(indices.items.len)) - chunk.first;
                        try chunks.append(allocator, chunk);
                        chunk = .{ .min = .{ left[0], level, left[2] }, .max = .{ left[0], level, left[2] }, .first = @intCast(indices.items.len), .count = 0 };
                        chunk.min = @min(chunk.min, right);
                        chunk.max = @max(chunk.max, right);
                        in_chunk = 0;
                    }
                }
                if (in_chunk % 16 == 0 and chunk.probe_count < 5) {
                    chunk.probes[chunk.probe_count] = .{ p.x, level + 0.3, p.z };
                    chunk.probe_count += 1;
                }
                sections += 1;
            }
            if (in_chunk > 0) {
                chunk.count = @as(u32, @intCast(indices.items.len)) - chunk.first;
                try chunks.append(allocator, chunk);
            }
            first_vertex = @intCast(verts.items.len);
        }
        std.debug.print("water: {d} sections, {d} vertices, {d} triangles, {d} chunks; level lowered to a bank at {d}, of them the bank under the bed at {d}; sides cut short at a hollow {d}; ribbon edges over ground under the water {d}, by over 1 cm {d}, over 3 cm {d}, worst {d:.3} m; centre less than 2 cm deep {d} (of 2 per section)\n", .{ sections, verts.items.len, indices.items.len / 3, chunks.items.len, level_lowered, perched, hollows, floated, floated_1cm, floated_3cm, worst, dry });

        // Chunk draw arguments, one `DrawArgs` (5 words) each.
        const args = try allocator.alloc([5]u32, chunks.items.len);
        defer allocator.free(args);
        for (args, chunks.items) |*a, c| a.* = .{ c.count, 1, c.first, 0, 0 };

        var self: Water = .{
            .vertices = try upload(d, std.mem.sliceAsBytes(verts.items), .{ .storage = true, .copy_dst = true }),
            .indices = try upload(d, std.mem.sliceAsBytes(indices.items), .{ .index = true, .copy_dst = true }),
            .args = try upload(d, std.mem.sliceAsBytes(args), .{ .indirect = true, .copy_dst = true }),
            .chunks = try chunks.toOwnedSlice(allocator),
            .ripple = try rippleTexture(d, allocator),
            .ripple_sampler = try d.createSampler(.{ .max_anisotropy = 8 }),
            .uniform_buffer = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } }),
            .pipeline = undefined,
            .copy_pipeline = undefined,
            .sections = sections,
            .ground = ground,
        };
        const module = try d.createShaderModule(@embedFile("shaders/water"));
        self.pipeline = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .cull_mode = .none,
            .bindings = &(bindings ++ sky),
        });
        self.copy_pipeline = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/watercopy")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .cull_mode = .none,
            .bindings = &.{.texture},
        });
        return self;
    }

    /// Whether any chunk is in the frustum; fills `visible`.
    pub fn prepare(self: *Water, allocator: std.mem.Allocator, d: *gpu.Device, v: lod.View) !bool {
        self.visible.clearRetainingCapacity();
        if (!self.on) return false;
        for (self.chunks, 0..) |c, i| {
            // A chunk beyond 1.5 km is under a pixel wide; skipped.
            const centre = (c.min + c.max) * @as(math.Vec3, @splat(0.5));
            if (math.length(centre - v.eye) > 1500 + math.length(c.max - c.min)) continue;
            if (!boxInFrustum(.{ c.min - math.Vec3{ 0, 0.5, 0 }, c.max + math.Vec3{ 0, 0.5, 0 } }, v.planes)) continue;
            if (self.uniform.flags & 128 == 0 and c.probe_count > 0) {
                var seen = false;
                for (c.probes[0..c.probe_count]) |q| {
                    if (self.clear(v.eye, q)) {
                        seen = true;
                        break;
                    }
                }
                if (!seen) continue;
            }
            try self.visible.append(allocator, @intCast(i));
        }
        if (self.uniform.flags & 32 == 0) self.uniform.time += 1.0 / 60.0;
        self.uniform.near = v.near;
        d.writeBuffer(self.uniform_buffer, 0, std.mem.asBytes(&self.uniform));
        return self.visible.items.len > 0;
    }

    /// Draws the copy and the water into this water's scene texture, which it returns.
    pub fn draw(self: *Water, d: *gpu.Device, frame: *gpu.Frame, scene: gpu.Texture, depth_texture: gpu.Texture, size: [2]u32, view_buffer: gpu.Buffer, sky_resources: anytype) !gpu.Texture {
        if (self.scene == null or !std.meta.eql(self.size, size)) {
            if (self.scene) |t| d.destroyTexture(t);
            self.scene = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
            self.size = size;
            self.made_for = null;
        }
        if (self.made_for == null or !std.meta.eql(self.made_for.?, scene)) {
            self.group = try d.createBindGroup(self.pipeline, &([_]gpu.Resource{
                .{ .buffer = view_buffer },     .{ .buffer = self.uniform_buffer }, .{ .buffer = self.vertices },
                .{ .texture = scene },          .{ .texture = depth_texture },      .{ .texture = self.ripple },
                .{ .sampler = self.ripple_sampler },
            } ++ sky_resources));
            self.copy_group = try d.createBindGroup(self.copy_pipeline, &.{.{ .texture = scene }});
            self.made_for = scene;
        }
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = self.scene.?, .load = .clear } });
        pass.setPipeline(self.copy_pipeline);
        pass.setBindGroup(self.copy_group);
        pass.draw(3, 1);
        pass.setPipeline(self.pipeline);
        pass.setBindGroup(self.group);
        pass.setIndexBuffer(self.indices);
        for (self.visible.items) |c| pass.drawIndexedIndirect(self.args, c * 20);
        pass.end();
        return self.scene.?;
    }
};

/// Whether the segment from the eye to `q` stays over the ground, sampled every 4 m (shortcut: probes on the
/// centre line only, so a chunk seen only by its edges may drop; and trees do not hide anything).
fn clearFn(self: *const Water, eye: math.Vec3, q: math.Vec3) bool {
    const d = q - eye;
    const len = math.length(d);
    const steps: u32 = @intFromFloat(@min(len / 4, 400));
    var k: u32 = 1;
    while (k < steps) : (k += 1) {
        const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps));
        const p = eye + d * @as(math.Vec3, @splat(t));
        if (self.ground.height(p[0], p[2]) > p[1] + 0.5) return false;
    }
    return true;
}

fn upload(d: *gpu.Device, bytes: []const u8, usage: gpu.BufferUsage) !gpu.Buffer {
    const b = try d.createBuffer(.{ .size = bytes.len, .usage = usage });
    d.writeBuffer(b, 0, bytes);
    return b;
}

/// A tiling ripple slope map: rg the height field's slope along x and z (0.5 is flat, scaled so the largest is
/// near 1), b a smooth noise for the flow phases. Sum of sines on the tile's integer lattice, so it tiles.
fn rippleTexture(d: *gpu.Device, allocator: std.mem.Allocator) !gpu.Texture {
    const n = ripple_side;
    const levels = std.math.log2_int(u32, n) + 1;
    const tex = try d.createTexture(.{ .width = n, .height = n, .mip_levels = levels, .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
    const waves = 48;
    var kx: [waves]f32 = undefined;
    var kz: [waves]f32 = undefined;
    var amp: [waves]f32 = undefined;
    var phase: [waves]f32 = undefined;
    var rng = std.Random.DefaultPrng.init(13);
    const r = rng.random();
    for (0..waves) |i| {
        while (true) {
            const a: i32 = r.intRangeAtMost(i32, -18, 18);
            const b: i32 = r.intRangeAtMost(i32, -18, 18);
            const len = @sqrt(@as(f32, @floatFromInt(a * a + b * b)));
            if (len < 3) continue;
            kx[i] = @floatFromInt(a);
            kz[i] = @floatFromInt(b);
            amp[i] = 1 / (len * len);
            break;
        }
        phase[i] = r.float(f32) * std.math.tau;
    }
    const slopes = try allocator.alloc([2]f32, n * n);
    defer allocator.free(slopes);
    var most: f32 = 0;
    for (0..n) |z| for (0..n) |x| {
        var sx: f32 = 0;
        var sz: f32 = 0;
        const u = @as(f32, @floatFromInt(x)) / n;
        const v = @as(f32, @floatFromInt(z)) / n;
        for (0..waves) |i| {
            const c = @cos(std.math.tau * (kx[i] * u + kz[i] * v) + phase[i]) * amp[i] * std.math.tau;
            sx += c * kx[i];
            sz += c * kz[i];
        }
        slopes[z * n + x] = .{ sx, sz };
        most = @max(most, @max(@abs(sx), @abs(sz)));
    };
    var texels = try allocator.alloc([4]f32, n * n);
    defer allocator.free(texels);
    for (texels, slopes, 0..) |*t, s, i| {
        const x = @as(f32, @floatFromInt(i % n)) / n;
        const z = @as(f32, @floatFromInt(i / n)) / n;
        const noise = 0.5 + 0.25 * @sin(std.math.tau * (2 * x + z) + 1.3) + 0.25 * @sin(std.math.tau * (-x + 3 * z) + 0.4);
        t.* = .{ s[0] / most, s[1] / most, noise, 1 };
    }
    const bytes = try allocator.alloc([4]u8, n * n);
    defer allocator.free(bytes);
    var side: usize = n;
    for (0..levels) |level| {
        for (bytes[0 .. side * side], texels[0 .. side * side]) |*b, t| b.* = .{
            @intFromFloat(std.math.clamp(t[0] * 127.5 + 127.5, 0, 255)),
            @intFromFloat(std.math.clamp(t[1] * 127.5 + 127.5, 0, 255)),
            @intFromFloat(std.math.clamp(t[2] * 255, 0, 255)),
            255,
        };
        d.writeTexture(tex, @intCast(level), 0, std.mem.sliceAsBytes(bytes[0 .. side * side]));
        const half = @max(1, side / 2);
        for (0..half) |y| for (0..half) |x| {
            var sum: [4]f32 = @splat(0);
            for (0..2) |dy| for (0..2) |dx| {
                const s = texels[@min(2 * y + dy, side - 1) * side + @min(2 * x + dx, side - 1)];
                for (0..4) |c| sum[c] += s[c] / 4;
            };
            texels[y * half + x] = sum;
        };
        side = half;
    }
    return tex;
}

fn boxInFrustum(b: [2]math.Vec3, planes: [6]math.Vec4) bool {
    for (planes) |p| {
        const corner: math.Vec3 = .{ if (p[0] >= 0) b[1][0] else b[0][0], if (p[1] >= 0) b[1][1] else b[0][1], if (p[2] >= 0) b[1][2] else b[0][2] };
        if (math.dot(math.xyz(p), corner) + p[3] < 0) return false;
    }
    return true;
}
