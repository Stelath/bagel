//! What the open air sounds like: wind, leaves and grass, streams and falls, waves on a shore, rain and thunder, birds,
//! insects and frogs, and the walker's own steps, all made as it runs. A game says what lies around (`Around`) and tells
//! `update` where the listener is; everything else follows from that, the weather and the hour.
//!
//! Everything is decided on ticks of the mixer's own clock, a hundred a second, so the frame rate changes nothing but
//! how finely a movement is followed. What never stops is added up as power in octaves for each ear (air.zig) and played
//! by the mixer's beds; what happens at one moment is a voice. Where the levels come from is in docs/audio.md.
const std = @import("std");
const mixer = @import("mixer.zig");
const air = @import("air.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const Environment = @import("../render/environment.zig").Environment;
const Mixer = mixer.Mixer;
const Heard = air.Heard;
const Spectrum = air.Spectrum;
const Vec3 = math.Vec3;
const lerp = std.math.lerp;
const smooth = air.smooth;
const sway = air.sway;
const tau = std.math.tau;

pub const Call = @import("birds.zig").Call;
pub const shore = @import("shore.zig");
pub const Sea = shore.Sea;

/// Frames a tick lasts.
const tick_frames = mixer.ramp;
const ticks_per_second = mixer.rate / tick_frames;
/// Ticks between two looks at the sources that move slowly or not at all.
const look_ticks = 4;
/// What the recipes' levels are multiplied by: those of the listening study docs/audio.md describes, 3 dB down to leave
/// room for peaks.
const level = 5.547 * 0.7;

/// Maps of the ground, one byte every `spacing` metres, `side` a side. One left empty is 0 everywhere.
pub const Maps = struct {
    side: usize,
    spacing: f32,
    grass: []const u8 = &.{},
    litter: []const u8 = &.{},
    gravel: []const u8 = &.{},
    rock: []const u8 = &.{},
    sand: []const u8 = &.{},
    shrubs: []const u8 = &.{},
    /// Tall plants in flower, which bees visit.
    flowers: []const u8 = &.{},
    /// How much of the sky the crowns hide, how much of that is conifers, and the crowns' height in
    /// `canopy_height_unit`s.
    cover: []const u8 = &.{},
    conifer: []const u8 = &.{},
    crowns: []const u8 = &.{},
};

/// A stretch of running water.
pub const Run = struct {
    at: Vec3,
    /// How much it gives off, 1 for a metre of a stream 4 m wide on an even bed.
    strength: f32,
    /// 0 for smooth water to 1 for a riffle.
    riffle: f32,
    /// Metres across; walking in it splashes.
    width: f32 = 0,
};

/// A strand of falling water.
pub const Fall = struct {
    /// Where it lands.
    foot: Vec3,
    height: f32,
    /// Litres a second.
    flow: f32,
    /// How much of it lands in standing water, 0 for all on rock.
    pool: f32 = 0,
};

/// What there is to hear around the listener. The slices must outlive the `Nature`.
pub const Around = struct {
    ground: format.Ground,
    maps: Maps,
    runs: []const Run = &.{},
    falls: []const Fall = &.{},
    /// The sea's edge, by `shore.shores`; silent without `Nature.sea`.
    shore: []const shore.Shore = &.{},
    /// Still water frogs sit by.
    pools: []const Vec3 = &.{},
    calls: []const Call = &Call.wood,
    /// Whether cicadas sing in the broad-leaved crowns on a hot day.
    cicadas: bool = false,
};

// The study's recipes. Low, middle and high air; then four parts of a stream.
const air_parts = [_]Spectrum{ air.noise(72, 440, -0.5, 0.013), air.noise(300, 2350, -0.8, 0.009), air.noise(1600, 9800, -0.65, 0.006) };
const water_parts = [_]Spectrum{ air.noise(95, 495, -0.3, 0.011), air.noise(380, 1730, -0.3, 0.016), air.noise(1400, 7100, -0.3, 0.010), air.noise(4900, 17_000, -0.2, 0.006) };
/// Wind tearing at the ear itself, for 1 m/s; its power goes as the fourth power of the wind.
const ear_wind: Spectrum = air.noise(20, 110, -1, 0.00026);
/// Dry sand on the move over the beach.
const blown = air.noise(4000, 14_000, 0, 0.0012);
/// A litre a second falling a metre: on wet rock, into a pool (5 to 10 dB more from 250 Hz to 2 kHz, Galbrun and Ali
/// 2013), and the thud a heavy strand adds.
const on_rock = air.noise(800, 14_000, -0.4, 0.125);
const in_pool = air.noise(330, 5500, -0.5, 0.22);
const thud = air.noise(50, 420, -0.4, 0.045);
/// A wave of loss 1 along a metre of shore: small ones peak around 1 kHz (Bolin and Abom 2010), and the higher the wave
/// the more it is even from 100 Hz to 1.6 kHz with 5 to 6 dB an octave less above (Tollefsen and Byrne 2011).
const small_wave = air.noise(420, 6000, -0.45, 0.7);
const large_wave = air.noise(70, 1700, -0.5, 0.7);
/// Its front falling over, which adds most from 50 to 100 Hz (Dallas and Tollefsen 2015).
const plunge = air.noise(45, 230, -0.3, 0.45);
/// The wash running up a metre of sand, and what it leaves running back through it.
const rush = air.noise(700, 7000, -0.5, 0.020);
const hiss = air.noise(2600, 15_000, -0.25, 0.017);
/// 10 mm of rain an hour on leaves, on the ground and on water.
const rain_leaves = air.noise(900, 11_000, -0.3, 0.018);
const rain_ground = air.noise(300, 7000, -0.5, 0.009);
const rain_water = air.noise(1200, 15_000, 0, 0.010);
const rain_heavy = air.noise(110, 900, -0.5, 0.010);

pub const Nature = struct {
    around: Around,
    /// The sea as the game draws it, if it does.
    sea: ?Sea = null,
    /// Millimetres an hour.
    rain: f32 = 0,

    random: std.Random.DefaultPrng = .init(7419),
    /// The frame the next tick is due.
    due: u64 = 0,
    /// Where the last tick was heard from, and the clock of the wind and the sea then; null before the first.
    last: ?struct { eye: Vec3, scroll: [2]f64, seconds: f64 } = null,
    /// Metres a second, smoothed, and metres walked since the last footstep.
    speed: f32 = 0,
    walked: f32 = 0,
    left_foot: bool = false,
    // Smoothed, so that a jump across the world fades.
    near: Near = .{},
    look: Look = .{},
    /// Metres of detour over the ground from each run, fall and stretch of shore, looked up a few at a time.
    detours: []f32,
    right: Vec3 = .{ 1, 0, 0 },
    birds: [6]Bird = @splat(.{}),
    crickets: [4]Singer = @splat(.{}),
    cicadas: [3]Singer = @splat(.{}),
    frogs: [3]Singer = @splat(.{}),
    bees: [3]Singer = @splat(.{}),

    const Near = struct {
        /// Leaves around, 0 to 1, in all and on each side, and the share of conifers' needles among them.
        wood: f32 = 0,
        leaves: [2]f32 = .{ 0, 0 },
        needles: f32 = 0,
        grass: f32 = 0,
        flowers: f32 = 0,
        sand: f32 = 0,
        /// How open to the wind the ground lies, 1 for level ground.
        exposure: f32 = 1,
        /// How much stream there is near: 1 on its bank, and how broken it is.
        water: f32 = 0,
        riffle: f32 = 0,
        /// How wet the leaves are: they drip on after the rain.
        wet: f32 = 0,
        streams: Heard = .{},
        falls: Heard = .{},
        surf: Heard = .{},
    };
    /// What the last look found, which `near` closes in on, and where its short sounds come from.
    const Look = struct {
        streams: Heard = .{},
        falls: Heard = .{},
        surf: Heard = .{},
        water: f32 = 0,
        riffle: f32 = 0,
        /// The weight of all streams heard, and of the falls and the waves breaking near by.
        run_weight: f32 = 0,
        fall_weight: f32 = 0,
        break_weight: f32 = 0,
        break_at: Vec3 = @splat(0),
    };

    /// The world as a tick finds it.
    const Now = struct {
        at: u64,
        listener: mixer.Listener,
        /// Metres above the ground, and moved since the last tick.
        height: f32,
        moved: f32,
        walking: bool,
        hour: f32,
        /// The wind's loudness, 1 at 2.6 m/s, its metres a second and the way it blows.
        wind: f32,
        speed: f32,
        along: Vec3,
        /// How far the plants' gusts have blown, in metres.
        scroll: [2]f64,
        seconds: f64,

        fn tick(now: Now) u64 {
            return now.at / tick_frames;
        }
    };

    /// `allocator` must outlive it; nothing is allocated later. Gives the beds of `m` their bands.
    pub fn init(allocator: std.mem.Allocator, m: *Mixer, around: Around) !Nature {
        air.tune(m);
        const detours = try allocator.alloc(f32, around.runs.len + around.falls.len + around.shore.len);
        @memset(detours, 0);
        return .{ .around = around, .detours = detours };
    }

    /// Posts the ticks up to `m.lead` ahead of its clock, following the camera from where the last call left it.
    pub fn update(n: *Nature, m: *Mixer, position: Vec3, target: Vec3, sky: Environment, walking: bool, dt: f32) void {
        const clock = m.clock.load(.acquire);
        // After a stall, on from now: no burst of what was missed.
        n.due = @max(n.due, clock);
        const count = (clock + m.lead + tick_frames - 1 -| n.due) / tick_frames;
        if (count == 0) return; // `last` stays, so the movement counts on the next one
        const w = sky.weather;
        const blown_by = @as(f64, w.wind_speed) * sky.seconds;
        const scroll = [2]f64{ blown_by * @cos(@as(f64, w.wind_direction)), blown_by * @sin(@as(f64, w.wind_direction)) };
        const cut = if (n.last) |l| math.length(position - l.eye) > if (walking) 2 else @max(12, 400 * dt) else true;
        if (cut) {
            n.speed = 0;
            n.walked = 0;
        }
        const from = if (cut) @TypeOf(n.last.?){ .eye = position, .scroll = scroll, .seconds = sky.seconds } else n.last.?;
        const forward = target - position;
        const right = math.normalize(.{ -forward[2], 0, forward[0] });
        n.right = right;
        for (0..count) |i| {
            const t = @as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(count));
            const eye = from.eye + (position - from.eye) * @as(Vec3, @splat(t));
            n.tick(m, .{
                .at = n.due,
                .listener = .{ .position = eye, .right = right },
                .height = eye[1] - n.around.ground.height(eye[0], eye[2]),
                .moved = math.length(position - from.eye) / @as(f32, @floatFromInt(count)),
                .walking = walking,
                .hour = sky.time_of_day,
                .wind = 4.62 * w.wind_speed / (w.wind_speed + 9.4), // levelling off in a storm
                .speed = w.wind_speed,
                .along = .{ @cos(w.wind_direction), 0, @sin(w.wind_direction) },
                .scroll = .{ lerp(from.scroll[0], scroll[0], t), lerp(from.scroll[1], scroll[1], t) },
                .seconds = lerp(from.seconds, sky.seconds, t),
            });
            n.due += tick_frames;
        }
        n.last = .{ .eye = position, .scroll = scroll, .seconds = sky.seconds };
    }

    fn tick(n: *Nature, m: *Mixer, now: Now) void {
        const near = &n.near;
        n.speed += 0.1 * (now.moved * ticks_per_second - n.speed);
        const share: f32 = if (now.at == 0) 1 else 0.1;
        n.feel(now, share);
        if (now.at == 0 or now.tick() % look_ticks == 0) n.survey(now);
        ease(&near.water, n.look.water, share);
        ease(&near.riffle, n.look.riffle, share);
        near.streams.ease(n.look.streams, share);
        near.falls.ease(n.look.falls, share);
        near.surf.ease(n.look.surf, @min(1, 3 * share));

        var heard: Heard = .{};
        const gust = n.wind(now, &heard);
        n.water(now, &heard);
        if (n.rain > 0 or near.wet > 0.01) n.shower(m, now, &heard);
        m.levels(now.at, heard.levels(level));

        n.leaves(m, now, gust);
        n.splashes(m, now);
        if (n.look.fall_weight > 1e-4) n.drops(m, now);
        if (n.look.break_weight > 0) n.spill(m, now);
        if (now.walking) n.walk(m, now);
        // The plants brushed past, on foot or flying through them.
        if (now.height < 2.6 and n.speed > 0.2) {
            const p = now.listener.position;
            const shrubs = n.map(n.around.maps.shrubs, p[0], p[2]);
            const tall = near.grass + near.flowers;
            const pace = n.speed / 1.55;
            if (n.chance(@min(pace, 3) * (7 * tall + 11 * shrubs))) play(m, now, .{
                .length = n.between(0.2, 0.38),
                .noise = @sqrt(@min(pace, 3)) * lerp(0.003, 0.006, shrubs / (shrubs + tall + 0.01)) * n.between(0.6, 1.2),
                .band = .of(n.between(700, 1100), n.between(7000, 10_000), -0.4),
                .shape = .{ .swell = 2 },
                .echoes = true,
            }, .at(n.between(-0.8, 0.8), 1));
        }
        for (&n.birds, 0..) |*b, i| n.sing(m, now, b, i);
        for (&n.crickets, 0..) |*c, i| n.chirp(m, now, c, i);
        if (n.around.cicadas) for (&n.cicadas, 0..) |*c, i| n.drone(m, now, c, i);
        if (n.around.pools.len > 0) for (&n.frogs) |*c| n.croak(m, now, c);
        if (n.around.maps.flowers.len > 0) for (&n.bees, 0..) |*c, i| n.buzz(m, now, c, i);
    }

    /// Takes in the plants and the ground around, `share` of the way from what was there before.
    fn feel(n: *Nature, now: Now, share: f32) void {
        const p = now.listener.position;
        const near = &n.near;
        const maps = &n.around.maps;
        // From forty metres up the ground no longer rustles.
        const low = std.math.clamp((45 - now.height) / 30, 0, 1);
        var leaf: [2]f32 = .{ 0, 0 };
        var needles: f32 = 0;
        var around: f32 = 0;
        for (0..8) |i| {
            const a = tau / 8.0 * @as(f32, @floatFromInt(i));
            const dir: Vec3 = .{ @cos(a), 0, @sin(a) };
            const c = 0.6 * n.map(maps.cover, p[0] + 12 * dir[0], p[2] + 12 * dir[2]) + 0.4 * n.map(maps.cover, p[0] + 32 * dir[0], p[2] + 32 * dir[2]);
            needles += c * n.map(maps.conifer, p[0] + 12 * dir[0], p[2] + 12 * dir[2]);
            const side = math.dot(dir, now.listener.right);
            leaf[0] += c * (1 - side) / 8;
            leaf[1] += c * (1 + side) / 8;
            around += n.around.ground.height(p[0] + 90 * dir[0], p[2] + 90 * dir[2]) / 8;
        }
        const over = n.map(maps.cover, p[0], p[2]);
        ease(&near.wood, low * smooth(0.1, 0.65, 0.5 * over + 0.25 * (leaf[0] + leaf[1])), share);
        for (&near.leaves, leaf) |*o, l| ease(o, low * @min(1, 1.3 * l), share);
        ease(&near.needles, needles / @max(4 * (leaf[0] + leaf[1]), 1e-3), share);
        ease(&near.grass, low * n.map(maps.grass, p[0], p[2]), share);
        ease(&near.flowers, low * n.map(maps.flowers, p[0], p[2]), share);
        ease(&near.sand, low * n.map(maps.sand, p[0], p[2]), share);
        ease(&near.exposure, std.math.clamp(1 + (p[1] - around) / 70, 0.7, 1.35), share);
    }

    /// Adds up the water around. Every stretch adds its power, so a bend, a fork or a denser line is no louder than its
    /// water, and a wide shore sounds wide.
    fn survey(n: *Nature, now: Now) void {
        const p = now.listener.position;
        var l: Look = .{};
        var riffle: f32 = 0;
        for (n.around.runs, 0..) |r, i| {
            const w = weigh(r, p);
            if (w == 0) continue;
            l.run_weight += w;
            riffle += w * r.riffle;
            // Low flow throughout, and what breaks over the stones where it drops.
            var power: Spectrum = @splat(0);
            for (water_parts, [_]f32{ 1.1 - 0.4 * r.riffle, 0.85 + 0.55 * r.riffle, 0.6 + 0.95 * r.riffle, 0.4 + 0.9 * r.riffle }) |part, x| power += part * @as(Spectrum, @splat(2 * w * x * x));
            l.streams.add(power * n.path(now, i, r.at), bearing(now.listener, r.at));
        }
        // On a bank it comes to about 1, and between two it is no more than a little over.
        l.water = @min(1.2, @sqrt(l.run_weight));
        if (l.run_weight > 0) {
            l.riffle = riffle / l.run_weight;
            const quiet: Spectrum = @splat(@min(1, 1.2 / @sqrt(l.run_weight)));
            l.streams = blk: {
                var h: Heard = .{};
                h.plus(l.streams, quiet, quiet);
                break :blk h;
            };
        } else l.riffle = n.look.riffle;

        for (n.around.falls, n.around.runs.len..) |f, i| {
            const w = strike(f) / (square(f.foot - p) + 4);
            if (w < 1e-6) continue;
            // Beaten to foam in a heavy strand the water booms as well.
            const heavy = f.flow / (f.flow + 8) * f.height / (f.height + 6);
            const power = on_rock * @as(Spectrum, @splat(1 - 0.7 * f.pool)) + in_pool * @as(Spectrum, @splat(f.pool)) + thud * @as(Spectrum, @splat(4 * heavy));
            l.falls.add(power * @as(Spectrum, @splat(w)) * n.path(now, i, f.foot), bearing(now.listener, f.foot));
            if (w > 1e-3) l.fall_weight += w;
        }

        if (n.sea) |sea| for (n.around.shore, n.around.runs.len + n.around.falls.len..) |*s, i| {
            const at: Vec3 = .{ s.at[0], sea.level + 0.1, s.at[1] };
            const away = square(at - p);
            const heard_to = 350.0 * 350.0;
            if (away > heard_to) continue;
            const fade = 1 - away / heard_to;
            const way = n.path(now, i, at);
            var b: [4]shore.Breaker = undefined;
            for (b[0..shore.breakers(s, sea, now.seconds, &b)]) |x| {
                const crest = at + Vec3{ s.out[0] * x.out, 0, s.out[1] * x.out };
                // The deeper the foam is beaten in, the more of the loss is heard.
                const w = x.loss * x.height * x.height * s.length * fade / (square(crest - p) + 6);
                const high: Spectrum = @splat(smooth(0.1, 0.8, x.height));
                // Loudest as it falls over; the bore that runs on in has less air to beat in.
                const power = (small_wave + (large_wave - small_wave) * high) * @as(Spectrum, @splat(0.25 + 3 * x.fall)) + plunge * @as(Spectrum, @splat(x.fall));
                l.surf.add(power * @as(Spectrum, @splat(w)) * way, bearing(now.listener, crest));
                if (away < 40 * 40) {
                    l.break_weight += w;
                    if (n.unit() * l.break_weight < w) l.break_at = crest;
                }
            }
            if (away < 80 * 80) {
                const x = shore.wash(sea, now.seconds, s.at[0], s.at[1]);
                const w = x.high * x.high * 100 * s.length * fade / (away + 4);
                // Water running back over rock leaves nothing in it to hiss.
                const back = x.back * (0.25 + 0.75 * n.map(n.around.maps.sand, s.at[0], s.at[1]));
                l.surf.add((rush * @as(Spectrum, @splat(x.up * x.up)) + hiss * @as(Spectrum, @splat(back * back))) * @as(Spectrum, @splat(w)) * way, bearing(now.listener, at));
            }
        };
        n.look = l;
    }

    /// The share of its power that source `i`, at `from`, brings to the listener past the air and the hills.
    fn path(n: *Nature, now: Now, i: usize, from: Vec3) Spectrum {
        const to = now.listener.position;
        const turns = 16;
        if (now.at == 0 or i % turns == now.tick() / look_ticks % turns) n.detours[i] = air.detour(n.around.ground, from + Vec3{ 0, 0.3, 0 }, to);
        const reach = air.reach(math.length(from - to));
        return if (n.detours[i] == 0) reach else reach * air.behind(n.detours[i]);
    }

    fn weigh(r: Run, p: Vec3) f32 {
        const reach = 130;
        const to = r.at - p;
        const d2 = to[0] * to[0] + to[2] * to[2];
        if (d2 > reach * reach) return 0;
        // Dies out before the reach, so that stretches come and go unheard.
        return r.strength / (d2 + to[1] * to[1] + 3) * (1 - d2 / (reach * reach));
    }

    /// The power a strand strikes with: its flow times the height it falls, less what the air holds back.
    fn strike(f: Fall) f32 {
        return f.flow * f.height / (1 + f.height / 12);
    }

    /// The moving air, by the plants' own gusts. Returns the wind's strength at the listener.
    fn wind(n: *Nature, now: Now, heard: *Heard) f32 {
        const near = n.near;
        const t = @as(f64, @floatFromInt(now.at)) / mixer.rate;
        const p = now.listener.position;
        // `windAt` of shaders/shared.slang: the same field, passing over the same place. 0.6 is its mean here.
        const eddy = air.field((p[0] - now.scroll[0] * 0.5) / 8, (p[2] - now.scroll[1] * 0.5) / 8, 160, 3);
        const blow = (0.26 + 0.50 * air.field((p[0] - now.scroll[0]) / 40, (p[2] - now.scroll[1]) / 40, 64, 3) + 0.19 * eddy) / 0.6;
        const flurry = 0.91 + 0.32 * sway(t * 0.48, 1) + 0.16 * sway(t * 1.6, 2) + 0.16 * @sin(@as(f32, @floatCast(@mod(t * 1.41, tau))));
        const gust = 0.65 * now.wind * near.exposure * (1 - 0.33 * near.wood - 0.4 * @min(near.water, 1)) * @max(0.05, (0.3 + 0.7 * blow) * flurry);
        // Each needle sheds eddies at 0.2 U / d Hz, d being a millimetre: a pine sighs higher the harder it blows.
        const tone: Spectrum = @splat(@log2(@max(200 * now.speed * (0.4 + 0.6 * blow), 60) / 1000) + 4);
        const off = (std.simd.iota(f32, air.octaves) - tone) * @as(Spectrum, @splat(0.9));
        const sigh = @exp(-off * off) * @as(Spectrum, @splat(0.45 * 0.011 * 0.011));
        // The air tears at the ear in the wind's way, which the wood shelters.
        const open = now.speed * near.exposure * (1 - 0.65 * near.wood) * (0.3 + 0.7 * blow);

        for (0..2) |ear| {
            const k: u32 = @intCast(ear * 8);
            const needles = near.leaves[ear] * near.needles;
            const broad = near.leaves[ear] - needles;
            // Stalks in flower swish lower than blades.
            const leaf = 0.4 - 0.25 * @max(near.sand, near.flowers) + 0.6 * near.grass * (1 - near.leaves[ear]) * (1 - 0.6 * near.flowers) + 1.2 * broad;
            const rustle = 1 + 0.33 * sway(t * 3, 4 + k) + 0.13 * sway(t * 13, 5 + k);
            var power: Spectrum = @splat(0);
            for (air_parts, [_]f32{ 1, 1 + 0.24 * sway(t * 2, 3 + k), leaf * rustle }) |part, x| power += part * @as(Spectrum, @splat(gust * gust * x * x));
            power += sigh * @as(Spectrum, @splat(gust * gust * needles * needles * (1 + 0.3 * sway(t * 1.3, 9 + k))));
            power += blown * @as(Spectrum, @splat(near.sand * std.math.pow(f32, @max(0, now.speed * blow - 5), 2)));
            // A little of each ear's air reaches the other, as it does around a head.
            const other = power * @as(Spectrum, @splat(1.0 / 16.0));
            const both = power * @as(Spectrum, @splat(0.25));
            const facing = 1 - 0.35 * math.dot(now.along, now.listener.right) * @as(f32, if (ear == 0) -1 else 1);
            const buffet = @max(0.1, 1 + 0.55 * sway(t * 1.1, 20 + k) + 0.45 * sway(t * 3.7, 21 + k)) * facing;
            const own = power + ear_wind * @as(Spectrum, @splat(std.math.pow(f32, open, 4) * buffet * buffet));
            if (ear == 0) {
                heard.left += own;
                heard.right += other;
            } else {
                heard.right += own;
                heard.left += other;
            }
            heard.both += both;
        }
        return gust;
    }

    /// Streams, falls and waves as the last looks found them, restless as water is.
    fn water(n: *Nature, now: Now, heard: *Heard) void {
        const near = &n.near;
        const t = @as(f64, @floatFromInt(now.at)) / mixer.rate;
        var flow: [2]Spectrum = undefined;
        var fall: [2]Spectrum = undefined;
        for (&flow, &fall, 0..) |*a, *b, ear| {
            const k: u32 = @intCast(ear * 8);
            a.* = @splat(1 + 0.22 * sway(t * 0.8, 9 + k) + 0.25 * sway(t * 3.8, 6 + k) + 0.15 * sway(t * 13, 7 + k));
            var x: [air.octaves]f32 = undefined;
            // The shorter the waves, the smaller and the quicker the clots of water that make them.
            for (&x, 0..) |*o, i| o.* = 1 + 0.16 * sway(t * (1.5 + 1.6 * @as(f64, @floatFromInt(i))), 40 + @as(u32, @intCast(i)) + 10 * k);
            b.* = x;
        }
        if (n.look.run_weight > 0 or near.water > 1e-4) heard.plus(near.streams, flow[0], flow[1]);
        if (n.around.falls.len > 0) heard.plus(near.falls, fall[0], fall[1]);
        if (n.sea != null) heard.plus(near.surf, fall[1], fall[0]);
    }

    /// Leaves and grass stirring in passing waves, each somewhere around.
    fn leaves(n: *Nature, m: *Mixer, now: Now, gust: f32) void {
        const near = n.near;
        const low = near.grass + near.flowers;
        const leafy = (near.leaves[0] + near.leaves[1]) * (1 - near.needles);
        if (!n.chance(9.3 * @min(1, 0.6 * low + leafy) * @min(gust, 1.5))) return;
        const right = n.unit() * (leafy + low) < near.leaves[1] * (1 - near.needles) + 0.5 * low;
        const pan = std.math.sqrt(n.unit()) * @as(f32, if (right) 1 else -1);
        const length = n.between(0.09, 0.9);
        play(m, now, .{
            .length = length,
            .noise = n.between(0.001, 0.007) * gust,
            .band = .of(n.between(900, 3300), n.between(5200, 10_300), -0.5),
            .shape = .{ .swell = 2 },
            .beat = .{ n.between(5, 21) / length, 0.23 },
        }, .at(pan, 1));
    }

    /// Bubbles bursting in the water nearby, each cluster at one spot of it.
    fn splashes(n: *Nature, m: *Mixer, now: Now) void {
        const total = n.look.run_weight;
        if (total < 1e-4 or !n.chance(14.3 * @min(1, @sqrt(total)) * (0.7 + 0.9 * n.near.riffle))) return;
        const p = now.listener.position;
        var pick = n.unit() * total;
        const i = for (n.around.runs, 0..) |r, i| {
            pick -= weigh(r, p);
            if (pick < 0) break i;
        } else return;
        const at = n.around.runs[i].at;
        const pan = bearing(now.listener, at);
        const loud = n.near.water * air.muffled(n.detours[i], 1000);
        for (0..n.random.random().intRangeAtMost(usize, 4, 27)) |_| {
            // A third of them small and sharp.
            const small = n.unit() < 0.33;
            const hz = if (small) n.between(1900, 7000) else n.between(360, 1900);
            const length = if (small) n.between(0.008, 0.02) else n.between(0.012, 0.066);
            const gain = if (small) 0.012 + 0.13 * std.math.pow(f32, n.unit(), 4) else n.between(0.010, 0.044);
            play(m, now, .{
                .length = length,
                .after = n.between(0, 0.26),
                .tone = gain,
                .noise = 0.24 * gain,
                .band = .of(700, 6800, 0),
                .pitch = .{ hz, hz * (1 + 2 * n.between(1.1, 6.8) * length), 0, 0, 0, 0 },
                .pitches = 2,
                .shape = .{ .strike = .{ 0.0007, if (small) n.between(200, 500) else n.between(70, 180) } },
            }, .at(pan + n.between(-0.1, 0.1), loud));
        }
    }

    /// The strands' own drops, near enough to be told apart, and the drips off the wet rock around them.
    fn drops(n: *Nature, m: *Mixer, now: Now) void {
        const total = n.look.fall_weight;
        const p = now.listener.position;
        const often = @min(420, 260 * @sqrt(total));
        const count: usize = @intFromFloat(often / ticks_per_second + n.unit());
        for (0..count) |_| {
            var pick = n.unit() * total;
            const i = for (n.around.falls, 0..) |f, i| {
                const w = strike(f) / (square(f.foot - p) + 4);
                if (w > 1e-3) pick -= w;
                if (pick < 0) break i;
            } else return;
            const f = n.around.falls[i];
            const at = f.foot + Vec3{ n.between(-0.6, 0.6), 0, n.between(-0.6, 0.6) };
            var ears = now.listener.hear(at, 1);
            const d = math.length(at - p);
            for (&ears.gain) |*g| g.* *= air.carry(3000, d) * air.muffled(n.detours[n.around.runs.len + i], 2000);
            const after = n.between(0, 1.0 / @as(f32, ticks_per_second));
            // Drops are of every size, few of them large.
            const heft = std.math.pow(f32, n.unit(), 3);
            if (n.unit() < 0.35 + 0.5 * f.pool) {
                var s = bubble(3.26 / lerp(0.0007, 0.0065, heft), lerp(0.05, 0.42, heft) * n.between(0.4, 1));
                s.after = after;
                play(m, now, s, ears);
            } else play(m, now, .{
                .length = 0.016,
                .after = after,
                .noise = lerp(0.12, 0.6, heft),
                .band = splat_bands[n.random.random().uintLessThan(usize, splat_bands.len)],
                .shape = .{ .strike = .{ 0.0002, n.between(300, 800) } },
            }, ears);
        }
        // One drip in a hollow rings on.
        if (n.chance(2.2 * @min(1, 6 * @sqrt(total)))) {
            const f = n.around.falls[n.random.random().uintLessThan(usize, n.around.falls.len)];
            var s = bubble(n.between(750, 2600), n.between(0.10, 0.28));
            s.echoes = true;
            const at = f.foot + Vec3{ n.between(-2, 2), 0, n.between(-2, 2) };
            if (square(at - p) < 30 * 30) n.send(m, now, s, at, 1.5, 1500);
        }
    }

    /// Bubbles thrown up where the nearest waves break.
    fn spill(n: *Nature, m: *Mixer, now: Now) void {
        const w = n.look.break_weight;
        if (!n.chance(16 * @min(1, 600 * w))) return;
        const at = n.look.break_at;
        const loud = @min(1, 55 * @sqrt(w)) * n.between(0.4, 1);
        const pan = bearing(now.listener, at);
        for (0..n.random.random().intRangeAtMost(usize, 3, 11)) |_| {
            const heft = n.unit() * n.unit();
            var s = bubble(3.26 / lerp(0.0011, 0.0075, heft), lerp(0.004, 0.020, heft));
            s.after = n.between(0, 0.22);
            play(m, now, s, .at(pan + n.between(-0.18, 0.18), loud));
        }
    }

    /// Rain on whatever is here: a bed of the many drops farther off, those close by one by one, and the drips from wet
    /// leaves, which outlast it.
    fn shower(n: *Nature, m: *Mixer, now: Now, heard: *Heard) void {
        const near = &n.near;
        const t = @as(f64, @floatFromInt(now.at)) / mixer.rate;
        ease(&near.wet, @min(1, n.rain / 2), if (n.rain > 0) 1.0 / (20.0 * ticks_per_second) else 1.0 / (90.0 * ticks_per_second));
        const p = now.listener.position;
        const cover = n.map(n.around.maps.cover, p[0], p[2]);
        const leafy = @min(1, 0.5 * (near.leaves[0] + near.leaves[1]) + 0.6 * cover + 0.35 * (near.grass + near.flowers));
        const wet_ground = @min(1, near.water + if (n.look.break_weight > 0) @as(f32, 0.7) else 0);
        const power = @as(Spectrum, @splat(n.rain / 10)) * (rain_leaves * @as(Spectrum, @splat(leafy)) + rain_ground * @as(Spectrum, @splat(1 - 0.7 * leafy)) + rain_water * @as(Spectrum, @splat(wet_ground)) + rain_heavy * @as(Spectrum, @splat(@min(1, n.rain / 40))));
        // Harder and softer as the squalls pass, each side a little on its own.
        const squall = [2]f32{ 1 + 0.18 * sway(t * 0.23, 30) + 0.08 * sway(t * 2.1, 31), 1 + 0.18 * sway(t * 0.23, 30) + 0.08 * sway(t * 2.1, 32) };
        heard.around(power * @as(Spectrum, @splat(squall[0] * squall[0])), power * @as(Spectrum, @splat(squall[1] * squall[1])), 0.12);

        const often = @min(260, 26 * std.math.pow(f32, n.rain, 0.6)) + 9 * near.wet * cover;
        const drips = 9 * near.wet * cover / (often + 1e-6);
        const count: usize = @intFromFloat(often / ticks_per_second + n.unit());
        for (0..count) |_| {
            const drip = n.unit() < drips;
            const heft = std.math.pow(f32, n.unit(), 4) * (0.4 + 0.6 * @min(1, n.rain / 30)) + if (drip) @as(f32, 0.35) else 0;
            const d = n.between(1, 6);
            var ears: mixer.Ears = .at(@sin(tau * n.unit()) * 0.95, (if (drip) @as(f32, 0.03) else 0.015) / d * (0.5 + 4 * heft));
            for (&ears.late) |*l| l.* /= 2;
            const after = n.between(0, 1.0 / @as(f32, ticks_per_second));
            if (n.unit() < wet_ground * 0.6) {
                var s = bubble(3.26 / lerp(0.0006, 0.004, heft), 1);
                s.after = after;
                play(m, now, s, ears);
            } else if (n.unit() < leafy) {
                // A leaf gives a tap and a little of its own low note.
                const hz = n.between(280, 900);
                play(m, now, .{ .length = 0.03, .after = after, .noise = 1, .tone = 0.55, .pitch = @splat(hz), .band = splat_bands[n.random.random().uintLessThan(usize, 3)], .shape = .{ .strike = .{ 0.0003, n.between(160, 420) } } }, ears);
            } else play(m, now, .{ .length = 0.014, .after = after, .noise = 1.2, .band = splat_bands[0], .shape = .{ .strike = .{ 0.0004, n.between(350, 700) } } }, ears);
        }
    }

    /// Thunder of a flash that has just struck at `at`: heard once the sound is here, each part of the channel in its
    /// turn, so a near one cracks and a far one rolls.
    pub fn thunder(n: *Nature, m: *Mixer, at: Vec3) void {
        const last = n.last orelse return;
        const eye = last.eye;
        const start = @max(n.due, m.clock.load(.acquire));
        var p = at;
        // Up from the ground, then mostly across under the cloud (Few 1969): a crooked string of short strokes.
        const heading = tau * n.unit();
        const parts = 44;
        for (0..parts) |i| {
            const k = @as(f32, @floatFromInt(i)) / parts;
            const rise: f32 = if (k < 0.35) 130 else 25;
            p += .{ 150 * k * @cos(heading) + n.between(-90, 90), rise * n.between(0.4, 1.4), 150 * k * @sin(heading) + n.between(-90, 90) };
            const d = math.length(p - eye);
            // The highest note left after so much air: where it has taken 12 dB.
            var top: f32 = 9000;
            while (top > 160 and air.carry(top, d) < 0.25) top *= 0.8;
            const near = smooth(1800, 300, d);
            const length = lerp(n.between(0.7, 2.4), n.between(0.25, 0.9), near);
            const pan = bearing(.{ .position = eye, .right = n.right }, p);
            const s: mixer.Sound = .{
                .length = length,
                .after = d / 340,
                .noise = level * 90 / (d + 120) * n.between(0.25, 1) * lerp(1, 0.45, k),
                .band = .of(24, top, -0.75),
                .shape = .{ .strike = .{ lerp(0.09, 0.004, near), 4.5 / length } },
                .echoes = true,
            };
            m.play(start, s, .at(0.7 * pan + n.between(-0.35, 0.35), 1));
        }
    }

    /// A footstep each stride: the heel, the weight and the push, and whatever lies there giving way under it.
    fn walk(n: *Nature, m: *Mixer, now: Now) void {
        if (now.moved == 0) {
            n.walked = 0.35; // so the first step comes soon after setting off
            return;
        }
        n.walked += now.moved;
        const pace = std.math.clamp((n.speed - 1.55) / 2.85, 0, 1);
        const stride = lerp(0.71, 1.25, pace);
        if (n.walked < stride) return;
        n.walked = @mod(n.walked, stride);
        n.left_foot = !n.left_foot;
        const pan: f32 = if (n.left_foot) -0.16 else 0.16;
        const strength = n.between(0.63, 1.04) * lerp(1, 1.5, pace);
        const p = now.listener.position;
        const maps = &n.around.maps;
        var part = [5]f32{ n.map(maps.grass, p[0], p[2]), n.map(maps.litter, p[0], p[2]), n.map(maps.gravel, p[0], p[2]), n.map(maps.rock, p[0], p[2]), n.map(maps.sand, p[0], p[2]) };
        var sum: f32 = 0;
        for (part) |x| sum += x;
        if (sum > 0) {
            for (&part) |*x| x.* /= sum;
        } else part = .{ 1, 0, 0, 0, 0 };
        const grass, const litter, const gravel, const rock, const sand = part;
        const depth, const soaked = n.wetness(now);
        // Stone answers higher and shorter than soil, sand the waves have packed a little so, loose sand hardly at all.
        const hard = 1 + 1.2 * rock + 0.5 * sand * soaked;
        const thump = strength * (1 - sand * (0.6 - 0.45 * soaked)) * (1 - 0.6 * smooth(0, 0.12, depth));
        for ([_][5]f32{ .{ 0, 0.048, 65, 160, 0.055 }, .{ 0.031, 0.016, 130, 400, 0.07 }, .{ 0.094, 0.013, 235, 830, 0.06 } }) |b| play(m, now, .{
            .length = 0.31,
            .after = 0.085 + b[0],
            .noise = b[1] * thump,
            .band = .of(b[2] * hard, b[3] * hard, -0.38),
            .shape = .{ .strike = .{ 0.006 / hard, hard / b[4] } },
            .echoes = true,
        }, .at(pan, 1));
        if (depth > 0.01) return n.wade(m, now, pan, strength, depth);
        const dry = 1 - 0.7 * rock - sand;
        if (dry > 0.05) for ([_][5]f32{ .{ 0, 0.245, 650, 7100, 0.012 }, .{ 0.138, 0.21, 940, 8200, 0.009 } }) |b| play(m, now, .{
            .length = b[1] * n.between(0.82, 1.24),
            .after = b[0],
            .noise = b[4] * strength * dry,
            .band = .of(b[2], b[3], -0.5),
            .shape = .{ .swell = 2 },
            .echoes = true,
        }, .at(pan, 1));
        if (sand > 0.1) n.tread(m, now, pan, strength * sand, soaked);
        const cracks: usize = @intFromFloat(33 * (grass + gravel) + 58 * litter + 14 * rock);
        for (0..cracks) |i| {
            const after = 0.085 + n.between(-0.027, 0.195);
            const gain = n.between(0.006, 0.036) * (1 - 0.6 * grass) * strength;
            const ears: mixer.Ears = .at(pan + n.between(-0.27, 0.27), 1);
            play(m, now, .{
                .length = n.between(0.004, 0.021),
                .after = after,
                .noise = gain,
                .band = .of(n.between(400, 2100), n.between(4100, 13_000), -0.33),
                .shape = .{ .strike = .{ 0.0003, n.between(230, 550) } },
                .echoes = true,
            }, ears);
            // Every fourth stone rings.
            if (i % 4 == 0 and n.unit() < gravel + 0.5 * rock) play(m, now, .{
                .length = 0.015,
                .after = after,
                .tone = 1.7 * gain,
                .pitch = @splat(n.between(1100, 3900)),
                .shape = .{ .strike = .{ 0.0003, 600 } },
                .echoes = true,
            }, ears);
        }
    }

    /// Metres of water where the walker stands, and how wet the sand there is.
    fn wetness(n: *const Nature, now: Now) struct { f32, f32 } {
        const p = now.listener.position;
        const ground = n.around.ground.height(p[0], p[2]);
        for (n.around.runs) |r| {
            if (std.math.hypot(r.at[0] - p[0], r.at[2] - p[2]) < r.width / 2 and r.at[1] > ground) return .{ r.at[1] - ground, 1 };
        }
        const sea = n.sea orelse return .{ 0, 0 };
        const over = ground - sea.level;
        const now_at = shore.wash(sea, now.seconds, p[0], p[2]);
        return .{ @max(0, now_at.edge - over), 1 - smooth(1.1 * now_at.high, 1.1 * now_at.high + 0.12, over) };
    }

    /// Sand: loose grains sliding over each other as the foot sinks and pushes off, or a firm wet slap that sucks at the
    /// sole as it lifts.
    fn tread(n: *Nature, m: *Mixer, now: Now, pan: f32, strength: f32, soaked: f32) void {
        const dry = strength * (1 - soaked);
        if (dry > 0.05) {
            for ([_][5]f32{ .{ 0.05, 0.21, 500, 4200, 0.011 }, .{ 0.24, 0.26, 800, 6000, 0.010 } }) |b| play(m, now, .{
                .length = b[1] * n.between(0.85, 1.2),
                .after = b[0],
                .noise = b[4] * dry,
                .band = .of(b[2], b[3], -0.7),
                .shape = .{ .swell = 1.5 },
            }, .at(pan, 1));
            for (0..22) |_| play(m, now, .{
                .length = 0.006,
                .after = 0.06 + n.between(0, 0.36),
                .noise = n.between(0.002, 0.010) * dry,
                .band = splat_bands[n.random.random().uintLessThan(usize, splat_bands.len)],
                .shape = .{ .strike = .{ 0.0004, n.between(500, 900) } },
            }, .at(pan + n.between(-0.15, 0.15), 1));
        }
        const wet = strength * soaked;
        if (wet > 0.05) {
            play(m, now, .{ .length = 0.09, .after = 0.085, .noise = 0.040 * wet, .band = .of(260, 2600, -0.5), .shape = .{ .strike = .{ 0.002, n.between(45, 70) } } }, .at(pan, 1));
            play(m, now, .{ .length = 0.13, .after = 0.36, .noise = 0.010 * wet, .band = .of(900, 5200, -0.4), .shape = .{ .swell = 1.5 } }, .at(pan, 1));
            for (0..5) |_| {
                var s = bubble(n.between(700, 2400), n.between(0.004, 0.012) * wet);
                s.after = 0.34 + n.between(0, 0.12);
                play(m, now, s, .at(pan, 1));
            }
        }
    }

    /// A step into water: the slap, the splash thrown up, the bubbles it drags under, and the drops falling back.
    fn wade(n: *Nature, m: *Mixer, now: Now, pan: f32, strength: f32, depth: f32) void {
        const deep = smooth(0, 0.25, depth);
        play(m, now, .{ .length = 0.16, .after = 0.08, .noise = 0.05 * strength, .band = .of(lerp(700, 260, deep), 6000, -0.4), .shape = .{ .strike = .{ 0.003, lerp(45, 24, deep) } }, .echoes = true }, .at(pan, 1));
        play(m, now, .{ .length = n.between(0.3, 0.42), .after = 0.17, .noise = lerp(0.008, 0.02, deep) * strength, .band = .of(600, 7000, -0.4), .shape = .{ .swell = 1.4 }, .echoes = true }, .at(pan, 1));
        for (0..12 + @as(usize, @intFromFloat(20 * deep))) |i| {
            // The first come up from under the foot, the rest are drops.
            const under = i % 3 != 0;
            var s = bubble(if (under) lerp(n.between(700, 2600), n.between(300, 1300), deep) else n.between(1500, 5000), n.between(0.008, if (under) 0.045 else 0.02) * strength);
            s.after = if (under) 0.1 + n.between(0, 0.25) else 0.22 + n.between(0, 0.35);
            play(m, now, s, .at(pan + n.between(-0.3, 0.3), 1));
        }
    }

    const Bird = struct {
        /// Where it sits; null while it looks for a place.
        perch: ?Vec3 = null,
        call: Call = .song,
        /// Its own pitch, and this phrase's.
        voice: f32 = 1,
        turn: f32 = 1,
        note: usize = 0,
        /// The frame of its next note.
        next: u64 = 0,
    };

    fn sing(n: *Nature, m: *Mixer, now: Now, b: *Bird, i: usize) void {
        const l = now.listener;
        if (b.perch) |p| {
            const to = p - l.position;
            if (to[0] * to[0] + to[2] * to[2] > 190 * 190) b.perch = null;
        }
        if (b.perch == null) {
            // One bird looks each tick, a few places at a time.
            if (now.tick() % n.birds.len != i) return;
            const call = n.pickCall(now.hour, null) orelse .song;
            const p = n.seat(l.position, call) orelse return;
            b.* = .{ .perch = p, .call = call, .voice = n.between(0.86, 1.16), .next = now.at + n.seconds(0.5, 9) };
        }
        if (now.at < b.next) return;
        const notes = b.call.notes();
        if (b.note == 0) {
            // Whoever is about at this hour sings; at an hour of silence, and in a downpour, everyone waits.
            if (n.rain > 8) {
                b.next = now.at + n.seconds(3, 8);
                return;
            }
            if (b.call.about(now.hour) < 0.05) b.call = n.pickCall(now.hour, b.call.seat()) orelse {
                b.next = now.at + n.seconds(3, 8);
                return;
            };
            b.turn = b.voice * n.between(0.96, 1.05);
            if (b.call.steady()) b.turn = 1 + 0.4 * (b.turn - 1);
        }
        const note = b.call.notes()[b.note];
        // Now and then a phrase leaves out a note.
        if (b.note == 0 or b.call.steady() or n.unit() > 0.13) {
            var s = b.call.sound(note, b.turn);
            s.length *= n.between(0.9, 1.15);
            s.tone *= n.between(0.7, 1);
            n.send(m, now, s, b.perch.?, 45, s.pitch[0]);
        }
        b.note += 1;
        if (b.note < notes.len) {
            b.next = @max(b.next, now.at -| tick_frames) + @as(u64, @intFromFloat((notes[b.note].at - note.at) * mixer.rate));
            return;
        }
        b.note = 0;
        b.next = now.at + @as(u64, @intFromFloat(n.between(3, 11) / @max(0.3, b.call.about(now.hour)) * mixer.rate));
        // Another of its kind may answer; and it may fly on.
        if (n.unit() < 0.35) for (&n.birds) |*o| {
            if (o != b and o.perch != null and o.call == b.call and o.note == 0) {
                o.next = now.at + n.seconds(0.7, 1.8);
                break;
            }
        };
        if (n.unit() < 0.12) b.perch = null;
    }

    /// One of the calls of this hour, from `seat` if given.
    fn pickCall(n: *Nature, hour: f32, from: ?@import("birds.zig").Seat) ?Call {
        var sum: f32 = 0;
        for (n.around.calls) |c| if (from == null or c.seat() == from) {
            sum += c.about(hour);
        };
        if (sum < 0.05) return null;
        var pick = n.unit() * sum;
        for (n.around.calls) |c| if (from == null or c.seat() == from) {
            pick -= c.about(hour);
            if (pick < 0) return c;
        };
        return null;
    }

    /// A place for such a bird near `eye`, if a few tries find one.
    fn seat(n: *Nature, eye: Vec3, call: Call) ?Vec3 {
        const g = n.around.ground;
        switch (call.seat()) {
            .crown => return n.crown(eye, 15, 170),
            .sky => {
                const x = eye[0] + n.between(-120, 120);
                const z = eye[2] + n.between(-120, 120);
                if (n.map(n.around.maps.grass, x, z) < 0.5) return null;
                return .{ x, g.height(x, z) + n.between(30, 70), z };
            },
            .water, .beach => {
                if (n.around.shore.len == 0 or n.sea == null) return null;
                for (0..12) |_| {
                    const s = &n.around.shore[n.random.random().uintLessThan(usize, n.around.shore.len)];
                    if (std.math.hypot(s.at[0] - eye[0], s.at[1] - eye[2]) > 150) continue;
                    if (call.seat() == .beach) return .{ s.at[0] - s.out[0] * 2, g.height(s.at[0] - s.out[0] * 2, s.at[1] - s.out[1] * 2) + 0.3, s.at[1] - s.out[1] * 2 };
                    const out = n.between(-10, 70);
                    return .{ s.at[0] + s.out[0] * out, n.sea.?.level + n.between(6, 30), s.at[1] + s.out[1] * out };
                }
                return null;
            },
        }
    }

    /// Up in a tree between `from` and `to` metres away, if a few tries find one.
    fn crown(n: *Nature, eye: Vec3, from: f32, to: f32) ?Vec3 {
        const maps = &n.around.maps;
        if (maps.cover.len == 0) return null;
        for (0..10) |_| {
            const a = tau * n.unit();
            const d = lerp(from, to, n.unit());
            const x = eye[0] + d * @cos(a);
            const z = eye[2] + d * @sin(a);
            const i = n.texel(x, z) orelse continue;
            const top = @as(f32, @floatFromInt(maps.crowns[i])) * format.canopy_height_unit;
            if (maps.cover[i] < 110 or top < 4) continue;
            return .{ x, n.around.ground.height(x, z) + 0.8 * top, z };
        }
        return null;
    }

    /// An insect or a frog.
    const Singer = struct { at: ?Vec3 = null, hz: f32 = 0, gap: f32 = 0, next: u64 = 0, left: u8 = 0 };

    /// How far into the night it is, from dusk to dawn.
    fn night(hour: f32) f32 {
        return @max(smooth(18.6, 19.6, hour), 1 - smooth(4, 5, hour));
    }

    /// From dusk to dawn, in the grass nearby.
    fn chirp(n: *Nature, m: *Mixer, now: Now, c: *Singer, i: usize) void {
        const dark = night(now.hour);
        const p = now.listener.position;
        if (c.at) |at| if (math.length(at - p) > 40) {
            c.at = null;
        };
        if (dark == 0 or now.height > 30 or n.rain > 1) return;
        const at = c.at orelse {
            if (now.tick() % 8 != i) return;
            const spot = n.growing(p, 6, 26, n.around.maps.grass) orelse return;
            c.* = .{ .at = spot, .hz = n.between(4200, 4900), .gap = n.between(0.36, 0.6), .next = now.at + n.seconds(0, 2) };
            return;
        };
        if (now.at < c.next) return;
        // Three or four strokes of the wings. It rests now and then.
        n.send(m, now, .{ .length = 0.115, .tone = 0.02 * dark, .pitch = @splat(c.hz), .shape = .{ .swell = 0.7 }, .beat = .{ 31, 0.5 } }, at, 7, c.hz);
        c.next = now.at + @as(u64, @intFromFloat(c.gap * n.between(0.96, 1.04) * mixer.rate)) + if (n.unit() < 0.05) n.seconds(1, 5) else 0;
    }

    /// Cicadas through the hot hours, each song swelling and dying away.
    fn drone(n: *Nature, m: *Mixer, now: Now, c: *Singer, i: usize) void {
        const heat = smooth(10, 12, now.hour) * (1 - smooth(18, 19.5, now.hour));
        if (heat < 0.1 or n.rain > 0.5 or now.at < c.next or now.tick() % 8 != i) return;
        const at = n.crown(now.listener.position, 6, 70) orelse return;
        if (n.map(n.around.maps.conifer, at[0], at[2]) > 0.5) return;
        const length = n.between(5, 12);
        n.send(m, now, .{ .length = length, .noise = 0.014 * heat, .band = .of(n.between(3900, 4700), n.between(6500, 8500), 0), .shape = .{ .swell = 0.35 }, .beat = .{ n.between(80, 150), 0.45 } }, at, 14, 5500);
        c.next = now.at + @as(u64, @intFromFloat(length * n.between(0.7, 1.6) * mixer.rate));
    }

    /// Frogs by still water after dark: runs of croaks, one setting off the next.
    fn croak(n: *Nature, m: *Mixer, now: Now, c: *Singer) void {
        const dark = night(now.hour);
        if (dark < 0.3 or now.at < c.next) return;
        if (c.left == 0) {
            const pools = n.around.pools;
            const pool = pools[n.random.random().uintLessThan(usize, pools.len)];
            c.next = now.at + n.seconds(0.1, 1);
            if (square(pool - now.listener.position) > 90 * 90) return;
            c.* = .{ .at = pool + Vec3{ n.between(-2, 2), 0.1, n.between(-2, 2) }, .hz = n.between(950, 1450), .gap = n.between(0.21, 0.3), .next = now.at + n.seconds(0.5, 6), .left = n.random.random().intRangeAtMost(u8, 5, 16) };
            return;
        }
        // Pulses of a sac filling: some fifty a second.
        n.send(m, now, .{
            .length = 0.62 * c.gap,
            .tone = 0.022 * dark * n.between(0.8, 1),
            .pitch = .{ 0.88 * c.hz, c.hz, 0.97 * c.hz, 0, 0, 0 },
            .pitches = 3,
            .partials = .{ 0.55, 0.12, 0.05, 0, 0, 0 },
            .shape = .{ .swell = 0.8 },
            .beat = .{ 9.0 / c.gap, 0.48 },
            .echoes = true,
        }, c.at.?, 10, c.hz);
        c.left -= 1;
        c.next = now.at + if (c.left > 0) @as(u64, @intFromFloat(c.gap * n.between(0.97, 1.03) * mixer.rate)) else n.seconds(2, 11);
    }

    /// Bees going from flower to flower close by.
    fn buzz(n: *Nature, m: *Mixer, now: Now, c: *Singer, i: usize) void {
        if (now.at < c.next or now.height > 5 or n.rain > 0.2 or now.speed > 10) return;
        if (now.hour < 7 or now.hour > 19) return;
        const l = now.listener;
        if (c.at) |at| if (square(at - l.position) > 9 * 9) {
            c.at = null;
        };
        const flowers = n.around.maps.flowers;
        const from = c.at orelse {
            if (now.tick() % 8 != i) return;
            c.* = .{ .at = n.growing(l.position, 1.5, 6, flowers) orelse return, .hz = if (n.unit() < 0.6) n.between(150, 195) else n.between(215, 250), .next = now.at + n.seconds(0, 5) };
            return;
        };
        const to = n.growing(from, 0.4, 3, flowers) orelse return;
        const length = math.length(to - from) / n.between(0.8, 1.6) + 0.35;
        // Up as it sets off, steady, and down as it lands.
        var s: mixer.Sound = .{ .length = length, .tone = 0.011, .pitches = 6, .partials = .{ 0.75, 0.5, 0.34, 0.24, 0.15, 0.1 }, .shape = .{ .swell = 0.5 }, .beat = .{ n.between(9, 17), 0.12 } };
        for (&s.pitch, [_]f32{ 0.86, 1.03, 1, 0.98, 1.01, 0.88 }) |*hz, x| hz.* = c.hz * x * n.between(0.97, 1.03);
        var ears = l.hear(from, 1);
        ears.end = l.hear(to, 1).gain;
        play(m, now, s, ears);
        c.at = to;
        c.next = now.at + @as(u64, @intFromFloat(length * mixer.rate)) + n.seconds(0.4, 3.5) + if (n.unit() < 0.2) n.seconds(3, 12) else 0;
    }

    /// A place on the ground between `from` and `to` metres away, if `what` grows there.
    fn growing(n: *Nature, p: Vec3, from: f32, to: f32, what: []const u8) ?Vec3 {
        const a = tau * n.unit();
        const d = n.between(from, to);
        const x = p[0] + d * @cos(a);
        const z = p[2] + d * @sin(a);
        if (n.map(what, x, z) < 0.5) return null;
        // Crickets sit in the grass, bees at the flowers on top of it.
        return .{ x, n.around.ground.height(x, z) + if (what.ptr == n.around.maps.flowers.ptr) @as(f32, 0.9) else 0.1, z };
    }

    /// Plays `s` from `at`, at its full level within `near` metres, dulled at `hz` by the air and muffled by hills.
    fn send(n: *const Nature, m: *Mixer, now: Now, s: mixer.Sound, at: Vec3, near: f32, hz: f32) void {
        const l = now.listener;
        var ears = l.hear(at, near);
        const keep = air.carry(hz, math.length(at - l.position)) * air.muffled(air.detour(n.around.ground, at, l.position), hz);
        for (&ears.gain) |*g| g.* *= keep;
        play(m, now, s, ears);
    }

    fn unit(n: *Nature) f32 {
        return n.random.random().float(f32);
    }

    fn between(n: *Nature, a: f32, b: f32) f32 {
        return lerp(a, b, n.unit());
    }

    fn seconds(n: *Nature, a: f32, b: f32) u64 {
        return @intFromFloat(n.between(a, b) * mixer.rate);
    }

    /// Whether something that happens `often` times a second does in this tick.
    fn chance(n: *Nature, often: f32) bool {
        return n.unit() * ticks_per_second < often;
    }

    fn texel(n: *const Nature, x: f32, z: f32) ?usize {
        const maps = &n.around.maps;
        const i = @round((x - n.around.ground.origin) / maps.spacing);
        const k = @round((z - n.around.ground.origin) / maps.spacing);
        const end: f32 = @floatFromInt(maps.side - 1);
        if (!(i >= 0 and k >= 0 and i <= end and k <= end)) return null;
        return @as(usize, @intFromFloat(k)) * maps.side + @as(usize, @intFromFloat(i));
    }

    /// A map at a point, 0 to 1, between its texels as the ground's shader reads it.
    fn map(n: *const Nature, bytes: []const u8, x: f32, z: f32) f32 {
        if (bytes.len == 0) return 0;
        const side = n.around.maps.side;
        const spacing = n.around.maps.spacing;
        const end = @as(f32, @floatFromInt(side - 1)) - 0.001;
        const u = std.math.clamp((x - n.around.ground.origin) / spacing, 0, end);
        const v = std.math.clamp((z - n.around.ground.origin) / spacing, 0, end);
        const i = @as(usize, @intFromFloat(v)) * side + @as(usize, @intFromFloat(u));
        const s = u - @floor(u);
        const t = v - @floor(v);
        const b = bytes[i..];
        const top = lerp(@as(f32, @floatFromInt(b[0])), @as(f32, @floatFromInt(b[1])), s);
        const low = lerp(@as(f32, @floatFromInt(b[side])), @as(f32, @floatFromInt(b[side + 1])), s);
        return lerp(top, low, t) / 255;
    }
};

/// A drop's splat, from soft to sharp.
const splat_bands = blk: {
    @setEvalBranchQuota(100_000);
    break :blk [_]mixer.Band{ .of(500, 4500, -0.4), .of(900, 7000, -0.3), .of(1500, 9000, -0.2), .of(2200, 13_000, -0.1) };
};

/// An air bubble in water that rings at `hz`. By van den Doel (2005): its radius is 3.26 / hz metres, small ones die away
/// faster, and its pitch rises as it nears the surface.
fn bubble(hz: f32, gain: f32) mixer.Sound {
    const r = 3.26 / hz;
    const damping = 0.13 / r + 0.0072 / (r * @sqrt(r));
    const length = @min(5 / damping, 0.2);
    return .{
        .length = length,
        .tone = gain,
        .pitch = .{ hz, hz * (1 + 0.1 * damping * length), 0, 0, 0, 0 },
        .pitches = 2,
        .shape = .{ .strike = .{ 0.0006, damping } },
    };
}

fn play(m: *Mixer, now: anytype, sound: mixer.Sound, ears: mixer.Ears) void {
    var s = sound;
    s.noise *= level;
    s.tone *= level;
    m.play(now.at, s, ears);
}

/// Where `at` lies between the ears, -1 to 1.
fn bearing(l: mixer.Listener, at: Vec3) f32 {
    const to = at - l.position;
    return math.dot(to, l.right) / (math.length(to) + 1);
}

fn square(v: Vec3) f32 {
    return math.dot(v, v);
}

fn ease(x: *f32, to: f32, share: f32) void {
    x.* += (to - x.*) * share;
}

/// The water of a world's streams, a stretch every few metres.
pub fn streams(allocator: std.mem.Allocator, lines: []const format.StreamLine) !std.ArrayList(Run) {
    var out: std.ArrayList(Run) = .empty;
    errdefer out.deinit(allocator);
    const stride = 8;
    for (lines) |line| {
        var k: usize = stride;
        while (k < line.points.len) : (k += stride) {
            const p = line.points[k - stride];
            const q = line.points[k];
            const dx = q.x - p.x;
            const dz = q.z - p.z;
            const length = @sqrt(dx * dx + dz * dz);
            // The forest's streams fall two to four metres in a hundred, and up to eleven.
            const riffle = smooth(0.02, 0.09, (p.level - q.level) / @max(length, 0.1));
            try out.append(allocator, .{ .at = .{ (p.x + q.x) / 2, (p.level + q.level) / 2, (p.z + q.z) / 2 }, .strength = length * @sqrt(q.half_width / 2) * (1.5 + 2.5 * riffle), .riffle = riffle, .width = 2 * q.half_width });
        }
    }
    return out;
}

// Tests ------------------------------------------------------------------------------------------

const testing = std.testing;

/// A flat square kilometre: grass to the west, a wood on gravel to the east, a stream down the middle.
const Plain = struct {
    const side = 256;
    grass: [side * side]u8,
    wood: [side * side]u8,
    crowns: [side * side]u8,
    heights: [side * side]f32,
    stream: [251]Run,
    breeze: f32,
    spare: [4096]u8,
    m: Mixer,
    f: Nature,

    fn init(p: *Plain) !void {
        for (0..side * side) |i| p.grass[i] = if (i % side < side / 2) 255 else 0;
        for (&p.wood, p.grass) |*w, g| w.* = 255 - g;
        @memset(&p.crowns, 40);
        @memset(&p.heights, 0);
        for (&p.stream, 0..) |*r, i| r.* = .{ .at = .{ 0, 0, 4 * @as(f32, @floatFromInt(i)) - 500 }, .strength = 4, .riffle = 0.5 };
        p.breeze = 3;
        p.m.init();
        var fixed: std.heap.FixedBufferAllocator = .init(&p.spare);
        p.f = try .init(fixed.allocator(), &p.m, .{
            .ground = .{ .n = side, .spacing = 4, .origin = -512, .h = &p.heights },
            .maps = .{ .side = side, .spacing = 4, .grass = &p.grass, .gravel = &p.wood, .cover = &p.wood, .crowns = &p.crowns },
            .runs = &p.stream,
        });
    }

    /// Plays `seconds` at `fps` from `from` at `speed` metres a second eastwards, looking north.
    fn run(p: *Plain, out: []f32, fps: usize, from: Vec3, speed: f32, walking: bool) void {
        const frames = mixer.rate / fps;
        p.m.lead = @intCast(frames);
        for (0..out.len / (2 * frames)) |i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(fps));
            const eye = from + Vec3{ speed * t, 0, 0 };
            p.f.update(&p.m, eye, eye + Vec3{ 0, 0, -1 }, .{ .seconds = t, .time_of_day = 7, .weather = .{ .wind_speed = p.breeze } }, walking, 1 / @as(f32, @floatFromInt(fps)));
            p.m.mix(out[2 * frames * i ..][0 .. 2 * frames]);
        }
    }
};

fn loudness(x: []const f32) [2]f32 {
    var e: [2]f32 = .{ 0, 0 };
    for (x, 0..) |v, i| e[i % 2] += v * v;
    return .{ @sqrt(2 * e[0] / @as(f32, @floatFromInt(x.len))), @sqrt(2 * e[1] / @as(f32, @floatFromInt(x.len))) };
}

test "the frame rate changes nothing for a listener who stands still, nor how many steps are walked" {
    const p = try testing.allocator.create(Plain);
    defer testing.allocator.destroy(p);
    var first: [2 * 3 * mixer.rate]f32 = undefined;
    var other: [first.len]f32 = undefined;
    for ([_]usize{ 60, 15, 30, 120 }) |fps| {
        try p.init();
        p.run(&other, fps, .{ -40, 1.7, 0 }, 0, true);
        if (fps == 60) first = other;
        var apart: f32 = 0;
        for (first, other) |a, b| apart = @max(apart, @abs(a - b));
        try testing.expect(apart < 0.01); // each frame rate rounds the wind's clock its own way
        try testing.expectEqual(0, p.f.walked - 0.35);

        try p.init();
        p.run(&other, fps, .{ -300, 1.7, 0 }, 1.5, true);
        // The metres since the last step are what whole strides leave of the way.
        try testing.expectApproxEqAbs(@mod(0.35 + 1.5 * (3 - 1 / @as(f32, @floatFromInt(fps))), 0.71), p.f.walked, 0.01);
        for (other) |x| try testing.expect(std.math.isFinite(x));
        try testing.expectEqual(0, p.m.dropped.raw);
    }
}

test "the stream is on the side it is on and fades with distance; no steps in flight" {
    const p = try testing.allocator.create(Plain);
    defer testing.allocator.destroy(p);
    var out: [3][2 * mixer.rate]f32 = undefined;
    for (&out, [_]f32{ -6, 6, -200 }) |*o, x| {
        try p.init();
        p.breeze = 0;
        p.f.birds = @splat(.{ .perch = .{ x, 5, 0 }, .next = 1 << 60 });
        p.run(o, 60, .{ x, 1.7, 0 }, 0, false);
    }
    const west = loudness(&out[0]);
    const east = loudness(&out[1]);
    try testing.expect(west[1] > 1.3 * west[0] and east[0] > 1.3 * east[1]);
    try testing.expect(west[1] > 2 * loudness(&out[2])[1]);
    try p.init();
    p.run(&out[0], 60, .{ -300, 1.7, 0 }, 3, false);
    try testing.expectEqual(0, p.f.walked);
}

test "a fall to the right, the sea to the left, then rain and thunder: each is heard where and when it should be" {
    const p = try testing.allocator.create(Plain);
    defer testing.allocator.destroy(p);
    var out: [2 * mixer.rate]f32 = undefined;
    const falls = [_]Fall{.{ .foot = .{ 10, 0, 0 }, .height = 8, .flow = 1 }};
    try p.init();
    // Sand that slopes into the sea at x = -20.
    for (&p.heights, 0..) |*h, i| h.* = 0.03 * (4 * @as(f32, @floatFromInt(i % Plain.side)) - 512 + 20);
    const edge = try shore.shores(testing.allocator, p.f.around.ground, 0, 4);
    defer testing.allocator.free(edge);
    p.breeze = 0;
    var fixed: std.heap.FixedBufferAllocator = .init(&p.spare);
    p.f = try .init(fixed.allocator(), &p.m, .{ .ground = p.f.around.ground, .maps = .{ .side = Plain.side, .spacing = 4 }, .falls = &falls, .shore = edge, .calls = &.{} });
    p.run(&out, 60, .{ 0, 2.3, 0 }, 0, true);
    const fall = loudness(&out);
    try testing.expect(fall[1] > 1.5 * fall[0] and fall[0] > 1e-3);

    p.f.around.falls = &.{};
    p.f.sea = .{ .swell = 0.3 };
    p.run(&out, 60, .{ -14, 1.9, 0 }, 0, true);
    p.run(&out, 60, .{ -14, 1.9, 0 }, 0, true);
    const surf = loudness(&out);
    try testing.expect(surf[0] > 1.3 * surf[1] and surf[1] > 1e-3);
    // A walker wades past the edge, and the sand far up is dry.
    var now: Nature.Now = undefined;
    now.seconds = 1;
    for ([_][3]f32{ .{ -25, 0.15, 1 }, .{ 0, 0, 0 } }) |want| {
        now.listener.position = .{ want[0], 2, 0 };
        const depth, const wet = p.f.wetness(now);
        try testing.expect(depth >= want[1] and (depth > 0) == (want[0] < -19) and wet == want[2]);
    }

    p.f.sea = null;
    p.f.rain = 5;
    p.run(&out, 60, .{ 100, 5, 0 }, 0, true);
    const light = loudness(&out);
    p.f.rain = 40;
    p.run(&out, 60, .{ 100, 5, 0 }, 0, true);
    try testing.expect(loudness(&out)[0] > 1.5 * light[0]);

    p.f.rain = 0;
    p.run(&out, 60, .{ 100, 5, 0 }, 0, true);
    p.f.thunder(&p.m, .{ 100 + 340 * 2, 0, 0 });
    p.run(&out, 60, .{ 100, 5, 0 }, 0, true);
    const before = loudness(&out)[0];
    p.run(&out, 60, .{ 100, 5, 0 }, 0, true);
    p.run(&out, 60, .{ 100, 5, 0 }, 0, true);
    try testing.expect(loudness(&out)[0] > 10 * before);
    try testing.expectEqual(0, p.m.dropped.raw);
}
