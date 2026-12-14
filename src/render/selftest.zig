//! The engine self-test, run by `--smoke`. Over 1,000,000 boxes and three fixed cameras it checks
//! (a) the GPU's visible count against the CPU reference, within 0.1 percent, and (b) that a frame
//! with culling on is pixel-identical to one with culling off. Then, on the game's first baked mesh,
//! which the build hands the engine, the clustered LOD checks: over a small forest of it and three
//! fixed cameras, (c) the GPU's pair count equals the CPU reference and (d) a frame at one pixel of
//! error loses at most `max_coverage_loss` of the pixels a frame at full detail covers; (e) a draw
//! list of tiny capacity keeps exactly that many pairs and reports the rest dropped; and (f) as the
//! camera backs away from a lone instance, drawn triangles never rise. Last, (g) a texture array whose every
//! mip level and layer is a different flat colour is drawn on quads sized to pick each level, and every
//! quad must come back in the colour of its level and layer. It advances one frame per `frame` call and
//! only polls readbacks, so the browser can drive it from its frame callback.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const cull = @import("cull.zig");
const lod = @import("lod.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const mesh = @import("mesh.zig");

/// The game's first baked mesh, if it has one.
const lod_blob: ?[]const u8 = if (@import("build_options").selftest_mesh) @embedFile("selftest_mesh") else null;

const instance_count = 1_000_000;

const box_bounds = mesh.boundingSphere(mesh.box.vertices);

const Camera = struct { eye: math.Vec3, target: math.Vec3 };

const cameras = [_]Camera{
    .{ .eye = .{ 0, 40, -120 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ -900, 5, -900 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ 300, 150, 300 }, .target = .{ 250, 0, 200 } },
};

/// Over the forest: from its edge, from above, and from inside it.
const lod_cameras = [_]Camera{
    .{ .eye = .{ 0, 8, -110 }, .target = .{ 0, 6, 0 } },
    .{ .eye = .{ 150, 120, 150 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ 12.5, 4, 12.5 }, .target = .{ 60, 6, 40 } },
};

/// Seven by seven instances 25 m apart around the origin, then one lone instance far from them.
const forest_side = 7;
const lone: math.Vec3 = .{ 0, 0, -10_000 };
/// Camera distances from the lone instance for check (f), doubling each step.
const distance_steps = 10;
const first_distance = 12;
/// Pairs the draw list holds in check (e).
const tiny_capacity = 100;
/// Most of the pixels covered at full detail that may go uncovered at one pixel of error. Measured on the
/// test tree: 0.3 to 8.9% lost at 1280x720 (Metal, Vulkan), 0.6 to 16.2% at 640x480 (WebGPU).
const max_coverage_loss = 0.2;

/// Check (g): a square sRGB texture array of `texture_size` texels with a full mip chain.
const texture_size: usize = 64;
const texture_levels = std.math.log2_int(usize, texture_size) + 1;
const texture_layers = 3;
/// Per channel, for the sRGB decode and the surface's rounding.
const color_tolerance = 2;

const Quad = extern struct { rect: [4]f32, layer: u32, unused: [3]u32 = @splat(0) };

/// The colour of one level and layer as stored, sRGB-encoded. Decoded, red steps at least 12 apart per level
/// and green 48 per layer; blue decodes to about half, so a texture read without the sRGB decode fails.
fn texel(level: usize, layer: usize) [4]u8 {
    return .{ @intCast(255 - level * 36), @intCast(layer * 120), 188, 255 };
}

/// Pixel rectangle of the quad of `level` and `layer`: one texel per pixel at that level, so the GPU picks it.
fn quadRect(level: usize, layer: usize) [4]f32 {
    var x: f32 = 8;
    for (0..level) |l| x += @floatFromInt((texture_size >> @intCast(l)) + 8);
    const side: f32 = @floatFromInt(texture_size >> @intCast(level));
    return .{ x, @floatFromInt(8 + layer * (texture_size + 8)), side, side };
}

fn srgbToLinear(c: u8) f32 {
    const v = @as(f32, @floatFromInt(c)) / 255;
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

pub const SelfTest = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    instances: []render.Instance,
    /// Draws only the forest and the lone instance; null when the game has no baked mesh.
    lod_renderer: ?render.Renderer = null,
    lod_mesh: baked.Mesh = undefined,
    lod_instances: []render.Instance = &.{},
    /// A camera for the box and forest steps, a distance for the backing-away steps.
    index: usize = 0,
    step: Step = .count,
    pending: bool = false,
    /// The first frame of a pair of frames compared.
    first_pixels: []u8 = &.{},
    /// Triangles drawn at the current, previous and first distance.
    triangles: u32 = 0,
    last_triangles: u32 = std.math.maxInt(u32),
    first_triangles: u32 = 0,
    failed: bool = false,
    /// Check (g).
    quads: struct { pipeline: gpu.RenderPipeline, group: gpu.BindGroup, screen: gpu.Buffer, indices: gpu.Buffer, args: gpu.Buffer },

    const Step = enum { count, culled_image, unculled_image, pairs, detail_image, lod_image, overflow, distance_count, distance_image, texture, done };

    pub fn init(allocator: std.mem.Allocator, device: *gpu.Device) !SelfTest {
        var renderer = try render.Renderer.init(device);
        errdefer renderer.deinit(allocator);
        const box = try renderer.addMesh(allocator, .{ .vertices = mesh.box.vertices, .indices = mesh.box.indices, .bounds = box_bounds });
        const instances = try allocator.alloc(render.Instance, instance_count);
        errdefer allocator.free(instances);
        var prng: std.Random.DefaultPrng = .init(1);
        const random = prng.random();
        for (instances) |*inst| {
            const axis = math.normalize(.{ random.float(f32) - 0.5, random.float(f32) - 0.5, random.float(f32) - 0.5 });
            inst.* = .{
                .position = .{ random.float(f32) * 2000 - 1000, random.float(f32) * 4, random.float(f32) * 2000 - 1000 },
                .scale = 0.5 + random.float(f32) * 1.5,
                .rotation = math.axisAngle(axis, random.float(f32) * std.math.tau),
            };
        }
        _ = try renderer.addInstances(allocator, box, instances);
        var self: SelfTest = .{ .allocator = allocator, .device = device, .renderer = renderer, .instances = instances, .quads = try initQuads(device) };

        const blob = lod_blob orelse {
            std.log.info("self-test clustered LOD: skipped: the game has no baked mesh", .{});
            return self;
        };
        self.lod_mesh = try baked.read(blob);
        var lod_renderer = try render.Renderer.init(device);
        errdefer lod_renderer.deinit(allocator);
        const tree = try lod_renderer.addBakedMesh(allocator, self.lod_mesh);
        const trees = try allocator.alloc(render.Instance, forest_side * forest_side + 1);
        errdefer allocator.free(trees);
        for (trees[0 .. trees.len - 1], 0..) |*inst, i| {
            const x: f32 = @floatFromInt(i % forest_side);
            const z: f32 = @floatFromInt(i / forest_side);
            inst.* = .{
                .position = .{ (x - 3) * 25 + random.float(f32) * 10 - 5, 0, (z - 3) * 25 + random.float(f32) * 10 - 5 },
                .scale = 0.8 + random.float(f32) * 0.4,
                .rotation = math.axisAngle(.{ 0, 1, 0 }, random.float(f32) * std.math.tau),
            };
        }
        trees[trees.len - 1] = .{ .position = lone, .scale = 1, .rotation = .{ 0, 0, 0, 1 } };
        _ = try lod_renderer.addInstances(allocator, tree, trees);
        self.lod_renderer = lod_renderer;
        self.lod_instances = trees;
        return self;
    }

    pub fn deinit(self: *SelfTest) void {
        self.allocator.free(self.first_pixels);
        self.allocator.free(self.instances);
        self.allocator.free(self.lod_instances);
        if (self.lod_renderer) |*r| r.deinit(self.allocator);
        self.renderer.deinit(self.allocator);
    }

    /// Renders one frame. Returns null while checks remain, then whether all of them passed.
    pub fn frame(self: *SelfTest) !?bool {
        var f = try self.device.beginFrame() orelse return null;
        if (self.pending) if (self.device.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        const s = self.step;
        const on_lod = switch (s) {
            .count, .culled_image, .unculled_image, .texture, .done => false,
            else => true,
        };
        if (s == .texture) {
            self.drawQuads(&f);
        } else if (on_lod) {
            const r = &self.lod_renderer.?;
            r.sets.items[0].capacity = if (s == .overflow) tiny_capacity else render.pair_capacity;
            try r.render(&f, self.view());
        } else try self.renderer.render(&f, self.view());
        if (s != .done and !self.pending) {
            self.pending = true;
            switch (s) {
                .count => f.readBuffer(self.renderer.sets.items[0].args, @offsetOf(shared.DrawArgs, "instance_count"), 4),
                .pairs, .overflow, .distance_count => f.readBuffer(self.lod_renderer.?.sets.items[0].args, 0, @sizeOf(shared.ClusterArgs)),
                else => f.readPixels(),
            }
        }
        f.present();
        return if (s == .done) !self.failed else null;
    }

    /// The view the current step draws and checks.
    fn view(self: *SelfTest) render.View {
        const i = self.index;
        const c: Camera = switch (self.step) {
            .count, .culled_image, .unculled_image => cameras[i],
            .pairs, .detail_image, .lod_image => lod_cameras[i],
            .overflow => lod_cameras[2],
            .distance_count, .distance_image => .{ .eye = lone + math.Vec3{ 0, 7, distance(i) }, .target = lone + math.Vec3{ 0, 7, 0 } },
            .texture, .done => cameras[2],
        };
        var v: render.View = .init(self.device.size(), c.eye, c.target, std.math.pi / 3.0, 0.1);
        // A plane of (0, 0, 0, 1) keeps everything, so culling off runs the same passes.
        if (self.step == .unculled_image) v.lod.planes = @splat(.{ 0, 0, 0, 1 });
        if (self.step == .detail_image) v.lod.threshold_px = 0;
        return v;
    }

    fn check(self: *SelfTest, bytes: []const u8) !void {
        const v = self.view();
        const i = self.index;
        switch (self.step) {
            .count => {
                const got = std.mem.readInt(u32, bytes[0..4], .little);
                const want = cull.countVisible(v.lod.planes, box_bounds, self.instances);
                const diff = @abs(@as(f64, @floatFromInt(got)) - @as(f64, @floatFromInt(want))) / @as(f64, @floatFromInt(@max(want, 1)));
                self.report(diff <= 0.001, "camera {d}: visible count: GPU {d}, CPU {d} ({d:.4}% apart)", .{ i, got, want, diff * 100 });
                self.step = .culled_image;
            },
            .culled_image, .detail_image => {
                self.first_pixels = try self.allocator.dupe(u8, bytes);
                self.step = if (self.step == .culled_image) .unculled_image else .lod_image;
            },
            .unculled_image, .lod_image => {
                const clear = clearPixel(self.device.colorFormat());
                var differ: usize = 0;
                var drawn: usize = 0;
                // Covered in the first frame, and in this one.
                var first_covered: usize = 0;
                var covered: usize = 0;
                const pixels = bytes.len / 4;
                for (0..pixels) |p| {
                    const a = bytes[p * 4 ..][0..4];
                    const b = self.first_pixels[p * 4 ..][0..4];
                    differ += @intFromBool(!std.mem.eql(u8, a, b));
                    drawn += @intFromBool(!std.mem.eql(u8, a, &clear) or !std.mem.eql(u8, b, &clear));
                    first_covered += @intFromBool(!std.mem.eql(u8, b, &clear));
                    covered += @intFromBool(!std.mem.eql(u8, a, &clear));
                }
                const same_size = bytes.len == self.first_pixels.len;
                self.allocator.free(self.first_pixels);
                self.first_pixels = &.{};
                self.index += 1;
                if (self.step == .unculled_image) {
                    self.report(same_size and differ == 0 and drawn > 0, "camera {d}: culling on vs off: {d} of {d} pixels differ, {d} pixels drawn", .{ i, differ, pixels, drawn });
                    self.step = if (self.index < cameras.len) .count else if (self.lod_renderer == null) .texture else .pairs;
                    if (self.step == .pairs) self.index = 0;
                } else {
                    const loss = 1 - @as(f64, @floatFromInt(covered)) / @as(f64, @floatFromInt(@max(first_covered, 1)));
                    self.report(same_size and first_covered > 0 and loss <= max_coverage_loss, "lod camera {d}: one pixel of error vs full detail: covers {d} pixels of {d} ({d:.1}% lost, at most {d}% allowed); {d} of {d} pixels covered in either differ", .{ i, covered, first_covered, loss * 100, max_coverage_loss * 100, differ, drawn });
                    self.step = if (self.index < lod_cameras.len) .pairs else .overflow;
                }
            },
            .pairs => {
                const got = std.mem.bytesToValue(shared.ClusterArgs, bytes);
                const want = lod.countPairs(v.lod, self.lod_mesh, self.lod_instances);
                const kept = got.draw.instance_count;
                self.report(got.pairs == want and kept == @min(want, render.pair_capacity), "lod camera {d}: pairs: GPU {d} ({d} kept, {d} triangles), CPU {d}", .{ i, got.pairs, kept, got.triangles, want });
                self.step = .detail_image;
            },
            .overflow => {
                const got = std.mem.bytesToValue(shared.ClusterArgs, bytes);
                const want = lod.countPairs(v.lod, self.lod_mesh, self.lod_instances);
                const kept = got.draw.instance_count;
                self.report(want > tiny_capacity and kept == tiny_capacity and got.pairs == want, "draw list of {d} pairs: {d} kept, {d} selected (CPU {d}), overflow {s}", .{ tiny_capacity, kept, got.pairs, want, if (got.pairs > tiny_capacity) "reported" else "missed" });
                self.step = .distance_count;
                self.index = 0;
            },
            .distance_count => {
                const got = std.mem.bytesToValue(shared.ClusterArgs, bytes);
                self.triangles = got.triangles;
                if (i == 0) self.first_triangles = got.triangles;
                self.step = .distance_image;
            },
            .distance_image => {
                const clear = clearPixel(self.device.colorFormat());
                var covered: usize = 0;
                for (0..bytes.len / 4) |p| covered += @intFromBool(!std.mem.eql(u8, bytes[p * 4 ..][0..4], &clear));
                const triangles = self.triangles;
                const per_pixel = @as(f64, @floatFromInt(triangles)) / @as(f64, @floatFromInt(@max(covered, 1)));
                // Never rises, and has fallen by the last step.
                const pass = triangles <= self.last_triangles and triangles > 0 and (i + 1 < distance_steps or triangles < self.first_triangles);
                self.report(pass, "lone instance at {d} m: {d} triangles, {d} pixels covered, {d:.1} triangles per pixel", .{ distance(i), triangles, covered, per_pixel });
                self.last_triangles = triangles;
                self.index += 1;
                self.step = if (self.index < distance_steps) .distance_count else .texture;
            },
            .texture => {
                const width = self.device.size()[0];
                const bgra = self.device.colorFormat() == .bgra8_unorm;
                var right: usize = 0;
                // The first quad that came back wrong, and what it held.
                var wrong: ?struct { level: usize, layer: usize, got: [3]u8, want: [3]u8 } = null;
                for (0..texture_levels) |level| for (0..texture_layers) |layer| {
                    const r = quadRect(level, layer);
                    const x: usize = @intFromFloat(r[0] + r[2] / 2);
                    const y: usize = @intFromFloat(r[1] + r[3] / 2);
                    const p = bytes[(y * width + x) * 4 ..][0..4];
                    const got: [3]u8 = if (bgra) .{ p[2], p[1], p[0] } else p[0..3].*;
                    const stored = texel(level, layer);
                    var want: [3]u8 = undefined;
                    var ok = true;
                    for (&want, stored[0..3], got) |*w, c, g| {
                        w.* = @intFromFloat(@round(srgbToLinear(c) * 255));
                        ok = ok and @abs(@as(i32, w.*) - g) <= color_tolerance;
                    }
                    if (ok) right += 1 else if (wrong == null) wrong = .{ .level = level, .layer = layer, .got = got, .want = want };
                };
                const total = texture_levels * texture_layers;
                if (wrong) |w|
                    self.report(false, "texture array of {d} levels and {d} layers: {d} of {d} quads came back in the colour of their level and layer; level {d} layer {d} read {any}, wanted {any}", .{ texture_levels, texture_layers, right, total, w.level, w.layer, w.got, w.want })
                else
                    self.report(true, "texture array of {d} levels and {d} layers: {d} of {d} quads came back in the colour of their level and layer", .{ texture_levels, texture_layers, right, total });
                self.step = .done;
            },
            .done => unreachable,
        }
    }

    fn initQuads(device: *gpu.Device) !@FieldType(SelfTest, "quads") {
        const texture = try device.createTexture(.{
            .width = texture_size,
            .height = texture_size,
            .dimension = .@"2d_array",
            .layers = texture_layers,
            .mip_levels = texture_levels,
            .format = .rgba8_unorm_srgb,
            .usage = .{ .sampled = true, .copy_dst = true },
        });
        var pixels: [texture_size * texture_size][4]u8 = undefined;
        for (0..texture_levels) |level| for (0..texture_layers) |layer| {
            const side = texture_size >> @intCast(level);
            const level_pixels = pixels[0 .. side * side];
            @memset(level_pixels, texel(level, layer));
            device.writeTexture(texture, @intCast(level), @intCast(layer), std.mem.sliceAsBytes(level_pixels));
        };
        // Nearest level, so a quad's level is picked even if the GPU's level of detail is a little off.
        const sampler = try device.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge });

        var quads: [texture_levels * texture_layers]Quad = undefined;
        for (0..texture_levels) |level| for (0..texture_layers) |layer| {
            quads[level * texture_layers + layer] = .{ .rect = quadRect(level, layer), .layer = @intCast(layer) };
        };
        const quad_buffer = try device.createBuffer(.{ .size = @sizeOf(@TypeOf(quads)), .usage = .{ .storage = true, .copy_dst = true } });
        device.writeBuffer(quad_buffer, 0, std.mem.asBytes(&quads));
        const indices = try device.createBuffer(.{ .size = 6 * 4, .usage = .{ .index = true, .vertex = true, .copy_dst = true } });
        device.writeBuffer(indices, 0, std.mem.asBytes(&[6]u32{ 0, 1, 2, 3, 4, 5 }));
        const args = try device.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .indirect = true, .copy_dst = true } });
        device.writeBuffer(args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = 6, .instance_count = quads.len }));
        const screen = try device.createBuffer(.{ .size = 16, .usage = .{ .uniform = true, .copy_dst = true } });

        const pipeline = try device.createRenderPipeline(.{
            .module = try device.createShaderModule(@embedFile("shaders/sampling")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            // No attributes: corners come from the vertex index. WebGPU still wants a buffer in slot 0.
            .vertex = .{ .stride = 4, .attributes = &.{} },
            .color_format = device.colorFormat(),
            .depth = .{ .compare = .always, .write = false },
            .cull_mode = .none,
            .bindings = &.{ .uniform, .texture, .sampler, .storage },
        });
        return .{
            .pipeline = pipeline,
            .group = try device.createBindGroup(pipeline, &.{ .{ .buffer = screen }, .{ .texture = texture }, .{ .sampler = sampler }, .{ .buffer = quad_buffer } }),
            .screen = screen,
            .indices = indices,
            .args = args,
        };
    }

    fn drawQuads(self: *SelfTest, f: *gpu.Frame) void {
        const q = self.quads;
        const size = self.device.size();
        self.device.writeBuffer(q.screen, 0, std.mem.asBytes(&[4]f32{ @floatFromInt(size[0]), @floatFromInt(size[1]), 0, 0 }));
        // The box renderer's depth texture, which its earlier frames sized to the surface.
        var pass = f.beginRenderPass(.{ .clear_color = render.clear_color, .depth = self.renderer.depth, .clear_depth = 0 });
        pass.setPipeline(q.pipeline);
        pass.setBindGroup(q.group);
        pass.setVertexBuffer(q.indices);
        pass.setIndexBuffer(q.indices);
        pass.drawIndexedIndirect(q.args, 0);
        pass.end();
    }

    fn report(self: *SelfTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        // std.log rather than std.debug.print so the browser entry can forward it to the page.
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

fn distance(step: usize) f32 {
    return first_distance * std.math.pow(f32, 2, @floatFromInt(step));
}

fn clearPixel(format: gpu.TextureFormat) [4]u8 {
    var rgba: [4]u8 = undefined;
    for (render.clear_color, &rgba) |c, *b| b.* = @intFromFloat(@round(c * 255));
    return if (format == .bgra8_unorm) .{ rgba[2], rgba[1], rgba[0], rgba[3] } else rgba;
}
