//! The self-test's checks of the ground's layers (`groundSurface` in shaders/terrain.slang), before the world's,
//! on a world of its own, 512 m of gentle hills, with ground sets made here, so they hold for any game. Each draws
//! the terrain's base colour and roughness unlit (`fs_ground`).
//!
//! (g1) Far ground: from 800 m up, where one layer has all the weight, the ground is that layer's mean colour
//! (the linear mean of its finest level) within `mean_tolerance`. (g2) Weights sum to one: layers of one colour
//! but different heights and repeats, with weights that do not add up to 255, draw that colour within `sum_tolerance`.
//! (g3) Order: the same layers and maps given in another order draw the same image within `order_tolerance`.
//! (g4) Seams: with one layer whose mip levels are tinted apart, along rows of a frame from eye height, no two
//! neighbouring pixels across a patch edge, nor across a repeat of the layer, differ by more than
//! `seam_factor` times the 99th percentile of neighbours elsewhere.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const render = @import("renderer.zig");
const terrain = @import("terrain.zig");

const side = 512;
const samples = side / 2 + 1;
const texels = side / 4;
const mean_tolerance = 0.03;
const sum_tolerance = 0.01;
const order_tolerance = 0.002;
const seam_factor = 3;
/// Rows of the seam check, and how near the camera its pixels are, in metres.
const seam_rows = 12;
const seam_reach = 40;

const Step = enum { mean, sum, order_a, order_b, seam, done };

/// A ground set as tools/bake/ground.zig bakes one, made in memory: rgba8 textures with every level.
pub const Set = struct {
    vertices: [4]baked.Vertex,
    material: [1]baked.Material = .{.{ .base_color_texture = 0, .normal_texture = 1, .metallic_roughness_texture = 2, .metallic_factor = 0 }},
    textures: [3]baked.Texture,
    data: []u8,

    pub const Look = struct {
        metres: f32 = 2,
        /// Linear; the pattern runs from (1 - pattern) to (1 + pattern) times it.
        colour: [3]f32,
        pattern: f32 = 0.5,
        /// The height in alpha runs between these as the pattern does.
        height: [2]u8 = .{ 0, 255 },
        /// Each mip level's colour times its own tint, so the level drawn shows.
        tint_levels: bool = false,
        /// Turns the pattern, so layers differ.
        phase: f32 = 0,
    };

    const texture_side = 64;
    const levels = baked.mipCount(texture_side, texture_side);
    const level_tints = [_][3]f32{ .{ 1, 0.4, 0.4 }, .{ 0.4, 1, 0.4 }, .{ 0.4, 0.4, 1 }, .{ 1, 1, 0.4 }, .{ 0.4, 1, 1 }, .{ 1, 0.4, 1 }, .{ 1, 1, 1 } };

    pub fn init(allocator: std.mem.Allocator, look: Look) !Set {
        var s: Set = .{ .vertices = undefined, .textures = undefined, .data = undefined };
        const m = look.metres;
        for (&s.vertices, [_][2]f32{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } }) |*v, c|
            v.* = .{ .position = .{ c[0] * m, 0, c[1] * m }, .u = c[0], .v = c[1], .normal = .{ 0, 1, 0 } };
        var bytes: u64 = 0;
        for (&s.textures, [_]baked.Format{ .rgba8_srgb, .rgba8_unorm, .rgba8_unorm }) |*t, f| {
            t.* = .{ .width = texture_side, .height = texture_side, .mip_count = levels, .format = f, .offset = bytes };
            bytes += t.levelOffset(levels);
        }
        s.data = try allocator.alloc(u8, @intCast(bytes));
        // Level 0 from the pattern, in linear for the colour; each level after it the 2x2 average of the one before.
        var linear: [texture_side * texture_side][4]f32 = undefined;
        for (0..3) |kind| {
            for (0..texture_side) |y| for (0..texture_side) |x| {
                const u = (@as(f32, @floatFromInt(x)) + 0.5) / texture_side * std.math.tau;
                const v = (@as(f32, @floatFromInt(y)) + 0.5) / texture_side * std.math.tau;
                const p = @sin(u + look.phase) * @cos(v - look.phase);
                const q = @cos(u - 2 * look.phase) * @sin(2 * v);
                const h = 0.5 + 0.5 * p;
                linear[y * texture_side + x] = switch (kind) {
                    0 => .{ look.colour[0] * (1 + look.pattern * p), look.colour[1] * (1 + look.pattern * q), look.colour[2] * (1 + look.pattern * p * q), (@as(f32, @floatFromInt(look.height[0])) * (1 - h) + @as(f32, @floatFromInt(look.height[1])) * h) / 255 },
                    1 => .{ 0.5 + 0.2 * p, 0.5 + 0.2 * q, 1, 1 },
                    else => .{ 0, 0.6 + 0.3 * q, 0, 1 },
                };
            };
            var n: usize = texture_side;
            for (0..levels) |level| {
                const out = s.data[@intCast(s.textures[kind].offset + s.textures[kind].levelOffset(@intCast(level)))..];
                for (linear[0 .. n * n], 0..) |c, i| for (0..4) |ch| {
                    const tinted = if (kind == 0 and ch < 3 and look.tint_levels) c[ch] * level_tints[level][ch] else c[ch];
                    out[i * 4 + ch] = if (kind == 0 and ch < 3) srgb(tinted) else unorm(tinted);
                };
                const half = @max(1, n / 2);
                for (0..half) |y| for (0..half) |x| {
                    var sum: [4]f32 = @splat(0);
                    for ([_]usize{ 0, 1 }) |dy| for ([_]usize{ 0, 1 }) |dx| {
                        for (&sum, linear[(2 * y + dy) * n + 2 * x + dx]) |*a, b| a.* += b;
                    };
                    for (&linear[y * half + x], sum) |*a, b| a.* = b / 4;
                };
                n = half;
            }
        }
        return s;
    }

    pub fn deinit(s: Set, allocator: std.mem.Allocator) void {
        allocator.free(s.data);
    }

    pub fn mesh(s: *const Set) baked.Mesh {
        return .{ .bounds = .{ 0, 0, 0, 0 }, .vertices = &s.vertices, .indices = &.{}, .clusters = &.{}, .materials = &s.material, .textures = &s.textures, .texture_data = s.data };
    }

    /// The linear mean of level 0's base colour, as the GPU decodes it.
    fn mean(s: *const Set) [3]f32 {
        var sum: [3]f64 = @splat(0);
        const level = s.data[@intCast(s.textures[0].offset)..][0 .. texture_side * texture_side * 4];
        for (0..texture_side * texture_side) |i| for (&sum, 0..) |*a, c| {
            a.* += terrain.srgbToLinear(level[i * 4 + c]);
        };
        var out: [3]f32 = undefined;
        for (&out, sum) |*o, a| o.* = @floatCast(a / (texture_side * texture_side));
        return out;
    }
};

fn unorm(x: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
}

fn srgb(x: f32) u8 {
    const l = std.math.clamp(x, 0, 1);
    return unorm(if (l <= 0.0031308) l * 12.92 else 1.055 * std.math.pow(f32, l, 1.0 / 2.4) - 0.055);
}

/// The test world's ground, metres: gentle hills, so neighbouring triangles and patches slope apart.
fn hill(x: f32, z: f32) f32 {
    return 6 * @sin(x / 37) * @cos(z / 53) + 3 * @sin((x + z) / 23);
}

pub const GroundTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    /// For its sky, which the terrain's forward pipeline binds; never drawn.
    renderer: render.Renderer,
    index: format.Index,
    heights: []f32,
    ground: format.Ground,
    sets: std.ArrayList(Set) = .empty,
    maps: std.ArrayList([]u8) = .empty,
    /// One per step: (g1), (g2), (g3) twice, (g4).
    terrains: [5]terrain.Terrain = undefined,
    pipelines: [5]gpu.RenderPipeline = undefined,
    groups: [5]gpu.BindGroup = undefined,
    made: usize = 0,
    target: ?gpu.Texture = null,
    depth: ?gpu.Texture = null,
    size: [2]u32 = .{ 0, 0 },
    step: Step = .mean,
    pending: bool = false,
    failed: bool = false,
    /// The order check's first image.
    first: []f32 = &.{},
    /// Of (g1): each quadrant's layer's mean.
    means: [4][3]f32 = undefined,
    /// Of (g2): the layers' one colour, as stored.
    sum_colour: [3]f32 = undefined,

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !GroundTest {
        var self: GroundTest = .{
            .allocator = allocator,
            .device = device,
            .renderer = try render.Renderer.init(device),
            .index = undefined,
            .heights = undefined,
            .ground = undefined,
        };
        errdefer self.deinit();
        // Its lines compare single frames drawn at pixel centres.
        self.renderer.taa.on = false;
        self.renderer.gi.enabled = false;
        const scale = 1.0 / 1024.0;
        const offset = -16;
        const words = try allocator.alloc(u16, samples * samples);
        defer allocator.free(words);
        for (0..samples) |k| for (0..samples) |i| {
            const x = -side / 2 + @as(f32, @floatFromInt(i)) * 2;
            const z = -side / 2 + @as(f32, @floatFromInt(k)) * 2;
            words[k * samples + i] = @intFromFloat(@round((hill(x, z) - offset) / scale));
        };
        self.ground = try .fromSamples(allocator, words, samples, 2, -side / 2, scale, offset);
        self.heights = self.ground.h;
        self.index = .{
            .seed = 0,
            .size = side,
            .samples = samples,
            .spacing = 2,
            .scale = scale,
            .offset = offset,
            .low = -10,
            .high = 10,
            .texels = texels,
            .map_spacing = 4,
            .maps = .of(&.{}),
            .region_side = 1,
            .region_size = side,
            .densest = 0,
            .kinds = .of(&.{}),
            .kind_totals = &.{},
        };

        // (g1): a layer to a quadrant, x then z, each with its own look.
        const looks = [_]Set.Look{
            .{ .colour = .{ 0.07, 0.055, 0.032 }, .metres = 2.5, .phase = 0.3 },
            .{ .colour = .{ 0.105, 0.13, 0.042 }, .metres = 2, .phase = 1.1 },
            .{ .colour = .{ 0.042, 0.08, 0.02 }, .metres = 1, .phase = 2.0 },
            .{ .colour = .{ 0.2, 0.19, 0.17 }, .metres = 2, .phase = 2.9, .pattern = 0.8 },
        };
        var layers: [5]terrain.Layer = undefined;
        for (looks, 0..) |look, q| {
            const set = try self.addSet(look);
            self.means[q] = set.mean();
            layers[q] = .{ .set = set.mesh(), .weights = try self.addMap(struct {
                fn f(i: usize, k: usize, layer: usize) u8 {
                    return if (@intFromBool(i >= texels / 2) + 2 * @as(usize, @intFromBool(k >= texels / 2)) == layer) 255 else 0;
                }
            }.f, q) };
        }
        try self.addTerrain(layers[0..4]);
        // (g2): one colour, three heights, weights that add up to 60 to 600.
        for (0..3) |l| {
            const set = try self.addSet(.{ .colour = .{ 0.12, 0.09, 0.05 }, .pattern = 0, .metres = 1 + 1.25 * @as(f32, @floatFromInt(l)), .height = .{ @intCast(40 * l), @intCast(120 + 60 * l) }, .phase = @floatFromInt(l) });
            layers[l] = .{
                .set = set.mesh(),
                .weights = try self.addMap(struct {
                    fn f(i: usize, k: usize, layer: usize) u8 {
                        return @intCast(20 + @as(u64, i * 7 + k * 13 + layer * 101) * 2654435761 % 181); // 64 bits: wasm's usize is 32
                    }
                }.f, l),
            };
            self.sum_colour = set.mean();
        }
        try self.addTerrain(layers[0..3]);
        // (g3): five layers over each other, then the same in another order.
        for (0..5) |l| {
            const fl: f32 = @floatFromInt(l);
            const set = try self.addSet(.{ .colour = .{ 0.05 + 0.03 * fl, 0.2 - 0.03 * fl, 0.1 }, .metres = 1 + 0.5 * fl, .phase = fl * 0.7, .height = .{ @intCast(30 * l), @intCast(130 + 30 * l) } });
            layers[l] = .{
                .set = set.mesh(),
                .weights = try self.addMap(struct {
                    fn f(i: usize, k: usize, layer: usize) u8 {
                        // Smooth fields that cross, and tie often once they are bytes.
                        const x: f32 = @floatFromInt(i);
                        const z: f32 = @floatFromInt(k);
                        const t: f32 = @floatFromInt(layer);
                        return @intFromFloat(@round(std.math.clamp(0.5 + 0.5 * @sin(x / (3 + t) + t) * @cos(z / (4 + t) - t), 0, 1) * 15) * 17);
                    }
                }.f, l),
            };
        }
        try self.addTerrain(&layers);
        var permuted: [5]terrain.Layer = undefined;
        for (&permuted, [_]usize{ 3, 0, 4, 1, 2 }) |*p, from| p.* = layers[from];
        try self.addTerrain(&permuted);
        // (g4): one layer, its levels tinted apart, everywhere.
        const tinted = try self.addSet(.{ .colour = .{ 0.3, 0.3, 0.3 }, .tint_levels = true, .pattern = 0.3 });
        try self.addTerrain(&.{.{ .set = tinted.mesh(), .weights = try self.addMap(struct {
            fn f(_: usize, _: usize, _: usize) u8 {
                return 255;
            }
        }.f, 0) }});
        return self;
    }

    fn addSet(self: *GroundTest, look: Set.Look) !*const Set {
        const set = try Set.init(self.allocator, look);
        errdefer set.deinit(self.allocator);
        try self.sets.ensureTotalCapacity(self.allocator, 16);
        std.debug.assert(self.sets.items.len < 16); // the meshes point into the list
        self.sets.appendAssumeCapacity(set);
        return &self.sets.items[self.sets.items.len - 1];
    }

    fn addMap(self: *GroundTest, comptime f: fn (usize, usize, usize) u8, layer: usize) ![]const u8 {
        const map = try self.allocator.alloc(u8, texels * texels);
        errdefer self.allocator.free(map);
        for (0..texels) |k| for (0..texels) |i| {
            map[k * texels + i] = f(i, k, layer);
        };
        try self.maps.append(self.allocator, map);
        return map;
    }

    fn addTerrain(self: *GroundTest, layers: []const terrain.Layer) !void {
        const d = self.device;
        const sky = @import("sky.zig").bindings;
        var t = try terrain.Terrain.init(d, self.allocator, self.index, self.ground, layers, 4096, sky, self.renderer.sky.resources());
        errdefer t.deinit(self.allocator);
        const pipeline = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/terrain")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_ground",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .back,
            .bindings = terrain.Terrain.bindings[0 .. terrain.Terrain.bindings.len - 1],
        });
        self.terrains[self.made] = t;
        self.pipelines[self.made] = pipeline;
        const own = t.resources();
        self.groups[self.made] = try d.createBindGroup(pipeline, own[0 .. own.len - 1]);
        self.made += 1;
    }

    pub fn deinit(self: *GroundTest) void {
        for (self.terrains[0..self.made]) |*t| t.deinit(self.allocator);
        for (self.sets.items) |s| s.deinit(self.allocator);
        self.sets.deinit(self.allocator);
        for (self.maps.items) |m| self.allocator.free(m);
        self.maps.deinit(self.allocator);
        self.allocator.free(self.first);
        self.ground.deinit(self.allocator);
        self.renderer.deinit(self.allocator);
    }

    fn camera(self: *const GroundTest) render.View {
        const size = self.device.size();
        return switch (self.step) {
            .mean => .init(size, .{ 0, 800, 400 }, .{ 0, 0, 0 }, std.math.pi / 3.0, 0.5),
            // Near the ground, looking along a patch edge (x = 0) and down the hills.
            else => .init(size, .{ 0.3, hill(0.3, -20) + 1.7, -20 }, .{ 6, hill(6, 0), 0 }, std.math.pi / 3.0, 0.1),
        };
    }

    /// One frame. Null while checks remain, then whether all passed.
    pub fn frame(self: *GroundTest) !?bool {
        const d = self.device;
        var f = try d.beginFrame() orelse return null;
        defer f.present();
        if (self.pending) if (d.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        if (self.step == .done) return !self.failed;
        if (self.pending) return null;
        const size = d.size();
        if (!std.meta.eql(self.size, size)) {
            if (self.target) |t| d.destroyTexture(t);
            if (self.depth) |t| d.destroyTexture(t);
            self.target = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .copy_src = true } });
            self.depth = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .depth32_float, .usage = .{ .render_target = true } });
            self.size = size;
        }
        const k = @backingInt(self.step);
        const t = &self.terrains[k];
        const v = self.camera();
        t.prepare(d, v.view_proj, v.lod, v.ray, size, .{});
        var pass = f.beginRenderPass(.{ .color = .{ .texture = self.target, .clear = .{ -1, -1, -1, -1 } }, .depth = .{ .texture = self.depth.? } });
        t.draw(&pass, self.pipelines[k], self.groups[k]);
        pass.end();
        f.readTexture(self.target.?);
        self.pending = true;
        return null;
    }

    fn pixel(bytes: []const u8, i: usize) [4]f32 {
        const h = std.mem.bytesAsSlice(f16, bytes[i * 8 ..][0..8]);
        return .{ h[0], h[1], h[2], h[3] };
    }

    fn check(self: *GroundTest, bytes: []const u8) !void {
        const size = self.size;
        const v = self.camera();
        switch (self.step) {
            .mean => {
                var worst: f32 = 0;
                var counted: usize = 0;
                for (0..4) |q| {
                    const x: f32 = if (q % 2 == 1) 128 else -128;
                    const z: f32 = if (q >= 2) 128 else -128;
                    const p = project(v, size, .{ x, hill(x, z), z }) orelse continue;
                    for (0..9) |dy| for (0..9) |dx| {
                        const px = pixel(bytes, (p[1] + dy - 4) * size[0] + p[0] + dx - 4);
                        for (0..3) |c| worst = @max(worst, @abs(px[c] - self.means[q][c]) / self.means[q][c]);
                        counted += 1;
                    };
                }
                self.report(counted == 4 * 81 and worst <= mean_tolerance, "ground (g1): one layer's ground 800 m away, {d} pixels in four layers' quadrants, at most {d:.2}% from the layer's mean colour (at most {d:.0}% allowed)", .{ counted, worst * 100, mean_tolerance * 100 });
                self.step = .sum;
            },
            .sum => {
                var worst: f32 = 0;
                var drawn: usize = 0;
                for (0..size[0] * size[1]) |i| {
                    const px = pixel(bytes, i);
                    if (px[3] < 0) continue;
                    drawn += 1;
                    for (0..3) |c| worst = @max(worst, @abs(px[c] - self.sum_colour[c]) / self.sum_colour[c]);
                }
                self.report(drawn > size[0] * size[1] / 4 and worst <= sum_tolerance, "ground (g2): weights adding up to 60 to 600 over three layers of one colour, different heights and repeats: {d} pixels at most {d:.3}% from it (at most {d:.0}% allowed)", .{ drawn, worst * 100, sum_tolerance * 100 });
                self.step = .order_a;
            },
            .order_a => {
                self.first = try self.allocator.alloc(f32, size[0] * size[1] * 4);
                for (0..size[0] * size[1]) |i| self.first[i * 4 ..][0..4].* = pixel(bytes, i);
                self.step = .order_b;
            },
            .order_b => {
                var worst: f32 = 0;
                var drawn: usize = 0;
                for (0..size[0] * size[1]) |i| {
                    const px = pixel(bytes, i);
                    if (px[3] < 0 and self.first[i * 4 + 3] < 0) continue;
                    drawn += 1;
                    for (0..4) |c| worst = @max(worst, @abs(px[c] - self.first[i * 4 + c]));
                }
                self.report(drawn > size[0] * size[1] / 4 and worst <= order_tolerance, "ground (g3): five layers in another order, and their maps with them: {d} pixels at most {d:.5} apart (at most {d} allowed)", .{ drawn, worst, order_tolerance });
                self.step = .seam;
            },
            .seam => {
                self.checkSeams(bytes, v);
                self.step = .done;
            },
            .done => unreachable,
        }
    }

    /// Check (g4) on rows of the frame: each pixel's ground found on the CPU, neighbours sorted by what lies between.
    fn checkSeams(self: *GroundTest, bytes: []const u8, v: render.View) void {
        const size = self.size;
        var inside: std.ArrayList(f32) = .empty;
        defer inside.deinit(self.allocator);
        var patch: f32 = 0;
        var repeat: f32 = 0;
        var patch_pairs: usize = 0;
        var repeat_pairs: usize = 0;
        for (0..seam_rows) |r| {
            const y = size[1] * (55 + 40 * r / seam_rows) / 100;
            var last: ?[2]f32 = null;
            for (0..size[0]) |x| {
                const ndc: [2]f32 = .{ (@as(f32, @floatFromInt(x)) + 0.5) / @as(f32, @floatFromInt(size[0])) * 2 - 1, 1 - (@as(f32, @floatFromInt(y)) + 0.5) / @as(f32, @floatFromInt(size[1])) * 2 };
                const ray = math.normalize(v.ray[2] + v.ray[0] * @as(math.Vec3, @splat(ndc[0])) + v.ray[1] * @as(math.Vec3, @splat(ndc[1])));
                const hit = self.groundAt(v.lod.eye, ray) orelse {
                    last = null;
                    continue;
                };
                defer last = hit;
                const before = last orelse continue;
                const a = pixel(bytes, y * size[0] + x - 1);
                const b = pixel(bytes, y * size[0] + x);
                if (a[3] < 0 or b[3] < 0) continue;
                var diff: f32 = 0;
                for (0..3) |c| diff = @max(diff, @abs(a[c] - b[c]));
                const across_patch = crosses(before, hit, 64);
                const across_repeat = crosses(before, hit, 2);
                if (across_patch) {
                    patch = @max(patch, diff);
                    patch_pairs += 1;
                } else if (across_repeat) {
                    repeat = @max(repeat, diff);
                    repeat_pairs += 1;
                } else inside.append(self.allocator, diff) catch return;
            }
        }
        std.mem.sort(f32, inside.items, {}, std.sort.asc(f32));
        const p99 = if (inside.items.len > 0) inside.items[inside.items.len * 99 / 100] else 0;
        const bound = seam_factor * p99 + 1e-4;
        self.report(patch_pairs > 0 and patch <= bound, "ground (g4): {d} neighbouring pixels across a patch edge differ by at most {d:.5}; {d} others' 99th percentile {d:.5} (at most {d} times it allowed)", .{ patch_pairs, patch, inside.items.len, p99, seam_factor });
        self.report(repeat_pairs > 0 and repeat <= bound, "ground (g4): {d} neighbouring pixels across a repeat of the layer differ by at most {d:.5}; others' 99th percentile {d:.5} (at most {d} times it allowed)", .{ repeat_pairs, repeat, p99, seam_factor });
    }

    /// Where the ray from `eye` along unit `dir` meets the CPU's ground within `seam_reach`, as (x, z).
    fn groundAt(self: *const GroundTest, eye: math.Vec3, dir: math.Vec3) ?[2]f32 {
        const g = self.ground;
        var t: f32 = 0.2;
        var prev: f32 = 0.2;
        while (t < seam_reach) : (t += @max(0.02, t * 0.01)) {
            const p = eye + dir * @as(math.Vec3, @splat(t));
            if (p[1] < g.height(p[0], p[2])) {
                var lo = prev;
                var hi = t;
                for (0..24) |_| {
                    const mid = (lo + hi) / 2;
                    const m = eye + dir * @as(math.Vec3, @splat(mid));
                    if (m[1] < g.height(m[0], m[2])) hi = mid else lo = mid;
                }
                const at = eye + dir * @as(math.Vec3, @splat(hi));
                return .{ at[0], at[2] };
            }
            prev = t;
        }
        return null;
    }

    fn report(self: *GroundTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

/// Whether a line x or z = a multiple of `period` lies between `a` and `b`.
fn crosses(a: [2]f32, b: [2]f32, period: f32) bool {
    return @floor(a[0] / period) != @floor(b[0] / period) or @floor(a[1] / period) != @floor(b[1] / period);
}

/// The pixel `p` is drawn at, if it is on screen at least 5 pixels in.
pub fn project(v: render.View, size: [2]u32, p: math.Vec3) ?[2]usize {
    const c = math.mulVec(v.view_proj, .{ p[0], p[1], p[2], 1 });
    if (c[3] <= 0) return null;
    const x = (c[0] / c[3] * 0.5 + 0.5) * @as(f32, @floatFromInt(size[0]));
    const y = (0.5 - c[1] / c[3] * 0.5) * @as(f32, @floatFromInt(size[1]));
    if (x < 5 or y < 5 or x > @as(f32, @floatFromInt(size[0])) - 5 or y > @as(f32, @floatFromInt(size[1])) - 5) return null;
    return .{ @intFromFloat(x), @intFromFloat(y) };
}
