//! Karis 2014, "High-Quality Temporal Supersampling"; Wyman and McGuire 2017, "Hashed Alpha Testing".

const std = @import("std");
const gpu = @import("../gpu.zig");
const steps = @import("../steps.zig");
const math = @import("math");
const shared = @import("shared.zig");
const View = @import("view.zig").View;
const Stage = @import("stage.zig").Stage;
const Quality = @import("stage.zig").Quality;
const Solids = @import("solids.zig").Solids;
const pictures = @import("pictures.zig");
const Bright = @import("meter.zig").Bright;
const wind = @import("wind.zig");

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

const blend = 0.1;
/// The fit of a Blackman-Harris window of one pixel (Karis 2014).
const upsample_sharpness = 2.29;

pub const Smoothing = struct {
    on: bool = true,
    shaken: bool = false,
    packages: []const steps.Step = &.{},
    open: ?steps.Open = null,
    picture: steps.Picture = undefined,
    motion_pipeline: ?gpu.RenderPipeline = null,
    sway_pipeline: ?gpu.RenderPipeline = null,
    wants_motion: bool = false,
    motion: ?Drawn(Way.motion.bindings().len) = null,
    sway: ?Drawn(Way.sway.bindings().len) = null,
    far_pipeline: ?gpu.RenderPipeline = null,
    far_group: ?struct { own: [far_bindings.len]gpu.Resource, made: gpu.BindGroup } = null,
    guides: ?steps.Guides = null,
    guided_size: [2]u32 = undefined,
    exposure: ?struct { pipeline: gpu.RenderPipeline, texture: gpu.Texture, group: gpu.BindGroup } = null,

    scale: ?f32 = null,
    share: f32 = 1,
    index: u32 = 0,
    worn: f32 = 0,
    phases: u32 = 8,
    fixed: ?[2]f32 = null,
    last: ?math.Mat4 = null,
    still: u32 = 0,
    last_eye: math.Vec3 = @splat(0),
    came: ?struct { math.Mat4, math.Vec3 } = null,
    last_ray: [3]math.Vec3 = undefined,
    last_wind: shared.Wind = .{},
    pipeline: gpu.RenderPipeline,
    wind_pipeline: ?gpu.RenderPipeline = null,
    uniform: gpu.Buffer,
    sampler: gpu.Sampler,
    history: ?History = null,

    fn Drawn(comptime n: usize) type {
        return struct { size: [2]u32, texture: gpu.Texture, group: ?struct { own: [n]gpu.Resource, made: gpu.BindGroup } = null };
    }

    const History = struct {
        size: [2]u32,
        textures: [2]gpu.Texture,
        current: u1 = 0,
        inputs: [2]?Input = .{ null, null },
    };

    const Input = struct {
        scene: gpu.Texture,
        depth: gpu.Texture,
        groups: [2]gpu.BindGroup,
        wind: ?struct { own: [2]gpu.Resource, groups: [2]gpu.BindGroup } = null,
    };

    pub const far_bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .storage, .storage, .storage };
    const bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .sampler };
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

    pub fn init(d: *gpu.Device) !Smoothing {
        return .{
            .pipeline = try pipelineOf(d, @embedFile("shaders/taa"), &bindings),
            .uniform = try d.createBuffer(.{ .size = @sizeOf(shared.Taa), .usage = .{ .uniform = true, .copy_dst = true } }),
            .sampler = try d.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge }),
        };
    }

    pub fn setQuality(self: *Smoothing, quality: Quality) void {
        self.share = 1;
        self.scale = switch (quality) {
            .auto => null,
            .ultra, .native => 1,
            .high, .fast => 2.0 / 3.0,
            .balanced => 0.85,
        };
        self.cut();
    }

    pub fn deinit(self: *Smoothing, d: *gpu.Device, _: std.mem.Allocator) void {
        self.close(d);
    }

    pub fn packaged(self: *const Smoothing) bool {
        return steps.rebuild.len > 0 and self.packages.len > 0;
    }

    pub fn guide(self: *Smoothing, d: *gpu.Device, size: [2]u32, drawn: bool) !void {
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

    fn close(self: *Smoothing, d: *gpu.Device) void {
        if (steps.rebuild.len == 0) return;
        const o = self.open orelse return;
        self.open = null;
        o.close(d);
    }

    pub fn cut(self: *Smoothing) void {
        self.last = null;
        self.index = 0;
        self.worn = 0;
    }

    pub fn sceneSize(self: *const Smoothing, out: [2]u32) [2]u32 {
        if (!self.on) return out;
        const s = std.math.clamp(self.scale orelse self.share * @as(f32, if (@as(u64, out[0]) * out[1] > 4_000_000) 2.0 / 3.0 else 1), 0.01, 1);
        return .{ @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out[0])) * s)))), @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(out[1])) * s)))) };
    }

    pub fn jitter(self: *const Smoothing) [2]f32 {
        if (!self.on) return .{ 0, 0 };
        if (self.fixed) |o| return o;
        if (self.packaged()) {
            const i = self.index % self.phases + 1;
            return .{ halton(i, 2) - 0.5, halton(i, 3) - 0.5 };
        }
        return offsets[self.index % offsets.len];
    }

    pub fn frameView(self: *const Smoothing, view: View, out: [2]u32) View {
        if (!self.on) return view;
        const size = self.sceneSize(out);
        var v = view;
        v.lod.proj_px *= @as(f32, @floatFromInt(size[1])) / @as(f32, @floatFromInt(out[1]));
        return jittered(v, size, self.jitter());
    }

    pub fn told(self: *Smoothing) ?*steps.Picture {
        return if (self.on and self.fixed == null) &self.picture else null;
    }

    fn noise(self: *const Smoothing) struct { u32, u32 } {
        if (!self.on) return .{ 0, 0 };
        return .{ @bitReverse(@as(u4, @truncate(self.index))), self.index +% 1 };
    }

    pub fn shake(self: *Smoothing, s: *Stage) error{ShakenNeverSmoothed}!void {
        if (self.shaken) return error.ShakenNeverSmoothed;
        self.shaken = true;
        if (!self.on) self.cut();
        s.size = self.sceneSize(s.size);
        s.view = self.frameView(s.unjittered, s.device.size());
        s.jitter = self.jitter();
        s.dither, s.salt = self.noise();
        s.last = self.last;
        s.last_wind = self.last_wind;
        s.fresh = !self.on or self.last == null and self.came == null;
    }

    pub fn draw(self: *Smoothing, s: *const Stage, solids: *const Solids, scene: pictures.Scene, bright: Bright, blades: ?gpu.Buffer, ball: [2][4]f32) !pictures.Steady {
        self.shaken = false;
        if (!self.on) return .{ .colour = scene.colour, .depth = scene.depth };
        const d = s.device;
        const view = s.unjittered;
        const out = d.size();
        const size = s.size;
        const drawn = solids.targets.?;
        const stream = solids.stream.?;
        const sways = scene.flow != null or self.packaged() or self.wants_motion or solids.motion_count != 0 or wind.on(s.last_wind) or wind.on(s.wind) and (stream.instance_count > 0 or blades != null);
        const picture = &self.picture;
        if (steps.all.len > 0) {
            picture.* = .{
                .color = scene.colour,
                .depth = scene.depth,
                .motion = if (self.packaged() or self.wants_motion) try self.motionTexture(.motion, d, size) else undefined,
                .output = undefined,
                .guides = self.guides,
                .size = size,
                .out = out,
                .jitter = .{ -s.jitter[0], -s.jitter[1] },
                .reset = self.last == null,
                .exposure = if (self.packaged()) try self.exposureTexture(d, bright) else undefined,
                .near = view.lod.near,
                .fov_y = 2 * std.math.atan(math.length(view.ray[1])),
                .seconds = s.seconds,
                .eye = view.lod.eye,
                .axes = .{ math.normalize(view.ray[0]), math.normalize(view.ray[1]), view.ray[2] },
                .to_last = undefined,
                .from_last = undefined,
            };
            if (steps.rebuild.len > 0) try self.choose(d, s.frame, picture);
        }
        const input = if (self.open == null) try self.prepare(d, out, scene) else null;
        const r = view.ray;
        const near = view.lod.near;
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
        const turned = ball[1][3] != 0 or @reduce(.Or, @as(@Vector(3, f32), ball[0][0..3].*) != @as(@Vector(3, f32), @splat(0)));
        self.still = if (self.last != null and std.meta.eql(self.last.?, view.unjittered) and !turned) self.still +| 1 else 0;
        const valid = if (self.last == null or self.fixed != null) 0 else self.still +| 1;
        const far = sways and stream.far_level_count > 0;
        const back = math.mul(previous, relative);
        self.worn += std.math.clamp((if (valid == 1) @min(4 * travel(back, near, out), 1) else 0) - self.worn, -0.125, 0.125);
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&shared.Taa{
            .reproject = @bitCast(back),
            .jitter = s.jitter,
            .scene_size = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .size = .{ @floatFromInt(out[0]), @floatFromInt(out[1]) },
            .near = near,
            .exposure = s.environment.exposureScale() * shared.light_unit,
            .blend = blend,
            .accumulate = 1 / @as(f32, @floatFromInt(self.index +| 1)),
            .sharpness = if (std.meta.eql(size, out)) 0 else upsample_sharpness,
            .valid = valid,
            .from_screen = @bitCast(from_screen),
            .last_view_proj = @bitCast(last),
            .wind = if (sways) s.wind else .{},
            .last_wind = if (came != null and sways) s.wind else s.last_wind,
            .motion_count = .{ solids.motion_count, @intFromBool(came != null), if (far) stream.far_positions else 0, 0 },
            .water = if (scene.flow) |f| f.window else if (sways) .{ 2, 0, 0, 0 } else @splat(0),
            .went = vec4(view.lod.eye - self.last_eye, 0),
            .ball_turn = ball[0],
            .ball = ball[1],
        }));
        const from = [_]gpu.Resource{ .{ .buffer = self.uniform }, .{ .texture = if (sways) drawn.scene else scene.colour }, .{ .texture = scene.depth } };
        const flow: gpu.Resource = .{ .texture = if (scene.flow) |f| f.texture else drawn.scene };
        const follows = sways and (solids.motion_count != 0 or wind.on(s.wind) or wind.on(s.last_wind));
        if (follows) {
            const ids: gpu.Resource = .{ .texture = drawn.ids };
            try self.drawOwn(.sway, s, from ++ [_]gpu.Resource{
                ids,
                .{ .buffer = stream.draws },
                .{ .buffer = stream.clusters },
                .{ .buffer = stream.instances },
                .{ .buffer = stream.materials },
                .{ .buffer = blades orelse stream.instances },
                .{ .buffer = stream.vertices },
                .{ .buffer = stream.indices },
                .{ .buffer = solids.motion orelse stream.draws },
                flow,
            }, if (far) from ++ [_]gpu.Resource{ ids, .{ .buffer = stream.instances }, .{ .buffer = stream.far_list }, .{ .buffer = stream.voxels } } else null);
        }
        const moves = [2]gpu.Resource{ if (follows) .{ .texture = self.sway.?.texture } else flow, flow };
        const tells = self.open != null or self.wants_motion;
        if (tells) try self.drawOwn(.motion, s, from ++ moves, null);
        const colour = if (steps.rebuild.len > 0 and self.open != null) packaged: {
            const p = self.open.?;
            s.passes.label("exposure");
            var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = picture.exposure } });
            pass.setPipeline(self.exposure.?.pipeline);
            pass.setBindGroup(self.exposure.?.group);
            pass.draw(3, 1);
            pass.end();
            picture.output = p.output;
            s.passes.label(p.step.name);
            try p.step.draw(p.self, s.frame, picture.*);
            break :packaged p.output;
        } else builtin_taa: {
            const groups = if (sways) try self.windGroups(d, input.?, moves) else input.?.groups;
            const h = &self.history.?;
            const write = ~h.current;
            s.passes.label("taa");
            var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = h.textures[write] } });
            pass.setPipeline(if (sways) self.wind_pipeline.? else self.pipeline);
            pass.setBindGroup(groups[write]);
            pass.draw(3, 1);
            pass.end();
            h.current = write;
            break :builtin_taa h.textures[write];
        };
        self.last = view.unjittered;
        self.last_eye = view.lod.eye;
        self.last_ray = r;
        self.last_wind = if (sways) s.wind else .{};
        self.phases = std.math.divCeil(u32, 8 * out[0] * out[1], size[0] * size[1]) catch unreachable;
        self.index +%= 1;
        return .{ .colour = colour, .depth = scene.depth, .motion = if (tells) self.motion.?.texture else null, .worn = if (self.open == null) self.worn else null };
    }

    fn choose(self: *Smoothing, d: *gpu.Device, frame: *gpu.Frame, picture: *steps.Picture) !void {
        if (self.open) |o| {
            if (self.fixed == null and o.suits(self.packages, picture.*)) return;
            self.close(d);
            self.last = null;
            picture.reset = true;
        }
        if (self.fixed != null or !self.packaged()) return;
        self.open = try steps.Open.first(&self.packages, d, frame, picture, .rgba16_float) orelse
            return if (self.packages.len == 0) std.log.info("the engine's own anti-aliasing does it", .{});
    }

    fn exposureTexture(self: *Smoothing, d: *gpu.Device, bright: Bright) !gpu.Texture {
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
                .group = try d.createBindGroup(pipeline, &.{ .{ .buffer = bright.uniform }, .{ .buffer = bright.adapted } }),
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

    fn motionTexture(self: *Smoothing, comptime way: Way, d: *gpu.Device, size: [2]u32) !gpu.Texture {
        const kept = &@field(self, @tagName(way));
        if (kept.*) |m| if (!std.meta.eql(m.size, size)) {
            d.destroyTexture(m.texture);
            kept.* = null;
        };
        if (kept.* == null) kept.* = .{ .size = size, .texture = try d.createTexture(.{ .width = size[0], .height = size[1], .format = way.format(), .usage = .{ .render_target = true, .sampled = true } }) };
        return kept.*.?.texture;
    }

    fn drawOwn(self: *Smoothing, comptime way: Way, s: *const Stage, own: [way.bindings().len]gpu.Resource, far: ?[far_bindings.len]gpu.Resource) !void {
        const d = s.device;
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
        const texture = try self.motionTexture(way, d, s.size);
        const group = &@field(self, @tagName(way)).?.group;
        if (group.* == null or !std.meta.eql(group.*.?.own, own)) group.* = .{ .own = own, .made = try d.createBindGroup(pipeline.*.?, &own) };
        s.passes.label(@tagName(way));
        var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = texture } });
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

    fn prepare(self: *Smoothing, d: *gpu.Device, out: [2]u32, scene: pictures.Scene) !*Input {
        if (self.history) |h| if (!std.meta.eql(h.size, out)) {
            for (h.textures) |t| d.destroyTexture(t);
            self.history = null;
        };
        if (self.history == null) {
            var textures: [2]gpu.Texture = undefined;
            for (&textures) |*t| t.* = try d.createTexture(.{ .width = out[0], .height = out[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
            self.history = .{ .size = out, .textures = textures };
            self.last = null;
        }
        const h = &self.history.?;
        for (h.inputs, 0..) |input, k| if (input) |in| if (std.meta.eql(in.scene, scene.colour) and std.meta.eql(in.depth, scene.depth)) {
            if (k == 1) std.mem.swap(?Input, &h.inputs[0], &h.inputs[1]);
            return &h.inputs[0].?;
        };
        var groups: [2]gpu.BindGroup = undefined;
        for (&groups, 0..) |*g, k| g.* = try d.createBindGroup(self.pipeline, &self.inputResources(scene.colour, scene.depth, k));
        h.inputs = .{ .{ .scene = scene.colour, .depth = scene.depth, .groups = groups }, h.inputs[0] };
        return &h.inputs[0].?;
    }

    fn inputResources(self: *const Smoothing, scene: gpu.Texture, depth: gpu.Texture, k: usize) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = self.uniform }, .{ .texture = scene }, .{ .texture = depth }, .{ .texture = self.history.?.textures[1 - k] }, .{ .sampler = self.sampler } };
    }

    fn windGroups(self: *Smoothing, d: *gpu.Device, input: *Input, own: [2]gpu.Resource) ![2]gpu.BindGroup {
        if (input.wind) |w| if (std.meta.eql(w.own, own)) return w.groups;
        if (self.wind_pipeline == null) self.wind_pipeline = try pipelineOf(d, @embedFile("shaders/taa_wind"), &wind_bindings);
        var groups: [2]gpu.BindGroup = undefined;
        for (&groups, 0..) |*g, k| g.* = try d.createBindGroup(self.wind_pipeline.?, &(self.inputResources(input.scene, input.depth, k) ++ own));
        input.wind = .{ .own = own, .groups = groups };
        return groups;
    }
};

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

fn across(view_proj: math.Mat4, ray: [3]math.Vec3, near: f32, offset: math.Vec3) [4][4]f32 {
    var to = view_proj;
    to[3] = .{ 0, 0, to[3][2], 0 };
    return @bitCast(math.mul(to, .{ vec4(ray[0], 0), vec4(ray[1], 0), vec4(offset / splat(near), 1 / near), vec4(ray[2], 0) }));
}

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
    try std.testing.expectApproxEqRel(0.935, travel(@bitCast(across(a.unjittered, aside.ray, 0.1, aside.lod.eye - a.lod.eye)), 0.1, size), 0.01);
}

test "reading the history between its pixels strengthens no pattern" {
    const Way = struct {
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
                if (@max(off[0], off[1]) > 2 and @min(off[0], off[1]) > 1) continue;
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
    const at: math.Vec4 = .{ 0, 0, 0.1, 5 };
    const seen = math.mulVec(@bitCast(there), at);
    const point = (a.lod.eye - b.lod.eye) + math.normalize(a.ray[2]) * splat(5);
    try std.testing.expectApproxEqAbs(math.dot(point, b.ray[2]), seen[3], 1e-3);
    try std.testing.expectApproxEqAbs(math.dot(point, b.ray[1]) / math.dot(b.ray[1], b.ray[1]), seen[1], 1e-3);
    for (@as([4]f32, at), @as([4]f32, math.mulVec(@bitCast(back), seen))) |want, got| try std.testing.expectApproxEqAbs(want, got, 1e-3);
}
