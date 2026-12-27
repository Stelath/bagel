//! Temporal anti-aliasing and render scale (milestone 5 part 3), on the renderer's frame. Every pass that rasterises
//! or reconstructs a view ray draws with the projection moved within a pixel by one of 8 Halton (2, 3) offsets, the
//! next each frame (Karis 2014, "High-Quality Temporal Supersampling"); the depth pyramid and the occlusion tests use
//! that depth as it is. shaders/taa.slang then blends the frame into a history of the surface's size, which the tone
//! pass reads. The scene may be drawn at a fraction of the surface (`scale`); the same pass fills the history at full
//! size from it. The band's dither, the splats' keep and the alpha test's cutoff change with the frame, so they
//! resolve to coverage (Wyman and McGuire 2017, "Hashed Alpha Testing").

const std = @import("std");
const gpu = @import("../gpu.zig");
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

/// The current frame's weight once the history holds ten frames; before, every frame since the cut weighs the same, so
/// a still camera converges in as many.
const blend = 0.1;
/// With the scene smaller than the surface, a sample counts for less the further it is from the pixel's centre:
/// exp(-sharpness d^2), d in output pixels, the fit of a Blackman-Harris window of one pixel (Karis 2014).
const upsample_sharpness = 2.29;

pub const Taa = struct {
    /// Off, every frame is drawn alone, at pixel centres, at the surface's size and with the dithers fixed.
    on: bool = true,
    /// With `on`, the scene is drawn at this fraction of the surface's size, at most 1. Null: 1, or 2/3 on a surface
    /// of more than 4 million pixels, taken for a dense screen's, where it halves the frame (docs/plan.md, part 3).
    scale: ?f32 = null,
    /// Frames since the last cut: this frame's jitter is `offsets[index % 8]`. The self-test sets it after a cut.
    index: u32 = 0,
    /// Draws every frame alone, its projection moved by this many pixels instead of the next offset, for a
    /// supersampled reference.
    fixed: ?[2]f32 = null,
    /// Last frame's view without jitter; null for no history.
    last: ?math.Mat4 = null,
    pipeline: gpu.RenderPipeline,
    uniform: gpu.Buffer,
    sampler: gpu.Sampler,
    history: ?History = null,

    const History = struct {
        size: [2]u32,
        /// `rgba16_float`: rgb linear scene-referred light, a the reversed depth of the sample it came from.
        textures: [2]gpu.Texture,
        /// The one written last.
        current: u1 = 0,
        /// The groups of the last two scenes drawn from, the latest first: the scene target and the scene with the
        /// water over it (src/render/water.zig) take turns as the water comes into view, and neither is made again.
        inputs: [2]?Input = .{ null, null },
        /// The tone pass reads texture k.
        tone_groups: [2]gpu.BindGroup,
    };

    pub const Motion = struct { ids: gpu.Texture, draws: gpu.Buffer, instances: gpu.Buffer, now: shared.Wind, last: shared.Wind };
    const Input = struct {
        ids: gpu.Texture,
        draws: gpu.Buffer,
        instances: gpu.Buffer,
        scene: gpu.Texture,
        depth: gpu.Texture,
        /// The pass writing texture k reads the other.
        groups: [2]gpu.BindGroup,
    };

    pub fn init(d: *gpu.Device) !Taa {
        return .{
            .pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/taa")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                .cull_mode = .none,
                .bindings = &.{ .uniform, .texture, .texture, .texture, .sampler, .texture, .storage, .storage },
            }),
            .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Taa), .usage = .{ .uniform = true, .copy_dst = true } }),
            .sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
        };
    }

    /// Drops the history: the next frame is drawn alone and the jitter starts again. For a camera that jumps.
    pub fn cut(self: *Taa) void {
        self.last = null;
        self.index = 0;
    }

    /// The scene's size for a surface of `out` pixels.
    pub fn sceneSize(self: *const Taa, out: [2]u32) [2]u32 {
        if (!self.on) return out;
        const s = std.math.clamp(self.scale orelse @as(f32, if (@as(u64, out[0]) * out[1] > 4_000_000) 2.0 / 3.0 else 1), 0.01, 1);
        return .{ @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out[0])) * s)))), @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out[1])) * s)))) };
    }

    pub fn jitter(self: *const Taa) [2]f32 {
        if (!self.on) return .{ 0, 0 };
        return self.fixed orelse offsets[self.index % offsets.len];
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
    /// jitter, `exposure` the tone pass's.
    pub fn draw(self: *Taa, d: *gpu.Device, frame: *gpu.Frame, view: View, scene: gpu.Texture, depth: gpu.Texture, exposure: f32, tone: gpu.RenderPipeline, tone_uniform: gpu.Buffer, adapted: gpu.Buffer, motion: Motion) !gpu.BindGroup {
        const out = d.size();
        const groups = try self.prepare(d, out, scene, depth, tone, tone_uniform, adapted, motion);
        const h = &self.history.?;
        const size = self.sceneSize(out);
        const write = ~h.current;
        const r = view.ray;
        const near = view.lod.near;
        // (ndc x, ndc y, depth, 1) to the point's position times its depth: eye * depth + near * ray, w the depth.
        const from_screen: math.Mat4 = .{ vec4(r[0] * splat(near), 0), vec4(r[1] * splat(near), 0), vec4(view.lod.eye, 1), vec4(r[2] * splat(near), 0) };
        const o = self.jitter();
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&shared.Taa{
            .reproject = @bitCast(math.mul(self.last orelse view.unjittered, from_screen)),
            .jitter = o,
            .scene_size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .size = .{ @floatFromInt(out[0]), @floatFromInt(out[1]) },
            .near = near,
            .exposure = exposure,
            .blend = blend,
            .accumulate = 1 / @as(f32, @floatFromInt(self.index +| 1)),
            .sharpness = if (std.meta.eql(size, out)) 0 else upsample_sharpness,
            .valid = if (self.last == null or self.fixed != null) 0 else if (std.meta.eql(self.last.?, view.unjittered)) 2 else 1,
            .from_screen = @bitCast(from_screen),
            .last_view_proj = @bitCast(self.last orelse view.unjittered),
            .wind = motion.now,
            .last_wind = motion.last,
        }));
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = h.textures[write] } });
        pass.setPipeline(self.pipeline);
        pass.setBindGroup(groups[write]);
        pass.draw(3, 1);
        pass.end();
        h.current = write;
        self.last = view.unjittered;
        self.index +%= 1;
        return h.tone_groups[write];
    }

    /// The history at the surface's size, and the groups reading this frame's targets; a new size drops the history.
    fn prepare(self: *Taa, d: *gpu.Device, out: [2]u32, scene: gpu.Texture, depth: gpu.Texture, tone: gpu.RenderPipeline, tone_uniform: gpu.Buffer, adapted: gpu.Buffer, motion: Motion) ![2]gpu.BindGroup {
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
        for (h.inputs, 0..) |input, k| if (input) |in| if (std.meta.eql(in.scene, scene) and std.meta.eql(in.depth, depth) and std.meta.eql(in.ids, motion.ids) and std.meta.eql(in.draws, motion.draws) and std.meta.eql(in.instances, motion.instances)) {
            if (k == 1) std.mem.swap(?Input, &h.inputs[0], &h.inputs[1]);
            return in.groups;
        };
        var groups: [2]gpu.BindGroup = undefined;
        for (&groups, 0..) |*g, k| g.* = try d.createBindGroup(self.pipeline, &.{ .{ .buffer = self.uniform }, .{ .texture = scene }, .{ .texture = depth }, .{ .texture = h.textures[1 - k] }, .{ .sampler = self.sampler }, .{ .texture = motion.ids }, .{ .buffer = motion.draws }, .{ .buffer = motion.instances } });
        h.inputs = .{ .{ .scene = scene, .depth = depth, .ids = motion.ids, .draws = motion.draws, .instances = motion.instances, .groups = groups }, h.inputs[0] };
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
