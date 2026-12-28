//! Temporal anti-aliasing and render scale (milestone 5 part 3), on the renderer's frame. Every pass that rasterises
//! or reconstructs a view ray draws with the projection moved within a pixel by one of 8 Halton (2, 3) offsets, the
//! next each frame (Karis 2014, "High-Quality Temporal Supersampling"); the depth pyramid and the occlusion tests use
//! that depth as it is. shaders/taa.slang then blends the frame into a history of the surface's size, which the tone
//! pass reads. The scene may be drawn at a fraction of the surface (`scale`); the same pass fills the history at full
//! size from it. The band's dither, the splats' keep and the alpha test's cutoff change with the frame, so they
//! resolve to coverage (Wyman and McGuire 2017, "Hashed Alpha Testing"). A package may do the blend instead (src/steps.zig):
//! the jitter, the scene's size and the way each pixel has come are still decided here.

const std = @import("std");
const gpu = @import("../gpu.zig");
const steps = @import("../steps.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const View = @import("renderer.zig").View;

/// The jitter, in pixels from a pixel's centre (x right, y down): Halton (2, 3) samples 1 to 8, less their mean so
/// the image does not drift by a twentieth of a pixel.
pub const offsets: [8][2]f32 = blk: {
    var o: [8][2]f32 = undefined;
    var mean: [2]f32 = .{ 0, 0 };
    for (&o, 1..) |*p, i| {
        p.* = .{ halton(i, 2), halton(i, 3) };
        for (0..2) |k| mean[k] += p[k] / o.len;
    }
    for (&o) |*p| p.* = .{ p[0] - mean[0], p[1] - mean[1] };
    break :blk o;
};

pub fn halton(index: usize, base: usize) f32 {
    var f: f32 = 1;
    var r: f32 = 0;
    var n = index;
    while (n > 0) : (n /= base) {
        f /= @floatFromInt(base);
        r += f * @as(f32, @floatFromInt(n % base));
    }
    return r;
}

/// The current frame's weight once the history holds ten frames, where the picture hardly moves: shaders/taa.slang takes more of
/// it where it does, and less at rest. Before, every frame since the cut weighs the same, so a still camera converges in as many.
const blend = 0.1;
/// With the scene smaller than the surface, a sample counts for less the further it is from the pixel's centre:
/// exp(-sharpness d^2), d in output pixels, the fit of a Blackman-Harris window of one pixel (Karis 2014).
const upsample_sharpness = 2.29;

pub const Taa = struct {
    /// Off, every frame is drawn alone, at pixel centres, at the surface's size and with the dithers fixed.
    on: bool = true,
    /// The packages that may make the picture instead, the best first; one that cannot run is dropped. `App` sets it.
    packages: []const steps.Step = &.{},
    open: ?Open = null,
    /// The last frame as a package finds it, for the steps after this one (src/render/between.zig).
    picture: steps.Picture = undefined,
    motion_pipeline: ?gpu.RenderPipeline = null,
    sway_pipeline: ?gpu.RenderPipeline = null,
    /// Draws `motion` whatever the method, for the blur of what moves. The renderer sets it each frame.
    wants_motion: bool = false,
    /// How far each of the scene's pixels has come since the last frame, `rg16_float`: its way back, in pixels.
    motion: ?Drawn(Way.motion.bindings().len) = null,
    /// How far what moves by itself has, `rgba16_float`, for `motion` and the wind pipeline: shaders/taa.slang's SWAY.
    sway: ?Drawn(Way.sway.bindings().len) = null,
    /// Draws the far voxels' over it: shaders/taa.slang's FAR.
    far_pipeline: ?gpu.RenderPipeline = null,
    far_group: ?struct { own: [far_bindings.len]gpu.Resource, made: gpu.BindGroup } = null,
    /// Whether the last frame drew `sway`.
    followed: bool = false,
    /// This frame's, for a package that takes raw light; null while none does. The scene is lit as they say.
    guides: ?steps.Guides = null,
    guided_size: [2]u32 = undefined,
    exposure: ?struct { pipeline: gpu.RenderPipeline, texture: gpu.Texture, group: gpu.BindGroup } = null,
    transforms: ?gpu.Buffer = null,
    transform_capacity: usize = 0,
    transform_count: u32 = 0,

    /// With `on`, the scene is drawn at this fraction of the surface's size, at most 1. Null: 1, or 2/3 on a surface
    /// of more than 4 million pixels, taken for a dense screen's, where it halves the frame (docs/plan.md, part 3).
    scale: ?f32 = null,
    /// The share of that size `Quality.auto` keeps.
    share: f32 = 1,
    /// Frames since the last cut: this frame's jitter is `offsets[index % 8]`. The self-test sets it after a cut.
    index: u32 = 0,
    /// How far the moving camera has worn the history, 0 to 1 where the picture goes a quarter of a pixel a frame: by an eighth a
    /// frame at most, so that what the tone pass gives back comes and goes unseen.
    worn: f32 = 0,
    /// How many jitters a package is given before they come round again.
    phases: u32 = 8,
    /// Draws every frame alone, its projection moved by this many pixels instead of the next offset, for a
    /// supersampled reference.
    fixed: ?[2]f32 = null,
    /// Last frame's view without jitter; null for no history. And its wind, all zero for none.
    last: ?math.Mat4 = null,
    /// Frames for which the view has been the last one's.
    still: u32 = 0,
    last_eye: math.Vec3 = @splat(0),
    /// Where the camera was a frame before the first after a cut, for that one's motion blur; it leaves no history.
    came: ?struct { math.Mat4, math.Vec3 } = null,
    last_ray: [3]math.Vec3 = undefined,
    last_wind: shared.Wind = .{},
    /// How the planet moved since last frame, the frame's (src/render/planet.zig); all 0 for none.
    ball: [2][4]f32 = @splat(@splat(0)),
    pipeline: gpu.RenderPipeline,
    /// shaders/taa.slang built with WIND, for frames with wind, made with the first: it reads the ids and the stream
    /// too, so has its own groups.
    wind_pipeline: ?gpu.RenderPipeline = null,
    uniform: gpu.Buffer,
    sampler: gpu.Sampler,
    history: ?History = null,

    /// The first of `packages`, at work.
    const Open = struct { package: steps.Open, tone: gpu.BindGroup };

    /// What a pass over the scene's pixels draws, from `n` resources.
    fn Drawn(comptime n: usize) type {
        return struct { size: [2]u32, texture: gpu.Texture, group: ?struct { own: [n]gpu.Resource, made: gpu.BindGroup } = null };
    }

    const History = struct {
        size: [2]u32,
        /// `rgba16_float`: rgb linear scene-referred light, a packed log depth and per-pixel age.
        textures: [2]gpu.Texture,
        /// The one written last.
        current: u1 = 0,
        /// The groups of the last two scenes drawn from, the latest first: the scene target and the scene with the
        /// water over it (src/render/water.zig) take turns as the water comes into view, and neither is made again.
        inputs: [2]?Input = .{ null, null },
        /// The tone pass reads texture k.
        tone_groups: [2]gpu.BindGroup,
    };

    const Input = struct {
        scene: gpu.Texture,
        depth: gpu.Texture,
        /// The pass writing texture k reads the other.
        groups: [2]gpu.BindGroup,
        /// The wind pipeline's, made with the first frame with wind, and again when what it reads changes.
        wind: ?struct { own: [2]gpu.Resource, groups: [2]gpu.BindGroup } = null,
    };

    /// The visibility pass's ids, then the stream's pairs, clusters, instances and materials; last the live water's flow, or how far a great waterfall's water has come.
    pub const WindResources = [10]gpu.Resource;
    /// This frame's wind, and what `sway` is drawn from, to recompute last frame's motion.
    pub const Wind = struct { wind: shared.Wind, water: [4]f32, opaque_scene: gpu.Texture, resources: WindResources, far: ?Far = null };
    /// Where there are far voxels: the ids, the instances, shaders/far.slang's list and the voxels, whose positions start at `positions`.
    pub const Far = struct { resources: [4]gpu.Resource, positions: u32 };
    pub const far_bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .storage, .storage, .storage };
    const bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .sampler };
    /// The wind pipeline's: `sway`, then the last of `WindResources`.
    const wind_bindings = bindings ++ [_]gpu.Binding{ .texture, .texture };
    pub const sway_bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .storage, .texture };

    fn pipelineOf(d: *gpu.Device, code: []const u8, b: []const gpu.Binding) !gpu.RenderPipeline {
        return d.createRenderPipeline(.{
            .module = try d.createShaderModule(code),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .cull_mode = .none,
            .bindings = b,
        });
    }

    pub fn setMotion(self: *Taa, d: *gpu.Device, objects: []const shared.Motion) !void {
        if (objects.len > self.transform_capacity) {
            const count = try std.math.ceilPowerOfTwo(usize, @max(64, objects.len));
            self.transforms = try d.createBuffer(.{ .size = count * @sizeOf(shared.Motion), .usage = .{ .storage = true, .copy_dst = true } });
            self.transform_capacity = count;
        }
        self.transform_count = @intCast(objects.len);
        if (objects.len > 0) d.writeBuffer(self.transforms.?, 0, std.mem.sliceAsBytes(objects));
    }

    pub fn init(d: *gpu.Device) !Taa {
        return .{
            .pipeline = try pipelineOf(d, @embedFile("shaders/taa"), &bindings),
            .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Taa), .usage = .{ .uniform = true, .copy_dst = true } }),
            .sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
        };
    }

    pub fn deinit(self: *Taa, d: *gpu.Device) void {
        self.close(d);
    }

    /// Whether a package is to make the picture. Known when the game is built if it has none.
    pub fn packaged(self: *const Taa) bool {
        return steps.rebuild.len > 0 and self.packages.len > 0;
    }

    /// Before anything of the frame is drawn: `guides` for a scene of `size`, if the package that is to make the picture takes
    /// raw light and the scene is drawn by passes that have them.
    pub fn guide(self: *Taa, d: *gpu.Device, size: [2]u32, drawn: bool) !void {
        if (!steps.raw) return;
        const wanted = drawn and self.on and self.fixed == null and self.packages.len > 0 and self.packages[0].raw;
        if (self.guides) |g| {
            if (wanted and std.meta.eql(self.guided_size, size)) return;
            self.guides = null;
            for ([_]gpu.Texture{ g.diffuse, g.specular, g.normal }) |t| d.destroyTexture(t);
        }
        if (!wanted) return;
        const desc: gpu.TextureDesc = .{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } };
        self.guides = .{ .diffuse = try d.createTexture(desc), .specular = try d.createTexture(desc), .normal = try d.createTexture(desc) };
        self.guided_size = size;
    }

    fn close(self: *Taa, d: *gpu.Device) void {
        if (steps.rebuild.len == 0) return;
        const o = self.open orelse return;
        self.open = null;
        o.package.close(d);
    }

    /// Drops the history: the next frame is drawn alone and the jitter starts again. For a camera that jumps.
    pub fn cut(self: *Taa) void {
        self.last = null;
        self.index = 0;
        self.worn = 0;
    }

    /// The scene's size for a surface of `out` pixels.
    pub fn sceneSize(self: *const Taa, out: [2]u32) [2]u32 {
        if (!self.on) return out;
        const s = std.math.clamp(self.scale orelse self.share * @as(f32, if (@as(u64, out[0]) * out[1] > 4_000_000) 2.0 / 3.0 else 1), 0.01, 1);
        return .{ @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out[0])) * s)))), @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out[1])) * s)))) };
    }

    pub fn jitter(self: *const Taa) [2]f32 {
        if (!self.on) return .{ 0, 0 };
        if (self.fixed) |o| return o;
        if (self.packaged()) {
            const i = self.index % self.phases + 1;
            return .{ halton(i, 2) - 0.5, halton(i, 3) - 0.5 };
        }
        return offsets[self.index % offsets.len];
    }

    /// What this frame draws with, for `view` of a surface of `out` pixels: its error counted in the scene's pixels,
    /// its projection and rays jittered.
    pub fn frameView(self: *const Taa, view: View, out: [2]u32) View {
        if (!self.on) return view;
        const size = self.sceneSize(out);
        var v = view;
        v.lod.proj_px *= @as(f32, @floatFromInt(size[1])) / @as(f32, @floatFromInt(out[1]));
        return jittered(v, size, self.jitter());
    }

    /// The view's dither and hash salt for this frame.
    pub fn noise(self: *const Taa) struct { u32, u32 } {
        if (!self.on) return .{ 0, 0 };
        return .{ @bitReverse(@as(u4, @truncate(self.index))), self.index +% 1 };
    }

    /// Blends this frame's `scene` (with its `depth`) into the history in a pass of its own, after everything that
    /// draws the scene, and returns the tone pass's group, which reads what it wrote. `view` is the frame's without
    /// jitter, `exposure` the tone pass's; `wind` this frame's, null for none.
    pub fn draw(self: *Taa, d: *gpu.Device, frame: *gpu.Frame, view: View, scene: gpu.Texture, depth: gpu.Texture, exposure: f32, tone: gpu.RenderPipeline, tone_uniform: gpu.Buffer, adapted: gpu.Buffer, wind: ?Wind, seconds: f32) !gpu.BindGroup {
        const out = d.size();
        const size = self.sceneSize(out);
        const picture = &self.picture;
        if (steps.all.len > 0) {
            picture.* = .{
                .color = scene,
                .depth = depth,
                .motion = if (self.packaged() or self.wants_motion) try self.motionTexture(.motion, d, size) else undefined,
                .output = undefined,
                .guides = self.guides,
                .size = size,
                .out = out,
                .jitter = .{ -self.jitter()[0], -self.jitter()[1] },
                .reset = self.last == null,
                .exposure = if (self.packaged()) try self.exposureTexture(d, tone_uniform, adapted) else undefined,
                .near = view.lod.near,
                .fov_y = 2 * std.math.atan(math.length(view.ray[1])),
                .seconds = seconds,
                .eye = view.lod.eye,
                .axes = .{ math.normalize(view.ray[0]), math.normalize(view.ray[1]), view.ray[2] },
                .to_last = undefined,
                .from_last = undefined,
            };
            if (steps.rebuild.len > 0) try self.choose(d, frame, picture, tone, tone_uniform, adapted);
        }
        const input = if (self.open == null) try self.prepare(d, out, scene, depth, tone, tone_uniform, adapted) else null;
        const r = view.ray;
        const near = view.lod.near;
        // (ndc x, ndc y, depth, 1) to the point's position times its depth: eye * depth + near * ray, w the depth.
        const from_screen: math.Mat4 = .{ vec4(r[0] * splat(near), 0), vec4(r[1] * splat(near), 0), vec4(view.lod.eye, 1), vec4(r[2] * splat(near), 0) };
        const came = if (self.last == null) self.came else null;
        self.came = null;
        const last, const last_eye = came orelse .{ self.last orelse view.unjittered, self.last_eye };
        var previous = last;
        previous[3] = .{ 0, 0, previous[3][2], 0 };
        var relative = from_screen;
        relative[2] = vec4(view.lod.eye - last_eye, 1);
        if (steps.between.len > 0) {
            picture.to_last = across(previous, r, near, view.lod.eye - last_eye);
            picture.from_last = if (self.last == null) picture.to_last else across(view.unjittered, self.last_ray, near, self.last_eye - view.lod.eye);
        }
        const o = self.jitter();
        const turned = self.ball[1][3] != 0 or @reduce(.Or, @as(@Vector(3, f32), self.ball[0][0..3].*) != @as(@Vector(3, f32), @splat(0)));
        self.still = if (self.last != null and std.meta.eql(self.last.?, view.unjittered) and !turned) self.still +| 1 else 0;
        const valid = if (self.last == null or self.fixed != null) 0 else self.still +| 1;
        const far = if (wind) |w| w.far else null;
        const back = math.mul(previous, relative);
        self.worn += std.math.clamp((if (valid == 1) @min(4 * travel(back, near, out), 1) else 0) - self.worn, -0.125, 0.125);
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&shared.Taa{
            .reproject = @bitCast(back),
            .jitter = o,
            .scene_size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .size = .{ @floatFromInt(out[0]), @floatFromInt(out[1]) },
            .near = near,
            .exposure = exposure,
            .blend = blend,
            .accumulate = 1 / @as(f32, @floatFromInt(self.index +| 1)),
            .sharpness = if (std.meta.eql(size, out)) 0 else upsample_sharpness,
            .valid = valid,
            .from_screen = @bitCast(from_screen),
            .last_view_proj = @bitCast(last),
            .wind = if (wind) |w| w.wind else .{},
            .last_wind = if (came != null and wind != null) wind.?.wind else self.last_wind,
            .motion_count = .{ self.transform_count, @intFromBool(came != null), if (far) |f| f.positions else 0, 0 },
            .water = if (wind) |w| w.water else @splat(0),
            .went = vec4(view.lod.eye - self.last_eye, 0),
            .ball_turn = self.ball[0],
            .ball = self.ball[1],
        }));
        // Before the lens: what it blurs no longer says which object it is.
        const from = [_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .texture = if (wind) |w| w.opaque_scene else scene }, .{ .texture = depth } };
        self.followed = if (wind) |w| self.transform_count != 0 or w.wind.field[1] > 0 or self.last_wind.field[1] > 0 else false;
        if (self.followed) try self.drawOwn(.sway, d, frame, size, from ++ wind.?.resources, if (far) |f| from ++ f.resources else null);
        if (self.open != null or self.wants_motion) try self.drawOwn(.motion, d, frame, size, from ++ self.swayed(wind.?), null);
        const tone_group = if (steps.rebuild.len > 0 and self.open != null) packaged: {
            const p = self.open.?.package;
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = picture.exposure } });
            pass.setPipeline(self.exposure.?.pipeline);
            pass.setBindGroup(self.exposure.?.group);
            pass.draw(3, 1);
            pass.end();
            picture.output = p.output;
            try p.step.draw(p.self, frame, picture.*);
            break :packaged self.open.?.tone;
        } else builtin_taa: {
            const groups = if (wind) |w| try self.windGroups(d, input.?, self.swayed(w)) else input.?.groups;
            const h = &self.history.?;
            const write = ~h.current;
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = h.textures[write] } });
            pass.setPipeline(if (wind != null) self.wind_pipeline.? else self.pipeline);
            pass.setBindGroup(groups[write]);
            pass.draw(3, 1);
            pass.end();
            h.current = write;
            break :builtin_taa h.tone_groups[write];
        };
        self.last = view.unjittered;
        self.last_eye = view.lod.eye;
        self.last_ray = r;
        self.last_wind = if (wind) |w| w.wind else .{};
        // Eight samples for each of the surface's pixels.
        self.phases = std.math.divCeil(u32, 8 * out[0] * out[1], size[0] * size[1]) catch unreachable;
        self.index +%= 1;
        return tone_group;
    }

    /// Has the first of `packages` that runs here ready for pictures like `picture`, if any does.
    fn choose(self: *Taa, d: *gpu.Device, frame: *gpu.Frame, picture: *steps.Picture, tone: gpu.RenderPipeline, tone_uniform: gpu.Buffer, adapted: gpu.Buffer) !void {
        if (self.open) |o| {
            if (self.fixed == null and o.package.suits(self.packages, picture.*)) return;
            self.close(d);
            self.last = null;
            picture.reset = true;
        }
        if (self.fixed != null or !self.packaged()) return;
        const package = try steps.Open.first(&self.packages, d, frame, picture, .rgba16_float) orelse
            return if (self.packages.len == 0) std.log.info("the engine's own anti-aliasing does it", .{});
        self.open = .{ .package = package, .tone = try d.createBindGroup(tone, &.{ .{ .buffer = tone_uniform }, .{ .texture = package.output }, .{ .buffer = adapted } }) };
    }

    fn exposureTexture(self: *Taa, d: *gpu.Device, tone_uniform: gpu.Buffer, adapted: gpu.Buffer) !gpu.Texture {
        if (self.exposure == null) {
            const pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/exposure")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .r32_float,
                .cull_mode = .none,
                .bindings = &.{ .uniform, .storage },
            });
            self.exposure = .{
                .pipeline = pipeline,
                .texture = try d.createTexture(.{ .width = 1, .height = 1, .format = .r32_float, .usage = .{ .render_target = true, .sampled = true } }),
                .group = try d.createBindGroup(pipeline, &.{ .{ .buffer = tone_uniform }, .{ .buffer = adapted } }),
            };
        }
        return self.exposure.?.texture;
    }

    const Way = enum {
        motion,
        sway,

        fn format(way: Way) gpu.TextureFormat {
            return if (way == .motion) .rg16_float else .rgba16_float;
        }

        fn bindings(comptime way: Way) []const gpu.Binding {
            return if (way == .motion) &.{ .uniform, .texture, .texture, .texture, .texture } else &sway_bindings;
        }
    };

    /// Where `drawOwn` draws.
    fn motionTexture(self: *Taa, comptime way: Way, d: *gpu.Device, size: [2]u32) !gpu.Texture {
        const kept = &@field(self, @tagName(way));
        if (kept.*) |m| if (!std.meta.eql(m.size, size)) {
            d.destroyTexture(m.texture);
            kept.* = null;
        };
        if (kept.* == null) kept.* = .{ .size = size, .texture = try d.createTexture(.{ .width = size[0], .height = size[1], .format = way.format(), .usage = .{ .render_target = true, .sampled = true } }) };
        return kept.*.?.texture;
    }

    fn drawOwn(self: *Taa, comptime way: Way, d: *gpu.Device, frame: *gpu.Frame, size: [2]u32, own: [way.bindings().len]gpu.Resource, far: ?[far_bindings.len]gpu.Resource) !void {
        const pipeline = &@field(self, @tagName(way) ++ "_pipeline");
        if (pipeline.* == null) pipeline.* = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/taa_" ++ @tagName(way))),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = way.format(),
            .cull_mode = .none,
            .bindings = way.bindings(),
        });
        if (far) |f| {
            if (self.far_pipeline == null) self.far_pipeline = try pipelineOf(d, @embedFile("shaders/taa_sway_far"), &far_bindings);
            if (self.far_group == null or !std.meta.eql(self.far_group.?.own, f)) self.far_group = .{ .own = f, .made = try d.createBindGroup(self.far_pipeline.?, &f) };
        }
        const texture = try self.motionTexture(way, d, size);
        const group = &@field(self, @tagName(way)).?.group;
        if (group.* == null or !std.meta.eql(group.*.?.own, own)) group.* = .{ .own = own, .made = try d.createBindGroup(pipeline.*.?, &own) };
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = texture } });
        pass.setPipeline(pipeline.*.?);
        pass.setBindGroup(group.*.?.made);
        pass.draw(3, 1);
        if (far != null) {
            pass.setPipeline(self.far_pipeline.?);
            pass.setBindGroup(self.far_group.?.made);
            pass.draw(3, 1);
        }
        pass.end();
    }

    /// `sway`, for which the flow stands in where nothing sways and no shader reads it, and the flow.
    fn swayed(self: *const Taa, wind: Wind) [2]gpu.Resource {
        const flow = wind.resources[wind.resources.len - 1];
        return .{ if (self.followed) .{ .texture = self.sway.?.texture } else flow, flow };
    }

    /// What the last `draw` wrote, which the tone pass reads.
    pub fn resolved(self: *const Taa) gpu.Texture {
        if (self.open) |o| return o.package.output;
        const h = self.history.?;
        return h.textures[h.current];
    }

    /// The history at the surface's size, and the groups reading this frame's targets; a new size drops the history.
    fn prepare(self: *Taa, d: *gpu.Device, out: [2]u32, scene: gpu.Texture, depth: gpu.Texture, tone: gpu.RenderPipeline, tone_uniform: gpu.Buffer, adapted: gpu.Buffer) !*Input {
        if (self.history) |h| if (!std.meta.eql(h.size, out)) {
            for (h.textures) |t| d.destroyTexture(t);
            self.history = null;
        };
        if (self.history == null) {
            var textures: [2]gpu.Texture = undefined;
            for (&textures) |*t| t.* = try d.createTexture(.{ .width = out[0], .height = out[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
            var tone_groups: [2]gpu.BindGroup = undefined;
            for (&tone_groups, textures) |*g, t| g.* = try d.createBindGroup(tone, &.{ .{ .buffer = tone_uniform }, .{ .texture = t }, .{ .buffer = adapted } });
            self.history = .{ .size = out, .textures = textures, .tone_groups = tone_groups };
            self.last = null;
        }
        const h = &self.history.?;
        for (h.inputs, 0..) |input, k| if (input) |in| if (std.meta.eql(in.scene, scene) and std.meta.eql(in.depth, depth)) {
            if (k == 1) std.mem.swap(?Input, &h.inputs[0], &h.inputs[1]);
            return &h.inputs[0].?;
        };
        var groups: [2]gpu.BindGroup = undefined;
        for (&groups, 0..) |*g, k| g.* = try d.createBindGroup(self.pipeline, &self.inputResources(scene, depth, k));
        h.inputs = .{ .{ .scene = scene, .depth = depth, .groups = groups }, h.inputs[0] };
        return &h.inputs[0].?;
    }

    /// What the pass writing history texture k reads, before the wind pipeline's own.
    fn inputResources(self: *const Taa, scene: gpu.Texture, depth: gpu.Texture, k: usize) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = self.uniform }, .{ .texture = scene }, .{ .texture = depth }, .{ .texture = self.history.?.textures[1 - k] }, .{ .sampler = self.sampler } };
    }

    fn windGroups(self: *Taa, d: *gpu.Device, input: *Input, own: [2]gpu.Resource) ![2]gpu.BindGroup {
        if (input.wind) |w| if (std.meta.eql(w.own, own)) return w.groups;
        if (self.wind_pipeline == null) self.wind_pipeline = try pipelineOf(d, @embedFile("shaders/taa_wind"), &wind_bindings);
        var groups: [2]gpu.BindGroup = undefined;
        for (&groups, 0..) |*g, k| g.* = try d.createBindGroup(self.wind_pipeline.?, &(self.inputResources(input.scene, input.depth, k) ++ own));
        input.wind = .{ .own = own, .groups = groups };
        return groups;
    }
};

/// `view` drawn onto `size` pixels with every pixel's centre sampling the point `offset` pixels from it (x right, y
/// down): its projection moved in clip space and its rays to match. `unjittered` keeps the view as it was.
pub fn jittered(view: View, size: [2]u32, offset: [2]f32) View {
    const j: [2]f32 = .{ -2 * offset[0] / @as(f32, @floatFromInt(size[0])), 2 * offset[1] / @as(f32, @floatFromInt(size[1])) };
    var v = view;
    for (&v.view_proj) |*column| {
        column[0] += j[0] * column[3];
        column[1] += j[1] * column[3];
    }
    v.ray[2] = view.ray[2] - view.ray[0] * splat(j[0]) - view.ray[1] * splat(j[1]);
    return v;
}

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}

fn vec4(v: math.Vec3, w: f32) math.Vec4 {
    return .{ v[0], v[1], v[2], w };
}

/// From the clip space of a camera with these `ray`s and `near` plane to that of the one with `view_proj`, from which the
/// first stands `offset` away. Neither position is in it, so it is as exact far from the world's origin.
fn across(view_proj: math.Mat4, ray: [3]math.Vec3, near: f32, offset: math.Vec3) [4][4]f32 {
    var to = view_proj;
    to[3] = .{ 0, 0, to[3][2], 0 };
    return @bitCast(math.mul(to, .{ vec4(ray[0], 0), vec4(ray[1], 0), vec4(offset / splat(near), 1 / near), vec4(ray[2], 0) }));
}

/// Pixels of `size` the picture went since last frame, whose clip space `back` leads to: the mean of the points half way to its
/// four corners, ten metres off.
fn travel(back: math.Mat4, near: f32, size: [2]u32) f32 {
    var sum: f32 = 0;
    for ([_][2]f32{ .{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ -0.5, 0.5 }, .{ 0.5, 0.5 } }) |at| {
        const was = math.mulVec(back, .{ at[0], at[1], near / 10, 1 });
        const x = (was[0] / was[3] - at[0]) * @as(f32, @floatFromInt(size[0]));
        const y = (was[1] / was[3] - at[1]) * @as(f32, @floatFromInt(size[1]));
        sum += 0.125 * @sqrt(x * x + y * y);
    }
    return sum;
}

test "how far the picture goes" {
    const size: [2]u32 = .{ 1920, 1080 };
    const a: View = .init(size, .{ 0, 2, 0 }, .{ 0, 2, -10 }, std.math.pi / 3.0, 0.1);
    const aside: View = .init(size, .{ 0.01, 2, 0 }, .{ 0.01, 2, -10 }, std.math.pi / 3.0, 0.1);
    try std.testing.expectApproxEqAbs(0, travel(@bitCast(across(a.unjittered, a.ray, 0.1, @splat(0))), 0.1, size), 1e-3);
    // A centimetre aside, ten metres off, where a pixel spans 2 * 10 * tan(30 degrees) / 1080 metres.
    try std.testing.expectApproxEqRel(0.935, travel(@bitCast(across(a.unjittered, aside.ray, 0.1, aside.lod.eye - a.lod.eye)), 0.1, size), 0.01);
}

// The weights of `lanczos` in shaders/taa.slang: what one reading makes stronger, the next readings build up.
test "reading the history between its pixels strengthens no pattern" {
    const Way = struct {
        /// Of the texels from two before to three after: their weights for a point `f` past the third.
        fn weights(f: f32) [6]f32 {
            var w: [6]f32 = undefined;
            for (&w, 0..) |*x, i| {
                const d = std.math.pi * (@as(f32, @floatFromInt(i)) - 2 - f);
                x.* = 3 * @sin(d) * @sin(d / 3) / (d * d);
            }
            return w;
        }
    };
    var most: f32 = 0;
    for (0..10) |i| for (0..10) |j| {
        const x = Way.weights((@as(f32, @floatFromInt(i)) + 0.5) / 10);
        const y = Way.weights((@as(f32, @floatFromInt(j)) + 0.5) / 10);
        for (0..11) |k| for (0..21) |l| {
            const wave: [2]f32 = .{ std.math.tau * @as(f32, @floatFromInt(k)) / 20, std.math.tau * (@as(f32, @floatFromInt(l)) / 20 - 0.5) };
            var sum: [3]f32 = @splat(0);
            for (x, 0..) |a, m| for (y, 0..) |b, n| {
                const off = .{ @abs(@as(f32, @floatFromInt(m)) - 2.5), @abs(@as(f32, @floatFromInt(n)) - 2.5) };
                if (@max(off[0], off[1]) > 2 and @min(off[0], off[1]) > 1) continue; // the outer corners
                const phase = wave[0] * @as(f32, @floatFromInt(m)) + wave[1] * @as(f32, @floatFromInt(n));
                sum[0] += a * b * @cos(phase);
                sum[1] += a * b * @sin(phase);
                sum[2] += a * b;
            };
            most = @max(most, @sqrt(sum[0] * sum[0] + sum[1] * sum[1]) / sum[2]);
        };
    };
    try std.testing.expect(most < 1.05);
}

test "a point goes to the last frame's clip space and back" {
    const a: View = .init(.{ 16, 9 }, .{ 9000, 2, -3000 }, .{ 9001, 2.2, -3002 }, 0.9, 0.1);
    const b: View = .init(.{ 16, 9 }, .{ 9000.3, 2.1, -3000.2 }, .{ 9001.1, 2.2, -3002 }, 0.9, 0.1);
    const there = across(b.unjittered, a.ray, 0.1, a.lod.eye - b.lod.eye);
    const back = across(a.unjittered, b.ray, 0.1, b.lod.eye - a.lod.eye);
    // Five metres straight ahead of the first camera.
    const at: math.Vec4 = .{ 0, 0, 0.1, 5 };
    const seen = math.mulVec(@bitCast(there), at);
    const point = (a.lod.eye - b.lod.eye) + math.normalize(a.ray[2]) * splat(5);
    try std.testing.expectApproxEqAbs(math.dot(point, b.ray[2]), seen[3], 1e-3);
    try std.testing.expectApproxEqAbs(math.dot(point, b.ray[1]) / math.dot(b.ray[1], b.ray[1]), seen[1], 1e-3);
    for (@as([4]f32, at), @as([4]f32, math.mulVec(@bitCast(back), seen))) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-3);
}
