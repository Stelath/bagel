//! A river, falling sheet and plunge pool in one strip. Water and suspended spray exchange momentum through
//! a 3D grid around the impact. Only the grid of sightlines through the mist depends on the display size.
const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");
const Sea = @import("sea.zig").Sea;
const Liquid = @import("liquid.zig").Liquid;
const flow = @import("flow.zig");
const compute = flow.compute;

pub const Settings = struct {
    /// Centre (x,z), lip radius and elevation in metres. The opening faces -x.
    centre: [2]f32,
    radius: f32,
    crest: f32,
    /// River velocity in metres per second.
    speed: f32,

    pub fn flight(c: Settings, level: f32) !f32 {
        for (c.centre ++ [_]f32{ c.radius, c.crest, c.speed, level }) |x| if (!std.math.isFinite(x)) return error.InvalidCascade;
        if (c.crest <= level or c.speed <= 0) return error.InvalidCascade;
        const seconds = @sqrt(2 * (c.crest - level) / 9.81);
        if (!(c.radius > c.speed * seconds)) return error.InvalidCascade;
        return seconds;
    }
};

test "a cascade lands inside the rim before opposing jets cross" {
    const c: Settings = .{ .centre = .{ 0, 0 }, .crest = 19.62, .radius = 10, .speed = 4 };
    try std.testing.expectApproxEqAbs(@as(f32, 2), try c.flight(0), 0.0001);
    try std.testing.expectError(error.InvalidCascade, c.flight(20));
    try std.testing.expectError(error.InvalidCascade, c.flight(-20));
    try std.testing.expectError(error.InvalidCascade, c.flight(std.math.nan(f32)));
}

pub const Uniform = extern struct {
    rim: [4]f32,
    pool: [4]f32,
    sun: [4]f32,
    grid: [4]f32,
};
const particles = 65536;
const cells = 128 * 40 * 128;
const strip = 1024 * 288;
const Groups = struct { drops: gpu.BindGroup, air: gpu.BindGroup, flow: gpu.BindGroup, grid: gpu.BindGroup, mist: gpu.BindGroup, view: gpu.BindGroup, spray: gpu.BindGroup };

pub const Cascade = struct {
    liquid: ?Liquid = null,
    origin: f32 = 0,
    volume: gpu.RenderPipeline,
    volume_group: gpu.BindGroup = undefined,
    front: ?gpu.Texture = null,
    bounce: gpu.ComputePipeline,
    bounce_groups: [2]gpu.BindGroup,
    scattered: gpu.Texture,
    spectrum: [2]gpu.Texture,
    transforms: [2]gpu.ComputePipeline,
    fft_groups: [2]gpu.BindGroup,
    uniform: gpu.Buffer,
    drops: gpu.Buffer,
    deposits: gpu.Buffer,
    air: [2]gpu.Texture,
    projection: flow.Projection,
    river: [2]gpu.Texture,
    light: gpu.Texture,
    clamp: gpu.Sampler,
    particles_step: gpu.ComputePipeline,
    air_step: gpu.ComputePipeline,
    flow_step: gpu.ComputePipeline,
    grid: gpu.RenderPipeline,
    mist: gpu.RenderPipeline,
    view: gpu.RenderPipeline,
    spray: gpu.RenderPipeline,
    fog: ?gpu.Texture = null,
    groups: [2]Groups = undefined,
    side: u1 = 0,
    fresh: bool = true,
    last: f64 = 0,

    pub fn init(d: *gpu.Device) !Cascade {
        const volume: gpu.TextureDesc = .{ .width = 128, .height = 40, .layers = 128, .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
        const film: gpu.TextureDesc = .{ .width = 1024, .height = 288, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
        var desc: gpu.RenderPipelineDesc = .{
            .module = try d.createShaderModule(@embedFile("shaders/cascadegrid")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rg16_float,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .none,
            .bindings = &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture },
        };
        const grid = try d.createRenderPipeline(desc);
        desc.module = try d.createShaderModule(@embedFile("shaders/cascadevolume"));
        desc.color_format = .rgba16_float;
        desc.depth = null;
        desc.bindings = &.{ .uniform, .uniform, .texture, .sampler, .texture, .texture };
        const front = try d.createRenderPipeline(desc);
        desc.module = try d.createShaderModule(@embedFile("shaders/cascademist"));
        desc.color_format = .rgba16_float;
        desc.depth = null;
        desc.bindings = &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .texture, .texture };
        const mist = try d.createRenderPipeline(desc);
        desc.module = try d.createShaderModule(@embedFile("shaders/cascadeview"));
        desc.depth = .{ .compare = .always, .write = true };
        desc.bindings = &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .texture, .texture, .texture, .texture, .texture, .texture, .texture, .uniform, .texture, .sampler };
        const view = try d.createRenderPipeline(desc);
        desc.module = try d.createShaderModule(@embedFile("shaders/cascadespray"));
        desc.depth = null;
        desc.blend = .over;
        desc.bindings = &.{ .uniform, .uniform, .storage, .texture, .texture, .sampler, .texture };
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        const air = [2]gpu.Texture{ try d.createTexture(volume), try d.createTexture(volume) };
        const light = try d.createTexture(volume);
        const scattered = try d.createTexture(volume);
        const bounce = try compute(d, @embedFile("shaders/cascadebounce"), &.{ .texture, .image }, &.{});
        const modes: gpu.TextureDesc = .{ .width = 128, .height = 128, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
        const spectrum = [2]gpu.Texture{ try d.createTexture(modes), try d.createTexture(modes) };
        const rows = try compute(d, @embedFile("shaders/cascadefft"), &.{ .uniform, .image }, &.{});
        const columns = try compute(d, @embedFile("shaders/cascadefft_column"), &.{ .uniform, .texture, .image }, &.{});
        return .{
            .volume = front,
            .light = light,
            .scattered = scattered,
            .bounce = bounce,
            .bounce_groups = .{ try d.createBindGroup(bounce, &.{ .{ .texture = light }, .{ .texture = scattered } }), try d.createBindGroup(bounce, &.{ .{ .texture = scattered }, .{ .texture = light } }) },
            .spectrum = spectrum,
            .transforms = .{ rows, columns },
            .fft_groups = .{ try d.createBindGroup(rows, &.{ .{ .buffer = uniform }, .{ .texture = spectrum[0] } }), try d.createBindGroup(columns, &.{ .{ .buffer = uniform }, .{ .texture = spectrum[0] }, .{ .texture = spectrum[1] } }) },
            .uniform = uniform,
            .projection = try .init(d, uniform, air[1], air[0], cells, "_basin"),
            .drops = try d.createBuffer(.{ .size = particles * 32, .usage = .{ .storage = true } }),
            .deposits = try d.createBuffer(.{ .size = (cells * 5 + 128 * 64) * 4, .usage = .{ .storage = true } }),
            .air = air,
            .river = .{ try d.createTexture(film), try d.createTexture(film) },
            .clamp = try d.createSampler(.{ .address_mode = .clamp_to_edge }),
            .particles_step = try compute(d, @embedFile("shaders/cascadedrops"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .storage, .storage, .texture }, &.{}),
            .air_step = try compute(d, @embedFile("shaders/cascadeair"), &.{ .uniform, .texture, .sampler, .texture, .sampler, .storage, .image, .image }, &.{}),
            .flow_step = try compute(d, @embedFile("shaders/cascadeflow"), &.{ .uniform, .texture, .sampler, .texture, .sampler, .texture, .storage, .image, .texture }, &.{}),
            .grid = grid,
            .mist = mist,
            .view = view,
            .spray = try d.createRenderPipeline(desc),
        };
    }

    pub fn forget(self: *Cascade, d: *gpu.Device) void {
        if (self.fog) |fog| d.destroyTexture(fog);
        self.fog = null;
        if (self.front) |front| d.destroyTexture(front);
        self.front = null;
    }

    pub fn deinit(self: *Cascade, d: *gpu.Device) void {
        self.forget(d);
        if (self.liquid) |*l| l.deinit(d);
        for (self.air ++ self.river ++ self.spectrum ++ .{ self.light, self.scattered }) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.drops, self.deposits, self.projection.buffer }) |b| d.destroyBuffer(b);
    }

    pub fn advance(self: *Cascade, r: *render.Renderer, frame: *gpu.Frame, c: Settings, eye: @Vector(3, f32), level: f32, seconds: f64, sun: @Vector(3, f32), size: [2]u32, scene: gpu.Texture, depth: gpu.Texture, t: Sea.Target) !void {
        const d = r.device;
        const sea = &r.water.?.sea.?;
        if (self.fog == null) {
            const fog = try d.createTexture(.{ .width = (size[0] + 1) / 2, .height = (size[1] + 1) / 2, .format = .rgba16_float, .usage = .{ .sampled = true, .render_target = true } });
            errdefer d.destroyTexture(fog);
            const front = try d.createTexture(.{ .width = (size[0] + 1) / 2, .height = (size[1] + 1) / 2, .format = .rgba16_float, .usage = .{ .sampled = true, .render_target = true } });
            errdefer d.destroyTexture(front);
            const R = gpu.Resource;
            const u = R{ .buffer = self.uniform };
            const v = R{ .buffer = r.view_buffer };
            const noise = [_]R{ .{ .texture = sea.speckle }, .{ .sampler = sea.bands_sampler } };
            if (self.liquid == null) self.liquid = try .init(d, self.uniform, self.river, self.clamp, noise, self.deposits);
            const liquid = R{ .texture = self.liquid.?.after };
            const waves = R{ .texture = self.spectrum[1] };
            const linear = R{ .sampler = self.clamp };
            const deposits = R{ .buffer = self.deposits };
            const drops = R{ .buffer = self.drops };
            const lit = R{ .texture = self.light };
            self.volume_group = try d.createBindGroup(self.volume, &.{ v, u, liquid, linear, .{ .texture = t.grid }, .{ .texture = depth } });
            const seen = [_]R{ .{ .texture = depth }, .{ .texture = t.grid } };
            for (&self.groups, 0..) |*g, i| {
                const old = R{ .texture = self.river[1 - i] };
                const air = R{ .texture = self.air[0] };
                const now = R{ .texture = self.air[1] };
                const field = [_]R{ v, u, .{ .texture = self.river[i] }, linear } ++ noise;
                g.* = .{
                    .drops = try d.createBindGroup(self.particles_step, &.{ v, u, old, linear, air, drops, deposits, liquid }),
                    .air = try d.createBindGroup(self.air_step, &([_]R{ u, air, linear } ++ noise ++ .{ deposits, now, lit })),
                    .flow = try d.createBindGroup(self.flow_step, &([_]R{ u, old, linear } ++ noise ++ .{ air, deposits, R{ .texture = self.river[i] }, waves })),
                    .grid = try d.createBindGroup(self.grid, &(field ++ .{waves})),
                    .mist = try d.createBindGroup(self.mist, &([_]R{ v, u, lit, linear } ++ noise ++ seen ++ .{ R{ .texture = front }, air })),
                    .view = try d.createBindGroup(self.view, &(field ++ seen ++ .{ R{ .texture = t.moved }, R{ .texture = scene }, R{ .texture = fog }, R{ .texture = front }, liquid, waves, air } ++ r.sky.resources()[0..3].*)),
                    .spray = try d.createBindGroup(self.spray, &.{ v, u, drops, .{ .texture = t.depth }, lit, linear, .{ .texture = fog } }),
                };
            }
            self.fog = fog;
            self.front = front;
        }
        const across = std.math.clamp((size[0] + 31) / 32, 32, 128);
        d.writeBuffer(sea.args, 0, std.mem.asBytes(&[5]u32{ 6 * 16 * 16, across * 10, 0, 0, 0 }));
        const dt: f32 = @floatCast(std.math.clamp(seconds - self.last, 0, 0.05));
        const reset = self.fresh or seconds < self.last or seconds - self.last > 0.25;
        if (reset) self.origin = std.math.clamp(std.math.atan2(eye[2] - c.centre[1], eye[0] - c.centre[0]) + 0.18, -1.2, 1.83);
        const u: Uniform = .{
            .rim = c.centre ++ .{ c.radius, c.crest },
            .pool = .{ level, c.speed, @floatCast(@mod(seconds, 4096)), dt },
            .sun = .{ sun[0], sun[1], sun[2], if (reset) 1 else 0 },
            .grid = .{ @floatFromInt(across), try c.flight(level), @max(1, c.radius / 58, (c.crest - level + 6) / 36), self.origin },
        };
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&u));
        self.last = seconds;
        self.fresh = false;
        self.side ^= 1;
        const g = self.groups[self.side];
        for (self.transforms, self.fft_groups) |pipeline, group| flow.run(frame, r, "river FFT", pipeline, group, 128);
        self.liquid.?.step(r, frame, self.side, reset);
        flow.run(frame, r, "falls spray", self.particles_step, g.drops, particles / 64);
        flow.run(frame, r, "falls impact", self.air_step, g.air, cells / 64);
        self.projection.draw(frame, r, cells, "falls pressure");
        for (self.bounce_groups) |group| flow.run(frame, r, "mist bounce", self.bounce, group, cells / 64);
        flow.run(frame, r, "falls flow", self.flow_step, g.flow, strip / 64);
    }

    pub fn draw(self: *const Cascade, r: *render.Renderer, frame: *gpu.Frame, colour: gpu.Texture, t: Sea.Target) void {
        const g = self.groups[self.side];
        const sea = &r.water.?.sea.?;
        r.label("falls grid");
        var grid = frame.beginRenderPass(.{ .color = .{ .texture = t.moved }, .depth = .{ .texture = t.grid } });
        grid.setPipeline(self.grid);
        grid.setBindGroup(g.grid);
        grid.setIndexBuffer(sea.indices);
        grid.drawIndexedIndirect(sea.args, 0);
        grid.end();
        r.label("liquid surface");
        var volume = frame.beginRenderPass(.{ .color = .{ .texture = self.front.? } });
        volume.setPipeline(self.volume);
        volume.setBindGroup(self.volume_group);
        volume.draw(3, 1);
        volume.end();
        r.label("falls mist");
        var mist = frame.beginRenderPass(.{ .color = .{ .texture = self.fog.? } });
        mist.setPipeline(self.mist);
        mist.setBindGroup(g.mist);
        mist.draw(3, 1);
        mist.end();
        r.label("falls optics");
        var view = frame.beginRenderPass(.{ .color = .{ .texture = colour }, .depth = .{ .texture = t.depth } });
        view.setPipeline(self.view);
        view.setBindGroup(g.view);
        view.draw(3, 1);
        view.end();
        r.label("falls drops");
        var spray = frame.beginRenderPass(.{ .color = .{ .texture = colour, .load = .load } });
        spray.setPipeline(self.spray);
        spray.setBindGroup(g.spray);
        spray.draw(3 * particles, 1);
        spray.end();
    }
};
