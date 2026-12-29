//! A river, falling sheet and plunge pool in one strip. Water and suspended spray exchange momentum through
//! a 3D grid around the impact. Only the grid of sightlines through the mist depends on the display size.
const std = @import("std");
const gpu = @import("../gpu.zig");
const render = @import("renderer.zig");
const math = @import("../math/math.zig");
const Sea = @import("sea.zig").Sea;
const Liquid = @import("liquid.zig").Liquid;
const flow = @import("flow.zig");
const clouds = @import("clouds.zig");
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

    /// What is shot up where the water lands, `seconds` into it. Metres and seconds of a fall 54 m high that 2.6 m3 a second go over
    /// a metre of; those of others go by its height and by the root of that. A lump goes up nearly as fast as its water came down and
    /// comes apart into drops of half a millimetre, which the air stops within 0.2 s and takes along, out over the pool.
    pub fn shots(c: Settings, level: f32, seconds: f64) struct { [stretches * alive]Shot, u32 } {
        const size = (c.crest - level) / 54;
        const quick = @sqrt(size);
        const water = std.math.cbrt(@min(1, c.flow / (2.6 * size * quick)));
        const sweep = std.math.degreesToRadians(c.sweep);
        const many: u32 = @intFromFloat(std.math.clamp(@round(sweep * c.radius / (8 * size)), 1, stretches));
        const lands = c.speed * @sqrt(2 * (c.crest - level) / 9.81);
        var all: [stretches * alive]Shot = @splat(.{});
        for (0..many) |i| {
            const own = all[i * alive ..][0..alive];
            var living: u32 = 0; // those come first: the shaders stop at the first that is none
            // Each keeps its own time, or all of the rim would pause at once.
            const now = seconds / (pause * quick) + chance(@intCast(i), 0, 9);
            for (0..2) |back| {
                const turn = @floor(now) - @as(f64, @floatFromInt(back));
                if (turn < 0) continue;
                const n: u32 = @intFromFloat(@mod(turn, 1 << 24));
                const place: u32 = @intCast(i);
                const begun: f32 = @as(f32, @floatCast(now - turn)) * pause - chance(place, n, 1) * (pause - 0.6); // so that its last is gone when two more turns are over
                // Some places throw once more, a little less hard.
                for (0..if (chance(place, n, 2) < 0.35) @as(u32, 2) else 1) |more| {
                    const key = 16 * @as(u32, @intCast(more));
                    const age = begun - 0.45 * @as(f32, @floatFromInt(more));
                    if (age <= 0) continue;
                    const fast = water * (26 + 6.5 * chance(place, n, 3 + key)) * @as(f32, if (more == 0) 1 else 0.92);
                    const flies = @min(age, water * (0.75 + 0.2 * chance(place, n, 4 + key)));
                    const since = age - flies;
                    const thick = 1 - std.math.clamp((since - 0.7) / 1.5, 0, 1);
                    if (thick == 0) continue;
                    const stop = 0.2 / quick;
                    const slows = @exp(-since / stop);
                    const left = fast - 9.81 * flies;
                    const away = 2 + 6 * chance(place, n, 5 + key);
                    const top = flies * (fast - 4.905 * flies) + left * stop * (1 - slows);
                    const wide = 0.6 + 0.09 * top + 3 * (1 - @exp(-2 * since));
                    const out = 1 + away * flies + 12 * since + (away - 12) * stop * (1 - slows);
                    const u = (@as(f32, @floatFromInt(i)) + chance(place, n, 6) + 0.1 * (chance(place, n, 7 + key) - 0.5)) / @as(f32, @floatFromInt(many));
                    const a = std.math.degreesToRadians(c.from) - sweep * u;
                    const foot = c.lip(u) - lands;
                    const head = foot - size * out;
                    const root = foot - size * (1 + 0.4 * (out - 1));
                    own[living] = .{
                        .head = .{ c.centre[0] + head * @cos(a), level + size * @max(top - wide, 0.5 * wide), c.centre[1] + head * @sin(a) },
                        .wide = size * wide,
                        .root = .{ c.centre[0] + root * @cos(a), level, c.centre[1] + root * @sin(a) },
                        .thick = thick,
                        .young = @exp(-4 * since),
                        .since = since,
                        .seed = 64 * chance(place, n, 8 + key),
                        .up = quick * left * slows,
                    };
                    living += 1;
                }
            }
        }
        return .{ all, many };
    }

    /// The angle at which the simulated water starts, for a viewer at (x,z): a little before them, and all of it on the rim.
    /// The first and the last of the cells along the rim, as `weft` has them, that an eye may see something of before they are made anew, twice a
    /// fifteenth of a second at most. `ray` as `render.View` has it, `origin` as `begins`.
    /// shortcut: a turn faster than 170 degrees a second shows water at its edge as it stood when last seen, widen `turning` for one.
    fn sight(c: Settings, level: f32, origin: f32, weft: [2]f32, eye: @Vector(3, f32), ray: [3]@Vector(3, f32)) [2]f32 {
        const turning = 0.2;
        const about = 3.5; // metres that what dims the light and what is flung out may be off
        const wide = std.math.atan(math.length(ray[0] + ray[1])) + turning;
        const from = std.math.degreesToRadians(c.from);
        const sweep = std.math.degreesToRadians(c.sweep);
        const every: f32 = 48;
        var range = [2]f32{ weave.extent[0], 0 };
        var cell: f32 = 0;
        while (cell <= weave.extent[0]) : (cell += every) {
            const a = origin - weave.begins(weft, cell) / c.radius;
            const u = @mod(from - a, std.math.tau) / sweep;
            const lip_at = c.lip(if (u > 0.5 + std.math.pi / sweep) 0 else u);
            for (0..12) |k| {
                const down = (c.crest - level) * @as(f32, @floatFromInt(k)) / 11;
                const out = lip_at - c.speed * @sqrt(2 * down / 9.81);
                const way = @Vector(3, f32){ c.centre[0] + out * @cos(a), c.crest - down, c.centre[1] + out * @sin(a) } - eye;
                const far = math.length(way);
                if (far > about and std.math.acos(std.math.clamp(math.dot(way, ray[2]) / far, -1, 1)) > wide + std.math.asin(about / far)) continue;
                range = .{ @min(range[0], cell - every), @max(range[1], cell + every) };
                break;
            }
        }
        return range;
    }

    fn begins(c: Settings, eye: [2]f32, level: f32, seconds: f32) f32 {
        const from = std.math.degreesToRadians(c.from);
        const sweep = std.math.degreesToRadians(c.sweep);
        const across = @as(f32, @floatFromInt(@import("liquid.zig").extent[0])) * @max(0.16, (c.crest - level) / 96, c.speed * seconds / 34) / c.radius;
        var along = @mod(from - std.math.atan2(eye[1] - c.centre[1], eye[0] - c.centre[0]), std.math.tau);
        if (along > (sweep + std.math.tau) / 2) along -= std.math.tau; // nearer the start than the end
        return from - std.math.clamp(along - 0.18, 0, @max(0, sweep - across));
    }
};

test "the cells in sight are those before the eye" {
    const c: Settings = .{ .centre = .{ 0, 0 }, .crest = 50, .radius = 150, .speed = 4 };
    const eye = @Vector(3, f32){ 130, 45, 0 };
    const origin = c.begins(.{ eye[0], eye[2] }, 0, try c.flight(0));
    // Beside the rim, looking along it one way and the other.
    const weft = weave.spread(origin * c.radius, 0);
    const on = c.sight(0, origin, weft, eye, render.View.init(.{ 16, 9 }, eye, eye - @Vector(3, f32){ 0, 0, 1 }, 1, 0.1).ray);
    const back = c.sight(0, origin, weft, eye, render.View.init(.{ 16, 9 }, eye, eye + @Vector(3, f32){ 0, 0, 1 }, 1, 0.1).ray);
    try std.testing.expect(on[0] > weft[1] and on[1] > on[0]);
    try std.testing.expect(back[1] < weft[1] and back[1] > back[0]);
}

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

/// How many stretches of the rim there are at most that each shoot up water by themselves, 8 m of a fall 54 m high, how many
/// seconds from one to the next on the mean, and how many there can be at once from each: two turns, each with a second one. As shaders/cascade.slang has them.
const stretches = 128;
const alive = 4;
const pause = 3;

/// Water shot up from the foot, in metres and seconds: a head on a stem that stands on the pool. None where `thick` is 0.
pub const Shot = extern struct {
    head: [3]f32 = @splat(0),
    /// How far its face is from its middle.
    wide: f32 = 0,
    root: [3]f32 = @splat(0),
    thick: f32 = 0,
    /// 1 until it comes apart and falling from then on; how long ago that was; where in the noise it has its form; how fast it rises.
    young: f32 = 0,
    since: f32 = 0,
    seed: f32 = 0,
    up: f32 = 0,
};

/// `hash01` of shaders/shared.slang.
const chance = @import("../audio/air.zig").hash;

test "what a fall shoots up begins at its foot, rises without a jump, stays below its lip and keeps no beat" {
    try @import("shared.zig").expectMirrored("cascade.slang", .{.{ "ALIVE", alive }});
    var c: Settings = .{ .centre = .{ 0, 0 }, .crest = 54, .radius = 130, .speed = 2, .flow = 2.6 };
    var last = c.shots(0, 100)[0];
    var births: [8]u32 = @splat(0);
    for (1..960) |i| {
        const seconds = 100 + @as(f64, @floatFromInt(i)) / 120;
        const now, const many = c.shots(0, seconds);
        try std.testing.expectEqual(@as(u32, 81), many);
        for (now) |s| if (s.thick > 0) {
            try std.testing.expect(s.head[1] + s.wide < 40 and s.head[1] > 0 and s.wide > 0.5);
            const r = std.math.hypot(s.head[0], s.head[2]);
            try std.testing.expect(r < 130 - c.speed * try c.flight(0) and r > 60);
            const before = for (last) |l| {
                if (l.seed == s.seed and l.thick > 0) break l;
            } else {
                births[(i * births.len) / 960] += 1;
                try std.testing.expect(s.head[1] < 2);
                continue;
            };
            try std.testing.expect(@abs(s.head[1] - before.head[1]) < 33.0 / 120.0);
        };
        // Nor does one go while it can be seen.
        for (last) |l| if (l.thick > 0.05) {
            try std.testing.expect(for (now) |s| {
                if (l.seed == s.seed and s.thick > 0) break true;
            } else false);
        };
        last = now;
    }
    for (births) |n| try std.testing.expect(n > 12 and n < 60); // some 36 a second
    // A trickle shoots up less, and a small fall a small share.
    c.flow = 0.1;
    var most: f32 = 0;
    for (0..300) |i| for (c.shots(0, 100 + @as(f64, @floatFromInt(i)) / 30)[0]) |s| {
        most = @max(most, s.head[1] + s.wide);
    };
    try std.testing.expect(most > 1 and most < 10);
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
    round: [4]f32,
    sight: [4]f32,
    take: [4]f32,
};
/// Which of every four pixels the falling water is marched through, frame by frame. Where frames share a step the rows change places every other
/// time round: of water that comes down a pixel a frame, half the rows would else never be marched.
const turns = [8][2]f32{ .{ 0, 0 }, .{ 1, 1 }, .{ 1, 0 }, .{ 0, 1 }, .{ 0, 1 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 0 } };
/// How many frames share a step of the falling water's parcels: it comes some thirty times a second, however many frames do. They share the
/// march through it too, a quarter of the pixels each.
fn sharers(dt: f32) u32 {
    return @intFromFloat(std.math.clamp(@round(1 / (30 * dt)), 1, 4));
}

/// How many lots of eight by eight cover a picture that has one pixel for `each` by `each` of `size` (shaders/cascade.slang, `tiled`).
fn tiles(size: [2]u32, each: u32) u32 {
    return ((size[0] + each - 1) / each + 7) / 8 * (((size[1] + each - 1) / each + 7) / 8);
}

test "a step of the parcels is shared by the frames that fit into it" {
    for ([_]f32{ 0.05, 1.0 / 30.0, 1.0 / 60.0, 1.0 / 120.0, 1.0 / 500.0, 0 }, [_]u32{ 1, 1, 2, 4, 4, 4 }) |dt, n| try std.testing.expectEqual(n, sharers(dt));
    try std.testing.expectEqual(4 * 3, tiles(.{ 63, 33 }, 2));
}

/// After a cut the light in the spray is handed on this many times at once: an odd number, as `side` turns once a frame.
const bounces = 25;
/// Every other one falls near the eye, for the eye alone (shaders/cascadedrops.slang).
const particles = 65536;
const cells = 128 * 40 * 128;
const strip = 1024 * 288;
const Groups = struct { drops: gpu.BindGroup, air: gpu.BindGroup, bounce: gpu.BindGroup, flow: gpu.BindGroup, grid: gpu.BindGroup, body: gpu.BindGroup, shine: gpu.BindGroup, settle: gpu.BindGroup, dims: gpu.BindGroup, mist: [2]gpu.BindGroup, haze: gpu.BindGroup, view: gpu.BindGroup, spray: gpu.BindGroup };

pub const Cascade = struct {
    liquid: ?Liquid = null,
    origin: f32 = 0,
    weave: ?weave.Weave = null,
    weft: [2]f32 = undefined,
    /// The cells that the parcels' step under way is counted into, the clock it ends at and how long it is; how many frames share it and
    /// how many of them have been; and the clock of the cells that are there.
    round: [2]f32 = undefined,
    /// Which of them can be in sight, and of those that are there.
    sight: [2][2]f32 = undefined,
    until: f64 = 0,
    lasts: f32 = 0,
    takes: u32 = 1,
    take: u32 = 0,
    stood: f64 = 0,
    body: gpu.ComputePipeline,
    /// What of the falling water dims the light some way off, once a step.
    shine: gpu.ComputePipeline = undefined,
    /// The falling water as marched: its light, and how far off it is and how it moves.
    bodies: ?[2]gpu.Texture = null,
    /// How many pixels wide those are that the falling water is marched through.
    each: u32 = 2,
    /// Whether the spray is marched beside the falling water this frame.
    beside: bool = false,
    whole: [2]u32 = undefined,
    /// That light at the picture's own size, put together over some frames; the last's and this one's by turns.
    kept: ?[2]gpu.Texture = null,
    settle: gpu.ComputePipeline,
    haze: gpu.ComputePipeline,
    count: u32 = 0,
    spectrum: [2]gpu.Texture,
    transforms: [2]gpu.ComputePipeline,
    fft_groups: [2]gpu.BindGroup,
    uniform: gpu.Buffer,
    /// What the foot shoots up now (`Settings.shots`).
    shots: gpu.Buffer,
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
    /// How thick the spray is as the light meets it, in cells half as large as `light`'s.
    dims: gpu.Texture,
    /// The clouds' billows in a small table.
    heaps: gpu.Texture,
    thicken: gpu.ComputePipeline,
    mist: gpu.ComputePipeline,
    view: gpu.RenderPipeline,
    spray: gpu.RenderPipeline,
    /// The spray at half the picture's size: as marched, its light and how far off it is; put together, the last frame's light and this one's by turns, and
    /// how far off that is; and how far off the falling water is and what it lets through, for the next frame's march.
    fog: ?[6]gpu.Texture = null,
    groups: [2]Groups = undefined,
    side: u1 = 0,
    fresh: bool = true,
    last: f64 = 0,

    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator) !Cascade {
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
        const heaps = try d.createTexture(.{ .width = clouds.heap_size[0], .height = clouds.heap_size[1], .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
        const texels = try clouds.heaps(allocator);
        defer allocator.free(texels);
        d.writeTexture(heaps, 0, 0, texels);
        var finer = volume;
        finer.width *= 2;
        finer.height *= 2;
        finer.layers *= 2;
        const modes: gpu.TextureDesc = .{ .width = 128, .height = 128, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } };
        const spectrum = [2]gpu.Texture{ try d.createTexture(modes), try d.createTexture(modes) };
        const rows = try compute(d, @embedFile("shaders/cascadefft"), &.{ .uniform, .image }, &.{});
        const columns = try compute(d, @embedFile("shaders/cascadefft_column"), &.{ .uniform, .texture, .image }, &.{});
        return .{
            .mist = try compute(d, @embedFile("shaders/cascademist"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .texture, .texture, .texture, .texture, .image, .image, .storage, .texture, .texture }, &.{ .uniform, .texture, .sampler }),
            .thicken = try compute(d, @embedFile("shaders/cascademist_dims"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .texture, .texture, .texture, .texture, .image, .image, .storage, .image, .texture }, &.{ .uniform, .texture, .sampler }),
            .body = try compute(d, @embedFile("shaders/cascadevolume"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .texture, .texture, .image, .image, .texture }, &.{ .uniform, .texture, .sampler }),
            .settle = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/cascadesettle")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .uniform, .uniform, .texture, .texture, .texture, .sampler, .image, .image } }),
            .haze = try d.createComputePipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/cascadesettle_haze")), .entry = "cs_main", .workgroup_size = 256, .bindings = &.{ .uniform, .uniform, .texture, .texture, .texture, .sampler, .image, .image } }),
            .light = light,
            .dims = try d.createTexture(finer),
            .heaps = heaps,
            .glow = .{ try d.createTexture(volume), try d.createTexture(volume) },
            .bounce = try compute(d, @embedFile("shaders/cascadebounce"), &.{ .uniform, .texture, .texture, .sampler, .image }, &.{}),
            .spectrum = spectrum,
            .transforms = .{ rows, columns },
            .fft_groups = .{ try d.createBindGroup(rows, &.{ .{ .buffer = uniform }, .{ .texture = spectrum[0] } }), try d.createBindGroup(columns, &.{ .{ .buffer = uniform }, .{ .texture = spectrum[0] }, .{ .texture = spectrum[1] } }) },
            .uniform = uniform,
            .shots = try d.createBuffer(.{ .size = stretches * alive * @sizeOf(Shot), .usage = .{ .storage = true, .copy_dst = true } }),
            .projection = try .init(d, uniform, air[1], air[0], cells, "_basin"),
            .drops = try d.createBuffer(.{ .size = particles * 32, .usage = .{ .storage = true } }),
            .deposits = try d.createBuffer(.{ .size = (cells * 5 + 128 * 64) * 4, .usage = .{ .storage = true } }),
            .air = air,
            .river = .{ try d.createTexture(film), try d.createTexture(film) },
            .clamp = try d.createSampler(.{ .address_mode = .clamp_to_edge }),
            .particles_step = try compute(d, @embedFile("shaders/cascadedrops"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .storage, .storage, .texture }, &.{}),
            .air_step = try compute(d, @embedFile("shaders/cascadeair"), &.{ .uniform, .texture, .sampler, .texture, .sampler, .storage, .image, .image, .storage }, &.{}),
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
        for (self.air ++ self.river ++ self.spectrum ++ self.glow ++ .{ self.light, self.dims, self.heaps }) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.shots, self.drops, self.deposits, self.projection.buffer }) |b| d.destroyBuffer(b);
    }

    pub fn advance(self: *Cascade, r: *render.Renderer, frame: *gpu.Frame, c: Settings, eye: @Vector(3, f32), ray: [3]@Vector(3, f32), level: f32, wind: [2]f32, seconds: f64, sun: @Vector(3, f32), size: [2]u32, scene: gpu.Texture, depth: gpu.Texture, t: Sea.Target) !void {
        const d = r.device;
        const sea = &r.water.?.sea.?;
        const anew = self.fog == null;
        if (anew) {
            const half: gpu.TextureDesc = .{ .width = (size[0] + 1) / 2, .height = (size[1] + 1) / 2, .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true, .copy_src = true } };
            var fog: [6]gpu.Texture = undefined;
            for (&fog, 0..) |*x, i| {
                errdefer for (fog[0..i]) |y| d.destroyTexture(y);
                x.* = try d.createTexture(half);
            }
            errdefer for (fog) |x| d.destroyTexture(x);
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
                self.body = try compute(d, @embedFile("shaders/cascadevolume_parcels"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .texture, .texture, .image, .image, .texture, .texture, .texture, .texture, .texture }, &.{ .uniform, .texture, .sampler });
                self.shine = try compute(d, @embedFile("shaders/cascadevolume_shine"), &.{ .uniform, .uniform, .texture, .sampler, .texture, .sampler, .texture, .texture, .texture, .texture, .image, .image, .texture, .texture, .texture, .image, .image }, &.{ .uniform, .texture, .sampler });
            }
            const waves = R{ .texture = self.spectrum[1] };
            const linear = R{ .sampler = self.clamp };
            const deposits = R{ .buffer = self.deposits };
            const drops = R{ .buffer = self.drops };
            const shots = R{ .buffer = self.shots };
            const lit = R{ .texture = self.light };
            const dims = R{ .texture = self.dims };
            const heaps = R{ .texture = self.heaps };
            const seen = [_]R{ .{ .texture = depth }, .{ .texture = t.grid } };
            const fallen = [_]R{ .{ .texture = body }, .{ .texture = far } };
            const lights = r.sky.resources()[0..3].*;
            for (&self.groups, 0..) |*g, i| {
                const old = R{ .texture = self.river[1 - i] };
                const air = R{ .texture = self.air[0] };
                const now = R{ .texture = self.air[1] };
                const field = [_]R{ v, u, .{ .texture = self.river[i] }, linear } ++ noise;
                const marched = [_]R{ v, u, liquid, linear } ++ noise ++ .{R{ .texture = self.river[i] }} ++ seen ++ .{lit} ++ fallen ++ .{heaps};
                g.* = .{
                    .drops = try d.createBindGroup(self.particles_step, &.{ v, u, old, linear, air, drops, deposits, liquid }),
                    .air = try d.createBindGroup(self.air_step, &([_]R{ u, air, linear } ++ noise ++ .{ deposits, now, lit, shots })),
                    .bounce = try d.createBindGroup(self.bounce, &.{ u, lit, .{ .texture = self.glow[1 - i] }, linear, .{ .texture = self.glow[i] } }),
                    .flow = try d.createBindGroup(self.flow_step, &([_]R{ u, old, linear } ++ noise ++ .{ air, deposits, R{ .texture = self.river[i] }, waves })),
                    .grid = try d.createBindGroup(self.grid, &(field ++ .{waves})),
                    .shine = if (self.weave) |w| try d.createBindGroup(self.shine, &(marched ++ .{ R{ .texture = w.cloth }, R{ .texture = w.veer }, R{ .texture = w.dims[0] }, R{ .texture = w.dims[1] } } ++ lights)) else undefined,
                    .body = if (self.weave) |w| try d.createBindGroup(self.body, &(marched ++ .{ R{ .texture = w.cloth }, R{ .texture = w.veer }, R{ .texture = w.dims[0] }, R{ .texture = w.dims[1] } } ++ lights)) else try d.createBindGroup(self.body, &(marched ++ lights)),
                    .settle = try d.createBindGroup(self.settle, &([_]R{ v, u } ++ fallen ++ .{ R{ .texture = kept[1 - i] }, linear, R{ .texture = kept[i] }, R{ .texture = fog[5] } })),
                    .haze = try d.createBindGroup(self.haze, &.{ v, u, .{ .texture = fog[0] }, .{ .texture = fog[1] }, .{ .texture = fog[3 - i] }, linear, .{ .texture = fog[2 + i] }, .{ .texture = fog[4] } }),
                    .dims = try d.createBindGroup(self.thicken, &([_]R{ v, u, lit, linear, R{ .texture = depth } } ++ fallen ++ .{ R{ .texture = self.glow[i] }, air, R{ .texture = fog[0] }, R{ .texture = fog[1] }, shots, dims, heaps } ++ lights)),
                    // Beside the falling water it sees the last frame's.
                    .mist = .{
                        try d.createBindGroup(self.mist, &([_]R{ v, u, lit, linear, R{ .texture = depth } } ++ fallen ++ .{ R{ .texture = self.glow[i] }, air, R{ .texture = fog[0] }, R{ .texture = fog[1] }, shots, dims, heaps } ++ lights)),
                        try d.createBindGroup(self.mist, &([_]R{ v, u, lit, linear, R{ .texture = depth } } ++ @as([2]R, @splat(.{ .texture = fog[5] })) ++ .{ R{ .texture = self.glow[i] }, air, R{ .texture = fog[0] }, R{ .texture = fog[1] }, shots, dims, heaps } ++ lights)),
                    },
                    .view = try d.createBindGroup(self.view, &(field ++ seen ++ .{ R{ .texture = t.moved }, R{ .texture = scene }, R{ .texture = fog[2 + i] }, R{ .texture = kept[i] }, R{ .texture = far }, R{ .texture = fog[4] }, waves, air, lit } ++ lights)),
                    .spray = try d.createBindGroup(self.spray, &.{ v, u, drops, .{ .texture = t.depth }, lit, linear, .{ .texture = fog[2 + i] } }),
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
        const weft = weave.spread((aside - std.math.tau * @round(aside / std.math.tau)) * c.radius, (ray[2][0] * from[1] - ray[2][2] * from[0]) / @max(1e-3, std.math.hypot(from[0], from[1])));
        if (reset) self.weft = weft;
        // The parcels step some thirty times a second, however many frames share a step: it ends with the last of them.
        if (reset) self.take = 0;
        const shared = self.takes > 1;
        if (self.take == 0) {
            // What frames have counted together is made cells of now, and is what they count beside until the next.
            if (shared and !reset) {
                self.weft = self.round;
                self.sight[1] = self.sight[0];
                self.stood = self.until;
            }
            self.takes = if (reset or self.weave == null) 1 else sharers(dt);
            if (reset) self.stood = seconds - dt;
            self.until = @max(self.stood, seconds + @as(f64, dt) * @as(f64, @floatFromInt(self.takes - 1)));
            self.lasts = @floatCast(@min(self.until - self.stood, 0.05));
            self.round = weft;
            self.sight[0] = c.sight(level, self.origin, weft, eye, ray);
        }
        const take = self.take;
        const was = self.weft;
        if (self.takes == 1) {
            self.weft = self.round;
            self.sight[1] = self.sight[0];
            self.stood = self.until;
        }
        self.take = (take + 1) % self.takes;
        // The spray is marched beside the falling water where that was marched alike the frame before.
        self.beside = shared and self.takes > 1 and !anew and !reset;
        self.each = if (self.weave == null or self.takes > 1) 2 else 1;
        var shots, const many = c.shots(level, seconds);
        // The air that a throw has given its push to goes on up with it, ever slower.
        for (&shots) |*s| s.head[1] += 6 * (c.crest - level) / 54 * (1 - @exp(-s.since / 1.2));
        const u: Uniform = .{
            .rim = c.centre ++ .{ c.radius, c.crest },
            .pool = .{ level, c.speed, @floatCast(@mod(seconds, 4096)), dt },
            .sun = .{ sun[0], sun[1], sun[2], if (reset) 1 else 0 },
            .grid = .{ @floatFromInt(across), flight, @max(1, (c.radius + std.mem.max(f32, &c.bends)) / 58, (c.crest - level + 6) / 36), self.origin },
            .arc = .{ std.math.degreesToRadians(c.from), std.math.degreesToRadians(c.sweep) } ++ wind,
            .foam = c.foam ++ .{c.flow},
            .clear = c.clear ++ .{@as(f32, if (c.heads) 1 else 0)},
            .weft = .{ self.weft[0], self.weft[1], @floatFromInt(if (self.weave) |w| w.count else 0), @floatFromInt(self.each) },
            .weft_was = was ++ .{ @as(f32, @floatFromInt(many)), @as(f32, @floatFromInt(self.count % 4)) },
            .bends = c.bends,
            .turn = (if (self.each == 1) turns[0] else turns[if (self.takes > 1) self.count % 8 else self.count % 4]) ++ r.taa.jitter(),
            .was = if (reset or anew) @splat(@splat(0)) else if (r.taa.last) |last| @bitCast(last) else @splat(@splat(0)),
            .round = self.round ++ .{ @as(f32, @floatCast(@mod(self.until, 4096))), self.lasts },
            .sight = self.sight[0] ++ self.sight[1],
            .take = .{ @floatFromInt(self.takes), @floatFromInt(take), @floatCast(std.math.clamp(seconds - self.stood, 0, 0.05)), if (self.beside) 1 else 0 },
        };
        self.count +%= 1;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&u));
        d.writeBuffer(self.shots, 0, std.mem.asBytes(&shots));
        self.last = seconds;
        self.fresh = false;
        self.side ^= 1;
        const g = self.groups[self.side];
        for (self.transforms, self.fft_groups) |pipeline, group| flow.run(frame, r, "river FFT", pipeline, group, 128);
        // What comes once a step is spread over its frames, or the first would take the longest by far.
        const last = self.takes - 1;
        if (take == last) self.liquid.?.step(r, frame, self.side, reset);
        if (self.weave) |*w| if (self.takes == 1) w.step(r, frame, if (reset) @intFromFloat(@ceil(1.2 * flight / dt)) else null) else if (take == 0) w.fold(r, frame, shared);
        if (self.weave != null and take == 0) flow.run(frame, r, "falls shine", self.shine, g.shine, weave.wide / 64);
        flow.run(frame, r, "falls spray", self.particles_step, g.drops, particles / 64);
        if (take == @min(1, last)) flow.run(frame, r, "falls impact", self.air_step, g.air, cells / 64);
        const times: u32 = if (reset) bounces else 1;
        for (1..times + 1) |i| flow.run(frame, r, "falls glow", self.bounce, self.groups[self.side ^ @as(u1, @truncate(times - i))].bounce, cells / 64);
        if (take == @min(2, last)) self.projection.draw(frame, r, cells, "falls pressure");
        flow.run(frame, r, "falls shade", self.thicken, g.dims, 8 * cells / 64 / self.takes);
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
        // At once: at the end of each few long rays are left, which would keep all of the card waiting.
        var pass = frame.beginComputePass();
        r.label("falling water");
        const spray_lots = tiles(self.whole, if (self.takes > 1) 4 else 2);
        if (self.beside) {
            pass.setPipeline(self.mist);
            pass.setBindGroup(g.mist[1]);
            pass.dispatch(spray_lots);
        }
        pass.setPipeline(self.body);
        pass.setBindGroup(g.body);
        pass.dispatch(tiles(self.whole, self.each));
        if (self.takes > 1) self.weave.?.share(&pass, (self.take + self.takes - 1) % self.takes, self.takes); // `take` is the next frame's already
        pass.end();
        flow.run(frame, r, "falls settle", self.settle, g.settle, (self.whole[0] * self.whole[1] + 255) / 256);
        if (!self.beside) flow.run(frame, r, "falls mist", self.mist, g.mist[0], spray_lots);
        flow.run(frame, r, "falls settle", self.haze, g.haze, ((self.whole[0] + 1) / 2 * ((self.whole[1] + 1) / 2) + 255) / 256);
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
