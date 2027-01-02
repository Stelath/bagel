const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("math");
const shared = @import("shared.zig");
const Stage = @import("stage.zig").Stage;
const view_layer = @import("view.zig");
const environment = @import("environment.zig");
const Environment = environment.Environment;
const Eyes = @import("eyes.zig").Eyes;
const Bounced = @import("lighting.zig").Bounced;
const Bright = @import("meter.zig").Bright;
const pictures = @import("pictures.zig");
const PictureGroups = pictures.PictureGroups;

const max_levels = 12;
const sun_radius = 0.004675;
const sun_spread = 1.0 / (2 * std.math.pi * @log(1.0 / sun_radius));
const blur_most = 0.03;
const smear_most = 0.04;

pub const Lens = struct {
    uniform: gpu.Buffer,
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
    black: gpu.Texture,
    frame: u32 = 0,
    last: ?math.Mat4 = null,
    eyes: Eyes,
    glare: ?Glare = null,
    field: ?Field = null,
    smeared: ?Smeared = null,
    down_groups: PictureGroups = .{},
    sun_groups: PictureGroups = .{},
    tone_groups: PictureGroups = .{},

    const Glare = struct {
        size: [2]u32,
        levels: [max_levels]gpu.Texture,
        groups: [max_levels]gpu.BindGroup,
        count: usize,
    };

    const Field = struct {
        half: gpu.Texture,
        tile_groups: u32,
        gathered: gpu.Texture,
        blurred: gpu.Texture,
        coc_groups: PictureGroups = .{},
        tile_group: gpu.BindGroup,
        gather_group: gpu.BindGroup,
        over_groups: PictureGroups = .{},
    };

    const Smeared = struct {
        motion: gpu.Texture,
        size: [2]u32,
        tiles: gpu.Buffer,
        tile_groups: u32,
        tile_group: gpu.BindGroup,
        texture: gpu.Texture,
        over_groups: PictureGroups = .{},
    };

    fn wanted(e: Environment) bool {
        return e.lens.on() or e.eyes != null or !std.meta.eql(e.grade, environment.Grade{});
    }

    pub fn ready(held: *?Lens, s: *const Stage) !?*Lens {
        if (!wanted(s.environment.*)) return null;
        if (held.* == null) held.* = try .init(s.device);
        held.*.?.prepare(s);
        return &held.*.?;
    }

    fn init(d: *gpu.Device) !Lens {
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

    fn prepare(self: *Lens, s: *const Stage) void {
        const d = s.device;
        const view = s.unjittered;
        const e = s.environment;
        const l = e.lens;
        const g = e.grade;
        const out = d.size();
        if (self.glare) |made| if (!std.meta.eql(made.size, out)) self.forget(d);
        const rows = @as(f32, @floatFromInt(out[1])) / 1080;
        const sun = e.sunDirection();
        const ray = view.ray;
        const ahead = math.dot(ray[2], sun);
        const light = e.sunLight(@max(view.lod.eye[1], 0)) * @as(math.Vec3, @splat(1.0 / @as(f32, shared.light_unit)));
        const disc = light / @as(math.Vec3, @splat(std.math.pi * sun_radius * sun_radius));
        const shown = @min(1, 30000 / @max(@reduce(.Max, disc), 1e-6));
        const spread_by = l.glare * (if (view.wide() == 0) @max(ahead, 0) else 0.5 + 0.5 * ahead) * sun_spread;
        const scattered = light * @as(math.Vec3, @splat(spread_by));
        const forward = if (view.wide() == 0) @max(ahead, 1e-6) else @max(view_layer.bent(view.wide(), std.math.acos(std.math.clamp(ahead, -1, 1)), ahead), 1e-6);
        const x = math.dot(ray[0], sun) / math.dot(ray[0], ray[0]) / forward;
        const y = math.dot(ray[1], sun) / math.dot(ray[1], ray[1]) / forward;
        const half_px = s.view.lod.proj_px / 2;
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
            .slope = g.slope ++ .{@as(f32, @floatFromInt(l.drops.len))},
            .drops = laid(l.drops),
            .offset = g.offset ++ .{0},
            .power = g.power ++ .{0},
            .white = g.white ++ .{@max(l.sharpen, 0)},
            .sun_rate = if (s.fresh) 1 else 1 - @exp(-8 * @max(s.seconds, 0)),
            .glare = l.glare,
            .blur = l.aperture / 2 * half_px / view.lod.near,
            .sharp = view.lod.near / @max(l.focus, view.lod.near),
            .blur_most = blurMost(s.size),
            .softness = l.softness * rows,
            .corner_softness = l.corner_softness * rows,
            .vignette = l.vignette,
            .grain = l.grain,
            .grain_cell = @max(1.4 * rows, 1),
            .frame = self.frame,
            .bend = .{ l.distortion, std.math.pow(f32, @as(f32, @floatFromInt(out[0])) / @as(f32, @floatFromInt(out[1])), 2), l.open(s.seconds), @max(1, smear_most * @as(f32, @floatFromInt(s.size[1]))) },
            .eyes = if (e.eyes) |eyes| .{ eyes.bright, eyes.dark, eyes.white, if (s.fresh) 1 else 1 - @exp(-10 * @max(s.seconds, 0.001)) } else @splat(0),
            .blur_follow = if (self.last) |last| if (std.meta.eql(last, view.unjittered)) 0.2 else 1 else 0,
        }));
        self.last = view.unjittered;
        self.frame +%= 1;
    }

    fn blurMost(size: [2]u32) f32 {
        return @max(1, blur_most * @as(f32, @floatFromInt(size[1])) / 2);
    }

    pub fn focus(self: *Lens, s: *const Stage, scene: *pictures.Scene, bright: Bright, bounced: *const Bounced) !void {
        if (s.environment.lens.aperture > 0) scene.colour = try self.blur(s, scene.*);
        if (s.environment.eyes != null) try self.eyes.draw(s, self.uniform, bright, bounced, scene.colour);
    }

    fn blur(self: *Lens, s: *const Stage, scene: pictures.Scene) !gpu.Texture {
        const d = s.device;
        const size = s.size;
        if (self.field == null) {
            const half: [2]u32 = .{ (size[0] + 1) / 2, (size[1] + 1) / 2 };
            const tile: u32 = @intFromFloat(@ceil(blurMost(size)));
            const usage: gpu.TextureUsage = .{ .render_target = true, .sampled = true };
            const count: [2]u32 = .{ (half[0] + tile - 1) / tile, (half[1] + tile - 1) / tile };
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
        const coc_group = try f.coc_groups.get(d, self.coc, scene.colour, scene.depth, &.{ .{ .buffer = self.uniform }, .{ .texture = scene.colour }, .{ .texture = scene.depth } });
        const over_group = try f.over_groups.get(d, self.over, scene.colour, scene.depth, &.{ .{ .buffer = self.uniform }, .{ .texture = scene.colour }, .{ .texture = scene.depth }, .{ .texture = f.half }, .{ .texture = f.gathered } });
        draw(s, "depth of field", f.half, .clear, self.coc, coc_group);
        s.passes.label("depth of field");
        var compute = s.frame.beginComputePass();
        compute.setPipeline(self.tiles);
        compute.setBindGroup(f.tile_group);
        compute.dispatch(f.tile_groups);
        compute.end();
        draw(s, "depth of field", f.gathered, .clear, self.gather, f.gather_group);
        draw(s, "depth of field", f.blurred, .clear, self.over, over_group);
        return f.blurred;
    }

    pub fn smear(self: *Lens, s: *const Stage, steady: *pictures.Steady) !void {
        if (s.environment.lens.shutter <= 0) return;
        const motion = steady.motion orelse return;
        const d = s.device;
        const size = s.size;
        const out = d.size();
        if (self.smeared) |x| if (!std.meta.eql(x.motion, motion) or !std.meta.eql(x.size, out)) {
            d.destroyTexture(x.texture);
            self.smeared = null;
            self.down_groups = .{};
            self.tone_groups = .{};
        };
        if (self.smeared == null) {
            const tile: u32 = @intFromFloat(@ceil(@max(1, smear_most * @as(f32, @floatFromInt(size[1])))));
            const count = ((size[0] + tile - 1) / tile) * ((size[1] + tile - 1) / tile);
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
        const x = &self.smeared.?;
        const over = try x.over_groups.get(d, self.smear_over, steady.colour, steady.depth, &.{ .{ .buffer = self.uniform }, .{ .texture = motion }, .{ .texture = steady.depth }, .{ .buffer = x.tiles }, .{ .texture = steady.colour } });
        s.passes.label("motion blur");
        var compute = s.frame.beginComputePass();
        compute.setPipeline(self.smear_tiles);
        compute.setBindGroup(x.tile_group);
        compute.dispatch(x.tile_groups);
        compute.end();
        draw(s, "motion blur", x.texture, .clear, self.smear_over, over);
        steady.colour = x.texture;
        steady.worn = null;
    }

    pub fn spread(self: *Lens, s: *const Stage, scene: pictures.Scene, steady: pictures.Steady) !void {
        const l = s.environment.lens;
        if (l.glare <= 0 and l.drops.len == 0 and (l.droplets <= 0 or l.droplet_blur <= 0)) return;
        const d = s.device;
        const out = d.size();
        if (self.glare == null) {
            self.tone_groups = .{};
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
        s.passes.label("glare");
        var compute = s.frame.beginComputePass();
        compute.setPipeline(self.sun);
        compute.setBindGroup(try self.sun_groups.get(d, self.sun, scene.colour, scene.depth, &.{ .{ .buffer = self.uniform }, .{ .texture = scene.colour }, .{ .texture = scene.depth }, .{ .buffer = self.sun_seen } }));
        compute.dispatch(1);
        compute.end();
        const first = try self.down_groups.get(d, self.down, steady.colour, null, &.{ .{ .texture = steady.colour }, .{ .sampler = self.sampler } });
        for (0..g.count) |k| draw(s, "glare", g.levels[k], .clear, self.down, if (k == 0) first else g.groups[k - 1]);
        var k = g.count - 1;
        while (k > 1) : (k -= 1) draw(s, "glare", g.levels[k - 1], .load, self.up, g.groups[k]);
    }

    pub fn toneGroup(self: *Lens, d: *gpu.Device, picture: gpu.Texture, bright: Bright) !gpu.BindGroup {
        const glare = if (self.glare) |g| g.levels[@min(1, g.count - 1)] else self.black;
        return self.tone_groups.get(d, self.tone, picture, null, &.{
            .{ .buffer = bright.uniform }, .{ .texture = picture },      .{ .buffer = bright.adapted },    .{ .buffer = self.uniform },
            .{ .texture = glare },         .{ .sampler = self.sampler }, .{ .buffer = self.eyes.regions }, .{ .buffer = self.sun_seen },
        });
    }
};

fn draw(s: *const Stage, name: []const u8, to: gpu.Texture, load: gpu.LoadOp, pipeline: gpu.RenderPipeline, group: gpu.BindGroup) void {
    s.passes.label(name);
    var pass = s.frame.beginRenderPass(.{ .color = .{ .texture = to, .load = load } });
    pass.setPipeline(pipeline);
    pass.setBindGroup(group);
    pass.draw(3, 1);
    pass.end();
}

fn laid(drops: []const environment.Lens.Drop) @FieldType(shared.Lens, "drops") {
    var rows: @FieldType(shared.Lens, "drops") = @splat(@splat(0));
    for (drops, 0..) |p, i| rows[2 * i ..][0..2].* = .{ .{ p.at[0], p.at[1], p.radius, p.turn }, .{ p.stretch, p.share, p.rim, p.soft } };
    return rows;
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
}

test "shaders repeat these constants" {
    try shared.expectMirrored("air.slang", .{.{ "SUN_RADIUS", sun_radius }});
}
