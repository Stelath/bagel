//! What the camera, the eye and the colourist add once the scene is lit (`Environment.lens`, `.eyes` and `.grade`), in the renderer's frame
//! only while there is any of it:
//!
//! - Depth of field (shaders/blur.slang, blurtiles.slang, blurgather.slang), before the anti-aliasing: four passes, at
//!   half the scene's size but the last.
//! - Motion blur, over the anti-aliased picture: two passes (shaders/smear.slang) along the motion that the anti-aliasing
//!   finds (`Taa.motion`).
//! - Glare: the anti-aliased picture halved down to under 16 rows and added up again (shaders/glare.slang), and the
//!   sun's own, which is too bright for the scene's target, drawn from its true light by the share of its disc in sight
//!   (shaders/glaresun.slang).
//! - The eye's regions (`Environment.eyes`, src/render/eyes.zig): three small passes before the anti-aliasing.
//! - Softness, vignette, the grade and the grain, in the tone pass's variant (shaders/tone.slang built with LENS).

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const environment = @import("environment.zig");
const Environment = environment.Environment;
const Eyes = @import("eyes.zig").Eyes;

/// Sizes the glare is spread over at most: enough for a surface 32768 rows tall.
const max_levels = 12;
/// shaders/air.slang's SUN_RADIUS, in radians.
const sun_radius = 0.004675;
/// The sun's glare by the squared chord c to it is this over c + 1e-4 (shaders/tone.slang): as much into each octave of
/// angle from the disc's radius to a radian, so one over 2 pi times how many e-folds that is.
const sun_spread = 1.0 / (2 * std.math.pi * @log(1.0 / sun_radius));
/// The largest blur's radius, as a share of the picture's height.
/// shortcut: nearer things blur no more than this; spread the samples over smaller sizes of the scene if a game needs it.
const blur_most = 0.03;
/// Half the longest smear of what moves, as a share of the picture's height.
const smear_most = 0.04;

pub const Lens = struct {
    uniform: gpu.Buffer,
    /// One float: the share of the sun's disc in sight, as followed.
    sun_seen: gpu.Buffer,
    sampler: gpu.Sampler,
    down: gpu.RenderPipeline,
    up: gpu.RenderPipeline,
    sun: gpu.ComputePipeline,
    tone: gpu.RenderPipeline,
    coc: gpu.RenderPipeline,
    tiles: gpu.ComputePipeline,
    gather: gpu.RenderPipeline,
    over: gpu.RenderPipeline,
    smear_tiles: gpu.ComputePipeline,
    smear_over: gpu.RenderPipeline,
    /// The tone pass reads it while there is no glare.
    black: gpu.Texture,
    frame: u32 = 0,
    /// The last frame's view, without jitter.
    last: ?math.Mat4 = null,
    eyes: Eyes,
    glare: ?Glare = null,
    field: ?Field = null,
    smeared: ?Smeared = null,
    /// By the texture each reads.
    down_groups: Groups = .{},
    sun_groups: Groups = .{},
    tone_groups: Groups = .{},

    const Glare = struct {
        /// Of the surface.
        size: [2]u32,
        levels: [max_levels]gpu.Texture,
        /// Reading level k.
        groups: [max_levels]gpu.BindGroup,
        count: usize,
    };

    /// The depth of field's, for one size of the scene.
    const Field = struct {
        half: gpu.Texture,
        tile_groups: u32,
        gathered: gpu.Texture,
        /// The scene with the blur over it, at its size.
        blurred: gpu.Texture,
        coc_groups: Groups = .{},
        tile_group: gpu.BindGroup,
        gather_group: gpu.BindGroup,
        over_groups: Groups = .{},
    };

    /// The motion blur's, for one motion texture and one size of the surface.
    const Smeared = struct {
        motion: gpu.Texture,
        size: [2]u32,
        tiles: gpu.Buffer,
        tile_groups: u32,
        tile_group: gpu.BindGroup,
        texture: gpu.Texture,
        over_groups: Groups = .{},
    };

    /// Bind groups by the texture they read, since groups are never freed: the scene with and without water, and the two
    /// histories of the anti-aliasing.
    pub const Groups = struct {
        items: [4]?struct { texture: gpu.Texture, group: gpu.BindGroup } = @splat(null),
        next: usize = 0,

        pub fn get(self: *Groups, d: *gpu.Device, pipeline: anytype, texture: gpu.Texture, resources: []const gpu.Resource) !gpu.BindGroup {
            for (self.items) |item| if (item) |i| if (std.meta.eql(i.texture, texture)) return i.group;
            const group = try d.createBindGroup(pipeline, resources);
            self.items[self.next] = .{ .texture = texture, .group = group };
            self.next = (self.next + 1) % self.items.len;
            return group;
        }
    };

    pub fn wanted(e: Environment) bool {
        return e.lens.on() or e.eyes != null or !std.meta.eql(e.grade, environment.Grade{});
    }

    pub fn init(d: *gpu.Device) !Lens {
        const glare = try d.createShaderModule(@embedFile("shaders/glare"));
        const field = try d.createShaderModule(@embedFile("shaders/blur"));
        const l: Lens = .{
            .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Lens), .usage = .{ .uniform = true, .copy_dst = true } }),
            .sun_seen = try d.createBuffer(.{ .size = 4, .usage = .{ .storage = true, .copy_dst = true } }),
            .sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
            .down = try pass(d, glare, "fs_down", .rgba16_float, .none, &.{ .texture, .sampler }),
            .up = try pass(d, glare, "fs_up", .rgba16_float, .over, &.{ .texture, .sampler }),
            .sun = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/glaresun")), .entry = "cs_main", .workgroup_size = 1, .bindings = &.{ .uniform, .texture, .texture, .storage } }),
            .tone = try pass(d, try d.createShaderModule(@embedFile("shaders/tone_lens")), "fs_main", d.colorFormat(), .none, &.{ .uniform, .texture, .storage, .uniform, .texture, .sampler, .storage, .storage }),
            .eyes = try .init(d),
            .coc = try pass(d, field, "fs_coc", .rgba16_float, .none, &.{ .uniform, .texture, .texture }),
            .tiles = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/blurtiles")), .entry = "cs_main", .workgroup_size = 64, .bindings = &.{ .uniform, .texture, .storage } }),
            .gather = try pass(d, try d.createShaderModule(@embedFile("shaders/blurgather")), "fs_gather", .rgba16_float, .none, &.{ .uniform, .texture, .storage }),
            .over = try pass(d, field, "fs_over", .rgba16_float, .none, &.{ .uniform, .texture, .texture, .texture, .texture }),
            .smear_tiles = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/smear_tiles")), .entry = "cs_main", .workgroup_size = 64, .bindings = &.{ .uniform, .texture, .storage } }),
            .smear_over = try pass(d, try d.createShaderModule(@embedFile("shaders/smear")), "fs_main", .rgba16_float, .none, &.{ .uniform, .texture, .texture, .storage, .texture }),
            .black = try d.createTexture(.{ .width = 1, .height = 1, .format = .rgba16_float, .usage = .{ .sampled = true, .copy_dst = true } }),
        };
        d.writeTexture(l.black, 0, 0, &@as([8]u8, @splat(0)));
        d.writeBuffer(l.sun_seen, 0, &@as([4]u8, @splat(0)));
        return l;
    }

    fn pass(d: *gpu.Device, module: gpu.ShaderModule, entry: [:0]const u8, format: gpu.TextureFormat, blend: gpu.Blend, bindings: []const gpu.Binding) !gpu.RenderPipeline {
        return d.createRenderPipeline(.{ .module = module, .vertex_entry = "vs_main", .fragment_entry = entry, .color_format = format, .cull_mode = .none, .blend = blend, .bindings = bindings });
    }

    /// Drops everything made for the renderer's targets, which have gone.
    pub fn forget(self: *Lens, d: *gpu.Device) void {
        if (self.glare) |g| for (g.levels[0..g.count]) |t| d.destroyTexture(t);
        if (self.field) |f| for ([_]gpu.Texture{ f.half, f.gathered, f.blurred }) |t| d.destroyTexture(t);
        if (self.smeared) |s| d.destroyTexture(s.texture);
        self.glare = null;
        self.field = null;
        self.smeared = null;
        self.down_groups = .{};
        self.sun_groups = .{};
        self.tone_groups = .{};
        self.eyes.sum_groups = .{};
    }

    /// Before the frame's other calls: `view` without jitter, `proj_px` and `size` the scene's; `cut` when there is no
    /// frame before this one to follow on from.
    pub fn prepare(self: *Lens, d: *gpu.Device, view: render.View, proj_px: f32, e: Environment, size: [2]u32, seconds: f32, cut: bool) !void {
        const l = e.lens;
        const g = e.grade;
        const out = d.size();
        if (self.glare) |made| if (!std.meta.eql(made.size, out)) self.forget(d);
        const rows = @as(f32, @floatFromInt(out[1])) / 1080;
        const sun = e.sunDirection();
        const ray = view.ray;
        const ahead = math.dot(ray[2], sun);
        const light = e.sunLight(@max(view.lod.eye[1], 0)) * @as(math.Vec3, @splat(1.0 / @as(f32, render.light_unit)));
        // The disc as shaders/sky.slang draws it: its light over its solid angle, scaled into the scene's target.
        const disc = light / @as(math.Vec3, @splat(std.math.pi * sun_radius * sun_radius));
        const shown = @min(1, 30000 / @max(@reduce(.Max, disc), 1e-6));
        // The front glass catches less the further the sun is off its axis.
        const spread_by = l.glare * (if (view.wide() == 0) @max(ahead, 0) else 0.5 + 0.5 * ahead) * sun_spread;
        const scattered = light * @as(math.Vec3, @splat(spread_by));
        const forward = if (view.wide() == 0) @max(ahead, 1e-6) else @max(render.bent(view.wide(), std.math.acos(std.math.clamp(ahead, -1, 1)), ahead), 1e-6);
        const x = math.dot(ray[0], sun) / math.dot(ray[0], ray[0]) / forward;
        const y = math.dot(ray[1], sun) / math.dot(ray[1], ray[1]) / forward;
        const half_px = proj_px / 2;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&shared.Lens{
            .ray_x = vec4(ray[0], std.math.clamp(l.droplets, 0, 1)),
            .ray_y = vec4(ray[1], @floatCast(@mod(e.seconds, 3600))),
            .ray_z = vec4(ray[2], view.wide()),
            .sun = vec4(sun, @max(shown * (0.2126 * disc[0] + 0.7152 * disc[1] + 0.0722 * disc[2]), 1e-6)),
            .sun_glare = vec4(scattered, if (l.glare > 0) e.weather.cloudMean(sun[1]).share else 0),
            .sun_at = .{ x * 0.5 + 0.5, 0.5 - y * 0.5, sun_radius / math.length(ray[0]) / 2, sun_radius / math.length(ray[1]) / 2 },
            .mix_r = g.mix[0] ++ .{g.saturation},
            .mix_g = g.mix[1] ++ .{if (l.droplets > 0) l.droplet_blur else 0},
            .mix_b = g.mix[2] ++ .{std.math.clamp(l.droplet_odd, 0, 1)},
            .slope = g.slope ++ .{0},
            .offset = g.offset ++ .{0},
            .power = g.power ++ .{0},
            .white = g.white ++ .{@max(l.sharpen, 0)},
            .sun_rate = if (cut) 1 else 1 - @exp(-8 * @max(seconds, 0)),
            .glare = l.glare,
            // A point at `z` metres is seen through every part of the opening, over aperture * |1 / z - 1 / focus|
            // radians; and reversed depth is near / z.
            .blur = l.aperture / 2 * half_px / view.lod.near,
            .sharp = view.lod.near / @max(l.focus, view.lod.near),
            .blur_most = blurMost(size),
            .softness = l.softness * rows,
            .corner_softness = l.corner_softness * rows,
            .vignette = l.vignette,
            .grain = l.grain,
            .grain_cell = @max(1.4 * rows, 1),
            .frame = self.frame,
            // Smears show while the camera moves, and the few samples' noise while it stands.
            .bend = .{ l.distortion, std.math.pow(f32, @as(f32, @floatFromInt(out[0])) / @as(f32, @floatFromInt(out[1])), 2), smeared(l.shutter, seconds), @max(1, smear_most * @as(f32, @floatFromInt(size[1]))) },
            // Over a tenth of a second.
            .eyes = if (e.eyes) |eyes| .{ eyes.bright, eyes.dark, eyes.white, if (cut) 1 else 1 - @exp(-10 * @max(seconds, 0.001)) } else @splat(0),
            .blur_follow = if (self.last) |last| if (std.meta.eql(last, view.unjittered)) 0.2 else 1 else 0,
        }));
        self.last = view.unjittered;
        self.frame +%= 1;
    }

    /// In pixels of half the scene's size.
    fn blurMost(size: [2]u32) f32 {
        return @max(1, blur_most * @as(f32, @floatFromInt(size[1])) / 2);
    }

    /// `scene` with what stands off the sharp distance blurred. Four passes.
    pub fn blur(self: *Lens, d: *gpu.Device, frame: *gpu.Frame, scene: gpu.Texture, depth: gpu.Texture, size: [2]u32) !gpu.Texture {
        if (self.field == null) {
            const half: [2]u32 = .{ (size[0] + 1) / 2, (size[1] + 1) / 2 };
            const tile: u32 = @intFromFloat(@ceil(blurMost(size)));
            const usage: gpu.TextureUsage = .{ .render_target = true, .sampled = true };
            const count: [2]u32 = .{ (half[0] + tile - 1) / tile, (half[1] + tile - 1) / tile };
            // shortcut: buffers stay until the device goes, a few KB for each size of the scene.
            const tiles = try d.createBuffer(.{ .size = count[0] * count[1] * 4, .usage = .{ .storage = true } });
            const scene_half = try d.createTexture(.{ .width = half[0], .height = half[1], .format = .rgba16_float, .usage = usage });
            const gathered = try d.createTexture(.{ .width = half[0], .height = half[1], .format = .rgba16_float, .usage = usage });
            self.field = .{
                .half = scene_half,
                .gathered = gathered,
                .blurred = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = usage }),
                .tile_groups = (count[0] * count[1] + 63) / 64,
                .tile_group = try d.createBindGroup(self.tiles, &.{ .{ .buffer = self.uniform }, .{ .texture = scene_half }, .{ .buffer = tiles } }),
                .gather_group = try d.createBindGroup(self.gather, &.{ .{ .buffer = self.uniform }, .{ .texture = scene_half }, .{ .buffer = tiles } }),
            };
        }
        const f = &self.field.?;
        const coc_group = try f.coc_groups.get(d, self.coc, scene, &.{ .{ .buffer = self.uniform }, .{ .texture = scene }, .{ .texture = depth } });
        const over_group = try f.over_groups.get(d, self.over, scene, &.{ .{ .buffer = self.uniform }, .{ .texture = scene }, .{ .texture = depth }, .{ .texture = f.half }, .{ .texture = f.gathered } });
        draw(frame, f.half, .clear, self.coc, coc_group);
        var compute = frame.beginComputePass();
        compute.setPipeline(self.tiles);
        compute.setBindGroup(f.tile_group);
        compute.dispatch(f.tile_groups);
        compute.end();
        draw(frame, f.gathered, .clear, self.gather, f.gather_group);
        draw(frame, f.blurred, .clear, self.over, over_group);
        return f.blurred;
    }

    /// `picture`, the frame's at the surface's size, with what moved smeared along its way; `motion` and `depth` are the
    /// scene's, `size` theirs. Two passes.
    pub fn smear(self: *Lens, d: *gpu.Device, frame: *gpu.Frame, picture: gpu.Texture, motion: gpu.Texture, depth: gpu.Texture, size: [2]u32) !gpu.Texture {
        const out = d.size();
        if (self.smeared) |s| if (!std.meta.eql(s.motion, motion) or !std.meta.eql(s.size, out)) {
            d.destroyTexture(s.texture);
            self.smeared = null;
            self.down_groups = .{};
            self.tone_groups = .{};
        };
        if (self.smeared == null) {
            const tile: u32 = @intFromFloat(@ceil(@max(1, smear_most * @as(f32, @floatFromInt(size[1])))));
            const count = ((size[0] + tile - 1) / tile) * ((size[1] + tile - 1) / tile);
            // shortcut: buffers stay until the device goes, a few KB for each size of the scene.
            const tiles = try d.createBuffer(.{ .size = count * 8, .usage = .{ .storage = true } });
            self.smeared = .{
                .motion = motion,
                .size = out,
                .tiles = tiles,
                .tile_groups = (count + 63) / 64,
                .tile_group = try d.createBindGroup(self.smear_tiles, &.{ .{ .buffer = self.uniform }, .{ .texture = motion }, .{ .buffer = tiles } }),
                .texture = try d.createTexture(.{ .width = out[0], .height = out[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } }),
            };
        }
        const s = &self.smeared.?;
        const over = try s.over_groups.get(d, self.smear_over, picture, &.{ .{ .buffer = self.uniform }, .{ .texture = motion }, .{ .texture = depth }, .{ .buffer = s.tiles }, .{ .texture = picture } });
        var compute = frame.beginComputePass();
        compute.setPipeline(self.smear_tiles);
        compute.setBindGroup(s.tile_group);
        compute.dispatch(s.tile_groups);
        compute.end();
        draw(frame, s.texture, .clear, self.smear_over, over);
        return s.texture;
    }

    /// Spreads the light of `picture`, the frame's at the surface's size, and looks for the sun in `scene`. Returns how
    /// many passes it took.
    pub fn spread(self: *Lens, d: *gpu.Device, frame: *gpu.Frame, scene: gpu.Texture, depth: gpu.Texture, picture: gpu.Texture) !usize {
        const out = d.size();
        if (self.glare == null) {
            self.tone_groups = .{}; // which read black in its place
            var g: Glare = .{ .size = out, .levels = undefined, .groups = undefined, .count = 0 };
            var size = out;
            while (g.count < max_levels and (g.count == 0 or size[1] >= 16)) : (g.count += 1) {
                size = .{ @max(size[0] / 2, 1), @max(size[1] / 2, 1) };
                g.levels[g.count] = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } });
                g.groups[g.count] = try d.createBindGroup(self.down, &.{ .{ .texture = g.levels[g.count] }, .{ .sampler = self.sampler } });
            }
            self.glare = g;
        }
        const g = &self.glare.?;
        var compute = frame.beginComputePass();
        compute.setPipeline(self.sun);
        compute.setBindGroup(try self.sun_groups.get(d, self.sun, scene, &.{ .{ .buffer = self.uniform }, .{ .texture = scene }, .{ .texture = depth }, .{ .buffer = self.sun_seen } }));
        compute.dispatch(1);
        compute.end();
        const first = try self.down_groups.get(d, self.down, picture, &.{ .{ .texture = picture }, .{ .sampler = self.sampler } });
        for (0..g.count) |k| draw(frame, g.levels[k], .clear, self.down, if (k == 0) first else g.groups[k - 1]);
        // Not into the first: the tone pass reads the second, whose texels are finer than any glare the eye finds.
        var k = g.count - 1;
        while (k > 1) : (k -= 1) draw(frame, g.levels[k - 1], .load, self.up, g.groups[k]);
        return 1 + g.count + (g.count -| 2);
    }

    /// The group for `tone`, reading `picture`.
    pub fn toneGroup(self: *Lens, d: *gpu.Device, tone_uniform: gpu.Buffer, picture: gpu.Texture, adapted: gpu.Buffer) !gpu.BindGroup {
        const glare = if (self.glare) |g| g.levels[@min(1, g.count - 1)] else self.black;
        return self.tone_groups.get(d, self.tone, picture, &.{
            .{ .buffer = tone_uniform }, .{ .texture = picture },      .{ .buffer = adapted },           .{ .buffer = self.uniform },
            .{ .texture = glare },       .{ .sampler = self.sampler }, .{ .buffer = self.eyes.regions }, .{ .buffer = self.sun_seen },
        });
    }
};

fn draw(frame: *gpu.Frame, to: gpu.Texture, load: gpu.LoadOp, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
    var pass = frame.beginRenderPass(.{ .color = .{ .texture = to, .load = load } });
    pass.setPipeline(pipeline);
    pass.setBindGroup(group);
    pass.draw(3, 1);
    pass.end();
}

/// The share of the way since the last frame, `seconds` ago, that is gone while the shutter is open.
pub fn smeared(shutter: f32, seconds: f32) f32 {
    return if (seconds > 0) @min(shutter / seconds, 1) else 0;
}

fn vec4(v: math.Vec3, w: f32) [4]f32 {
    return .{ v[0], v[1], v[2], w };
}

test "the sun's glare adds up to the light taken for it, and a lens or grade is wanted only when set" {
    var total: f64 = 0;
    const steps = 200000;
    for (0..steps) |i| {
        const angle = (@as(f64, @floatFromInt(i)) + 0.5) / steps * std.math.pi / 2;
        total += sun_spread / (2 - 2 * @cos(angle) + 1e-4) * 2 * std.math.pi * @sin(angle) * (std.math.pi / 2.0 / @as(f64, steps));
    }
    try std.testing.expect(total > 0.85 and total <= 1);

    var e: Environment = .{};
    try std.testing.expect(!Lens.wanted(e));
    e.grade.saturation = 0.9;
    try std.testing.expect(Lens.wanted(e));
    e = .{ .lens = .{ .grain = 0.01 } };
    try std.testing.expect(Lens.wanted(e));
    e = .{ .eyes = .{} };
    try std.testing.expect(Lens.wanted(e));
    e = .{ .lens = .{ .distortion = 0.02 } };
    try std.testing.expect(Lens.wanted(e));
    e = .{ .lens = .{ .droplets = 0.5 } };
    try std.testing.expect(Lens.wanted(e));
    e = .{ .lens = .{ .sharpen = 1 } };
    try std.testing.expect(Lens.wanted(e));
    e = .{ .lens = .{ .shutter = 1.0 / 48.0 } };
    try std.testing.expect(Lens.wanted(e));
    try std.testing.expectApproxEqAbs(@as(f32, 0.625), smeared(1.0 / 48.0, 1.0 / 30.0), 1e-6);
    // A frame shorter than the shutter's time smears all the way from the last, and one that takes no time not at all.
    try std.testing.expectEqual(@as(f32, 1), smeared(1.0 / 48.0, 1.0 / 60.0));
    try std.testing.expectEqual(@as(f32, 0), smeared(1.0 / 48.0, 0));
}

test "shaders repeat these constants" {
    try shared.expectMirrored("air.slang", .{.{ "SUN_RADIUS", sun_radius }});
}
