//! A river, falling sheet and plunge pool in one strip. Water and suspended spray exchange momentum through
//! a 3D grid around the impact. Only the grid of sightlines through the mist depends on the display size.
const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");
const Sea = @import("sea.zig").Sea;
const Liquid = @import("liquid.zig").Liquid;
const flow = @import("flow.zig");
const weave = @import("weave.zig");
const compute = flow.compute;

pub const Settings = struct {
    /// Centre (x,z), lip radius and elevation in metres.
    centre: [2]f32,
    radius: f32,
    crest: f32,
    /// Where the lip starts, in degrees from +x towards +z, and how far it goes round from there the other way.
    from: f32 = 105,
    sweep: f32 = 285,
    /// How far the lip stands out beyond `radius`, metres, at even steps from its start to its end: it goes round smoothly.
    bends: [64]f32 = @splat(0),
    /// River velocity in metres per second.
    speed: f32,
    /// What light keeps of itself each time the falling water throws it on: full of air, and before the fall has beaten any
    /// into it.
    foam: [3]f32 = .{ 0.6, 0.74, 0.76 },
    clear: [3]f32 = .{ 0.05, 0.22, 0.24 },
    /// Cubic metres that go over a metre of the lip each second.
    flow: f32 = 3,
    /// How many parcels the falling water is made of, each falling by itself: 32 million for a great fall seen close to.
    /// 0 for lumps of noise on a sheet, which cost far less.
    parcels: u32 = 0,
    /// Whether the air carries the spray by itself, so that it stands before the foot in heads and drifts off as haze. Without it
    /// the spray hangs there as an even bank.
    heads: bool = false,

    pub fn flight(c: Settings, level: f32) !f32 {
        for (c.centre ++ [_]f32{ c.radius, c.crest, c.from, c.speed, level }) |x| if (!std.math.isFinite(x)) return error.InvalidCascade;
        for (c.foam ++ c.clear) |x| if (!(x >= 0 and x <= 1)) return error.InvalidCascade;
        if (c.crest <= level or c.speed <= 0 or !(c.flow > 0) or !(c.sweep > 0 and c.sweep <= 360)) return error.InvalidCascade;
        const seconds = @sqrt(2 * (c.crest - level) / 9.81);
        for (c.bends) |out| if (!(c.radius + out > c.speed * seconds)) return error.InvalidCascade;
        return seconds;
    }

    /// How far from the centre the lip is `u` of its way round, as `lipAt` of shaders/cascade.slang has it.
    pub fn lip(c: Settings, u: f32) f32 {
        const at = std.math.clamp(u, 0, 1) * 63;
        const i: usize = @min(62, @as(usize, @intFromFloat(at)));
        const f = at - @as(f32, @floatFromInt(i));
        const a, const b, const d, const e = .{ c.bends[i -| 1], c.bends[i], c.bends[i + 1], c.bends[@min(i + 2, 63)] };
        return c.radius + b + 0.5 * f * (d - a + f * (2 * a - 5 * b + 4 * d - e + f * (3 * (b - d) + e - a)));
    }

    /// The angle at which the simulated water starts, for a viewer at (x,z): a little before them, and all of it on the rim.
    fn begins(c: Settings, eye: [2]f32, level: f32, seconds: f32) f32 {
        const from = std.math.degreesToRadians(c.from);
        const sweep = std.math.degreesToRadians(c.sweep);
        const across = @as(f32, @floatFromInt(@import("liquid.zig").extent[0])) * @max(0.16, (c.crest - level) / 96, c.speed * seconds / 34) / c.radius;
        var along = @mod(from - std.math.atan2(eye[1] - c.centre[1], eye[0] - c.centre[0]), std.math.tau);
        if (along > (sweep + std.math.tau) / 2) along -= std.math.tau; // nearer the start than the end
        return from - std.math.clamp(along - 0.18, 0, @max(0, sweep - across));
    }
};

test "a cascade lands inside the rim before opposing jets cross" {
    const c: Settings = .{ .centre = .{ 0, 0 }, .crest = 19.62, .radius = 10, .speed = 4 };
    try std.testing.expectApproxEqAbs(@as(f32, 2), try c.flight(0), 0.0001);
    try std.testing.expectError(error.InvalidCascade, c.flight(20));
    try std.testing.expectError(error.InvalidCascade, c.flight(-20));
    try std.testing.expectError(error.InvalidCascade, c.flight(std.math.nan(f32)));
}

test "a bent lip goes through its steps, smoothly, and a straight one stays a circle" {
    var c: Settings = .{ .centre = .{ 0, 0 }, .crest = 16, .radius = 50, .speed = 4 };
    try std.testing.expectEqual(@as(f32, 50), c.lip(0.37));
    c.bends[10] = 6;
    c.bends[63] = -3;
    try std.testing.expectApproxEqAbs(@as(f32, 56), c.lip(10.0 / 63.0), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 47), c.lip(1.2), 0.001);
    try std.testing.expectApproxEqAbs(c.lip(9.999 / 63.0), c.lip(10.001 / 63.0), 0.01);
    c.bends[3] = -49;
    try std.testing.expectError(error.InvalidCascade, c.flight(0));
}

test "the simulated water starts before the viewer and stays on the rim" {
    const c: Settings = .{ .centre = .{ 0, 0 }, .crest = 16, .radius = 136, .speed = 4.2, .from = 90, .sweep = 180 };
    const seconds = try c.flight(-38);
    const at = struct {
        fn at(s: Settings, t: f32, degrees: f32) f32 {
            const a = std.math.degreesToRadians(degrees);
            return std.math.radiansToDegrees(s.begins(.{ @cos(a), @sin(a) }, -38, t));
        }
    }.at;
    try std.testing.expectApproxEqAbs(@as(f32, 20 + 0.18 * std.math.deg_per_rad), at(c, seconds, 20), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 90), at(c, seconds, 100), 0.01); // off its start
    try std.testing.expect(at(c, seconds, -100) < 10 and at(c, seconds, -100) > -90); // off its end: all of it still fits
}

pub const Uniform = extern struct {
    rim: [4]f32,
    pool: [4]f32,
    sun: [4]f32,
    grid: [4]f32,
    arc: [4]f32,
    foam: [4]f32,
    clear: [4]f32,
    weft: [4]f32,
    weft_was: [4]f32,
    bends: [64]f32,
    turn: [4]f32,
    was: [4][4]f32,
};
/// Which of every four pixels the falling water is marched through, frame by frame.
const turns = [4][2]f32{ .{ 0, 0 }, .{ 1, 1 }, .{ 1, 0 }, .{ 0, 1 } };
/// After a cut the light in the spray is handed on this many times at once: an odd number, as `side` turns once a frame.
const bounces = 25;
/// Every other one falls near the eye, for the eye alone (shaders/cascadedrops.slang).
const particles = 65536;
const cells = 128 * 40 * 128;
const strip = 1024 * 288;
const Groups = struct { drops: gpu.BindGroup, air: gpu.BindGroup, bounce: gpu.BindGroup, flow: gpu.BindGroup, grid: gpu.BindGroup, body: gpu.BindGroup, settle: gpu.BindGroup, mist: gpu.BindGroup, view: gpu.BindGroup, spray: gpu.BindGroup };

pub const Cascade = struct {
    liquid: ?Liquid = null,
    origin: f32 = 0,
    weave: ?weave.Weave = null,
    weft: [2]f32 = undefined,
    body: gpu.ComputePipeline,
    /// At half the picture's size: the falling water's light, and how far off it is.
    bodies: ?[2]gpu.Texture = null,
    whole: [2]u32 = undefined,
    /// That light at the picture's own size, put together over some frames; the last's and this one's by turns.
    kept: ?[2]gpu.Texture = null,
    settle: gpu.ComputePipeline,
    count: u32 = 0,
    spectrum: [2]gpu.Texture,
    transforms: [2]gpu.ComputePipeline,
    fft_groups: [2]gpu.BindGroup,
    uniform: gpu.Buffer,
    drops: gpu.Buffer,
    deposits: gpu.Buffer,
    air: [2]gpu.Texture,
    projection: flow.Projection,
    river: [2]gpu.Texture,
    /// The spray: how much, what dims the sun on its way there, how high, and what the wind tears off the falling water.
    light: gpu.Texture,
    /// The light that the spray has thrown on often, by turns.
    glow: [2]gpu.Texture,
    bounce: gpu.ComputePipeline,
    clamp: gpu.Sampler,
    particles_step: gpu.ComputePipeline,
    air_step: gpu.ComputePipeline,
    flow_step: gpu.ComputePipeline,
    grid: gpu.RenderPipeline,
    mist: gpu.ComputePipeline,
    view: gpu.RenderPipeline,
    spray: gpu.RenderPipeline,
    /// The spray's light at half the picture's size, and how far off it is.
    fog: ?[2]gpu.Texture = null,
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
        desc.module = try d.createShaderModule(@embedFile("shaders/cascadeview"));
        desc.color_format = .rgba16_float;
        desc.depth = .{ .compare = .always, .write = true };
        desc.bindings = &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .texture, .texture, .texture, .texture, .texture, .texture, .texture, .texture, .texture, .uniform, .texture, .sampler };
        const view = try d.createRenderPipeline(desc);
        desc.module = try d.createShaderModule(@embedFile("shaders/cascadespray"));
        desc.depth = null;
        desc.blend = .over;
        desc.bindings = &.{ .uniform, .uniform, .storage, .texture, .texture, .sampler, .texture };
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        const air = [2]gpu.Texture{ try d.createTexture(volume), try d.createTexture(volume) };
        const light = try d.createTexture(volume);
        const modes: gpu.TextureDesc = .{ .width = 128, .height = 128, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
        const spectrum = [2]gpu.Texture{ try d.createTexture(modes), try d.createTexture(modes) };
        const rows = try compute(d, @embedFile("shaders/cascadefft"), &.{ .uniform, .image }, &.{});
        const columns = try compute(d, @embedFile("shaders/cascadefft_column"), &.{ .uniform, .texture, .image }, &.{});
        return .{
            .mist = try compute(d, @embedFile("shaders/cascademist"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .texture, .texture, .texture, .texture, .image, .image }, &.{ .uniform, .texture, .sampler }),
            .body = try compute(d, @embedFile("shaders/cascadevolume"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .texture, .texture, .image, .image }, &.{ .uniform, .texture, .sampler }),
            .settle = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/cascadesettle")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .uniform, .uniform, .texture, .texture, .texture, .sampler, .image } }),
            .light = light,
            .glow = .{ try d.createTexture(volume), try d.createTexture(volume) },
            .bounce = try compute(d, @embedFile("shaders/cascadebounce"), &.{ .uniform, .texture, .texture, .sampler, .image }, &.{}),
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
            .view = view,
            .spray = try d.createRenderPipeline(desc),
        };
    }

    pub fn forget(self: *Cascade, d: *gpu.Device) void {
        if (self.fog) |fog| for (fog) |x| d.destroyTexture(x);
        self.fog = null;
        if (self.bodies) |bodies| for (bodies) |t| d.destroyTexture(t);
        self.bodies = null;
        if (self.kept) |kept| for (kept) |t| d.destroyTexture(t);
        self.kept = null;
    }

    pub fn deinit(self: *Cascade, d: *gpu.Device) void {
        self.forget(d);
        if (self.liquid) |*l| l.deinit(d);
        if (self.weave) |*w| w.deinit(d);
        for (self.air ++ self.river ++ self.spectrum ++ self.glow ++ .{self.light}) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.drops, self.deposits, self.projection.buffer }) |b| d.destroyBuffer(b);
    }

    pub fn advance(self: *Cascade, r: *render.Renderer, frame: *gpu.Frame, c: Settings, eye: @Vector(3, f32), look: @Vector(3, f32), level: f32, wind: [2]f32, seconds: f64, sun: @Vector(3, f32), size: [2]u32, scene: gpu.Texture, depth: gpu.Texture, t: Sea.Target) !void {
        const d = r.device;
        const sea = &r.water.?.sea.?;
        const anew = self.fog == null;
        if (anew) {
            const half: gpu.TextureDesc = .{ .width = (size[0] + 1) / 2, .height = (size[1] + 1) / 2, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true, .copy_src = true } };
            var fog: [2]gpu.Texture = undefined;
            fog[0] = try d.createTexture(half);
            errdefer d.destroyTexture(fog[0]);
            fog[1] = try d.createTexture(half);
            errdefer d.destroyTexture(fog[1]);
            const whole: gpu.TextureDesc = .{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
            const body = try d.createTexture(if (c.parcels > 0 or self.weave != null) whole else half);
            errdefer d.destroyTexture(body);
            const far = try d.createTexture(if (c.parcels > 0 or self.weave != null) whole else half);
            errdefer d.destroyTexture(far);
            var kept: [2]gpu.Texture = undefined;
            kept[0] = try d.createTexture(whole);
            errdefer d.destroyTexture(kept[0]);
            kept[1] = try d.createTexture(whole);
            errdefer d.destroyTexture(kept[1]);
            const R = gpu.Resource;
            const u = R{ .buffer = self.uniform };
            const v = R{ .buffer = r.view_buffer };
            const noise = [_]R{ .{ .texture = sea.speckle }, .{ .sampler = sea.bands_sampler } };
            if (self.liquid == null) self.liquid = try .init(d, self.uniform, self.river, self.clamp, noise, self.deposits);
            const liquid = R{ .texture = self.liquid.?.after };
            if (c.parcels > 0 and self.weave == null) {
                self.weave = try .init(d, c.parcels, self.uniform, self.clamp, noise);
                self.body = try compute(d, @embedFile("shaders/cascadevolume_parcels"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .texture, .texture, .image, .image, .texture, .texture, .texture }, &.{ .uniform, .texture, .sampler });
            }
            const waves = R{ .texture = self.spectrum[1] };
            const linear = R{ .sampler = self.clamp };
            const deposits = R{ .buffer = self.deposits };
            const drops = R{ .buffer = self.drops };
            const lit = R{ .texture = self.light };
            const seen = [_]R{ .{ .texture = depth }, .{ .texture = t.grid } };
            const fallen = [_]R{ .{ .texture = body }, .{ .texture = far } };
            const lights = r.sky.resources()[0..3].*;
            for (&self.groups, 0..) |*g, i| {
                const old = R{ .texture = self.river[1 - i] };
                const air = R{ .texture = self.air[0] };
                const now = R{ .texture = self.air[1] };
                const field = [_]R{ v, u, .{ .texture = self.river[i] }, linear } ++ noise;
                const marched = [_]R{ v, u, liquid, linear } ++ noise ++ .{R{ .texture = self.river[i] }} ++ seen ++ .{lit} ++ fallen;
                g.* = .{
                    .drops = try d.createBindGroup(self.particles_step, &.{ v, u, old, linear, air, drops, deposits, liquid }),
                    .air = try d.createBindGroup(self.air_step, &([_]R{ u, air, linear } ++ noise ++ .{ deposits, now, lit })),
                    .bounce = try d.createBindGroup(self.bounce, &.{ u, lit, .{ .texture = self.glow[1 - i] }, linear, .{ .texture = self.glow[i] } }),
                    .flow = try d.createBindGroup(self.flow_step, &([_]R{ u, old, linear } ++ noise ++ .{ air, deposits, R{ .texture = self.river[i] }, waves })),
                    .grid = try d.createBindGroup(self.grid, &(field ++ .{waves})),
                    .body = if (self.weave) |w| try d.createBindGroup(self.body, &(marched ++ .{ R{ .texture = w.cloth }, R{ .texture = w.veer }, R{ .texture = w.veil } } ++ lights)) else try d.createBindGroup(self.body, &(marched ++ lights)),
                    .settle = try d.createBindGroup(self.settle, &([_]R{ v, u } ++ fallen ++ .{ R{ .texture = kept[1 - i] }, linear, R{ .texture = kept[i] } })),
                    .mist = try d.createBindGroup(self.mist, &([_]R{ v, u, lit, linear, R{ .texture = depth } } ++ fallen ++ .{ R{ .texture = self.glow[i] }, air, R{ .texture = fog[0] }, R{ .texture = fog[1] } } ++ lights)),
                    .view = try d.createBindGroup(self.view, &(field ++ seen ++ .{ R{ .texture = t.moved }, R{ .texture = scene }, R{ .texture = fog[0] }, R{ .texture = kept[i] }, R{ .texture = far }, R{ .texture = fog[1] }, waves, air, lit } ++ lights)),
                    .spray = try d.createBindGroup(self.spray, &.{ v, u, drops, .{ .texture = t.depth }, lit, linear, .{ .texture = fog[0] } }),
                };
            }
            self.fog = fog;
            self.bodies = .{ body, far };
            self.kept = kept;
            self.whole = size;
        }
        const across = std.math.clamp((size[0] + 31) / 32, 32, 128);
        d.writeBuffer(sea.args, 0, std.mem.asBytes(&[5]u32{ 6 * 16 * 16, across * 10, 0, 0, 0 }));
        const reset = self.fresh or seconds < self.last or seconds - self.last > 0.25;
        const dt: f32 = if (reset) 0.05 else @floatCast(std.math.clamp(seconds - self.last, 0, 0.05));
        const flight = try c.flight(level);
        if (reset) self.origin = c.begins(.{ eye[0], eye[2] }, level, flight);
        // Where the rim is nearest the eye, as the jet's metres have it, and whether it looks along it.
        const from = [2]f32{ eye[0] - c.centre[0], eye[2] - c.centre[1] };
        const aside = self.origin - std.math.atan2(from[1], from[0]);
        const weft = weave.spread((aside - std.math.tau * @round(aside / std.math.tau)) * c.radius, (look[0] * from[1] - look[2] * from[0]) / @max(1e-3, std.math.hypot(from[0], from[1])));
        if (reset) self.weft = weft;
        const each: u32 = if (self.weave == null) 2 else 1;
        const u: Uniform = .{
            .rim = c.centre ++ .{ c.radius, c.crest },
            .pool = .{ level, c.speed, @floatCast(@mod(seconds, 4096)), dt },
            .sun = .{ sun[0], sun[1], sun[2], if (reset) 1 else 0 },
            .grid = .{ @floatFromInt(across), flight, @max(1, (c.radius + std.mem.max(f32, &c.bends)) / 58, (c.crest - level + 6) / 36), self.origin },
            .arc = .{ std.math.degreesToRadians(c.from), std.math.degreesToRadians(c.sweep) } ++ wind,
            .foam = c.foam ++ .{c.flow},
            .clear = c.clear ++ .{@as(f32, if (c.heads) 1 else 0)},
            .weft = .{ weft[0], weft[1], @floatFromInt(c.parcels), @floatFromInt(each) },
            .weft_was = self.weft ++ .{ 0, 0 },
            .bends = c.bends,
            .turn = (if (each == 1) turns[0] else turns[self.count % turns.len]) ++ r.taa.jitter(),
            .was = if (reset or anew) @splat(@splat(0)) else if (r.taa.last) |last| @bitCast(last) else @splat(@splat(0)),
        };
        self.count +%= 1;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&u));
        self.weft = weft;
        self.last = seconds;
        self.fresh = false;
        self.side ^= 1;
        const g = self.groups[self.side];
        for (self.transforms, self.fft_groups) |pipeline, group| flow.run(frame, r, "river FFT", pipeline, group, 128);
        self.liquid.?.step(r, frame, self.side, reset);
        if (self.weave) |*w| w.step(r, frame, if (reset) @intFromFloat(@ceil(1.2 * flight / dt)) else null);
        flow.run(frame, r, "falls spray", self.particles_step, g.drops, particles / 64);
        flow.run(frame, r, "falls impact", self.air_step, g.air, cells / 64);
        const times: u32 = if (reset) bounces else 1;
        for (1..times + 1) |i| flow.run(frame, r, "falls glow", self.bounce, self.groups[self.side ^ @as(u1, @truncate(times - i))].bounce, cells / 64);
        self.projection.draw(frame, r, cells, "falls pressure");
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
        const half = ((self.whole[0] + 1) / 2 * ((self.whole[1] + 1) / 2) + 63) / 64;
        flow.run(frame, r, "falling water", self.body, g.body, if (self.weave == null) half else (self.whole[0] * self.whole[1] + 63) / 64);
        flow.run(frame, r, "falls settle", self.settle, g.settle, (self.whole[0] * self.whole[1] + 255) / 256);
        flow.run(frame, r, "falls mist", self.mist, g.mist, half);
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
