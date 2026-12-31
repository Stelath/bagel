const std = @import("std");
const audio = @import("audio");
const math = @import("math");
const shore = @import("shore.zig");
const Land = @import("land.zig").Land;
const Run = @import("land.zig").Run;
const Fall = @import("land.zig").Fall;
const air = audio.air;
const Scene = audio.Scene;
const Heard = air.Heard;
const Spectrum = air.Spectrum;
const Vec3 = math.Vec3;
const lerp = std.math.lerp;
const noise = air.noise;
const smooth = air.smooth;
const sway = air.sway;
const bubble = audio.drops.bubble;
const splats = audio.drops.splats;
const ticks_per_second = audio.ticks_per_second;
const tau = std.math.tau;

const look_ticks = 4;

const air_parts = [_]Spectrum{ noise(72, 440, -0.5, 0.013), noise(300, 2350, -0.8, 0.009), noise(1600, 9800, -0.65, 0.006) };
const water_parts = [_]Spectrum{ noise(95, 495, -0.3, 0.011), noise(380, 1730, -0.3, 0.016), noise(1400, 7100, -0.3, 0.010), noise(4900, 17_000, -0.2, 0.006) };
const ear_wind: Spectrum = noise(20, 110, -1, 0.00026);
const blown = noise(4000, 14_000, 0, 0.0012);
const on_rock = noise(800, 14_000, -0.4, 0.125);
const in_pool = noise(330, 5500, -0.5, 0.22);
const thud = noise(50, 420, -0.4, 0.045);
const small_wave = noise(420, 6000, -0.45, 0.7);
const large_wave = noise(70, 1700, -0.5, 0.7);
const plunge = noise(45, 230, -0.3, 0.45);
const rush = noise(700, 7000, -0.5, 0.020);
const hiss = noise(2600, 15_000, -0.25, 0.017);
const rain_leaves = noise(900, 11_000, -0.3, 0.018);
const rain_ground = noise(300, 7000, -0.5, 0.009);
const rain_water = noise(1200, 15_000, 0, 0.010);
const rain_heavy = noise(110, 900, -0.5, 0.010);

pub const Elements = struct {
    land: *const Land,
    detours: []f32,
    near: Near = .{},
    look: Look = .{},
    gust: f32 = 0,

    const Near = struct {
        wood: f32 = 0,
        leaves: [2]f32 = .{ 0, 0 },
        needles: f32 = 0,
        grass: f32 = 0,
        flowers: f32 = 0,
        sand: f32 = 0,
        exposure: f32 = 1,
        water: f32 = 0,
        riffle: f32 = 0,
        wet: f32 = 0,
        streams: Heard = .{},
        falls: Heard = .{},
        surf: Heard = .{},
    };
    const Look = struct {
        streams: Heard = .{},
        falls: Heard = .{},
        surf: Heard = .{},
        water: f32 = 0,
        riffle: f32 = 0,
        run_weight: f32 = 0,
        fall_weight: f32 = 0,
        break_weight: f32 = 0,
        break_at: Vec3 = @splat(0),
    };

    pub fn init(allocator: std.mem.Allocator, land: *const Land) !Elements {
        const detours = try allocator.alloc(f32, land.runs.len + land.falls.len + land.shore.len);
        @memset(detours, 0);
        return .{ .land = land, .detours = detours };
    }

    pub fn beds(n: *Elements, s: *Scene, heard: *Heard) void {
        const now = &s.now;
        const near = &n.near;
        const share: f32 = if (now.at == 0) 1 else 0.1;
        n.feel(s, share);
        if (now.at == 0 or now.tick() % look_ticks == 0) n.survey(s);
        ease(&near.water, n.look.water, share);
        ease(&near.riffle, n.look.riffle, share);
        near.streams.ease(n.look.streams, share);
        near.falls.ease(n.look.falls, share);
        near.surf.ease(n.look.surf, @min(1, 3 * share));

        n.gust = n.wind(s, heard);
        n.water(s, heard);
        if (now.rain > 0 or near.wet > 0.01) n.shower(s, heard);
    }

    pub fn sounds(n: *Elements, s: *Scene) void {
        n.leaves(s);
        n.splashes(s);
        if (n.look.fall_weight > 1e-4) n.drops(s);
        if (n.look.break_weight > 0) n.spill(s);
    }

    fn feel(n: *Elements, s: *const Scene, share: f32) void {
        const now = &s.now;
        const land = n.land;
        const p = now.listener.position;
        const near = &n.near;
        const low = std.math.clamp((45 - now.height) / 30, 0, 1);
        var leaf: [2]f32 = .{ 0, 0 };
        var needles: f32 = 0;
        var around: f32 = 0;
        for (0..8) |i| {
            const a = tau / 8.0 * @as(f32, @floatFromInt(i));
            const dir: Vec3 = .{ @cos(a), 0, @sin(a) };
            const c = 0.6 * land.grid.at(land.cover, p[0] + 12 * dir[0], p[2] + 12 * dir[2]) + 0.4 * land.grid.at(land.cover, p[0] + 32 * dir[0], p[2] + 32 * dir[2]);
            needles += c * land.grid.at(land.conifer, p[0] + 12 * dir[0], p[2] + 12 * dir[2]);
            const side = math.dot(dir, now.listener.right);
            leaf[0] += c * (1 - side) / 8;
            leaf[1] += c * (1 + side) / 8;
            around += s.ground.height(p[0] + 90 * dir[0], p[2] + 90 * dir[2]) / 8;
        }
        const over = land.grid.at(land.cover, p[0], p[2]);
        ease(&near.wood, low * smooth(0.1, 0.65, 0.5 * over + 0.25 * (leaf[0] + leaf[1])), share);
        for (&near.leaves, leaf) |*o, l| ease(o, low * @min(1, 1.3 * l), share);
        ease(&near.needles, needles / @max(4 * (leaf[0] + leaf[1]), 1e-3), share);
        ease(&near.grass, low * land.grid.at(land.grass, p[0], p[2]), share);
        ease(&near.flowers, low * land.grid.at(land.flowers, p[0], p[2]), share);
        ease(&near.sand, low * land.grid.at(land.sand, p[0], p[2]), share);
        ease(&near.exposure, std.math.clamp(1 + (p[1] - around) / 70, 0.7, 1.35), share);
    }

    fn survey(n: *Elements, s: *Scene) void {
        const now = &s.now;
        const p = now.listener.position;
        var l: Look = .{};
        var riffle: f32 = 0;
        for (n.land.runs, 0..) |r, i| {
            const w = weigh(r, p);
            if (w == 0) continue;
            l.run_weight += w;
            riffle += w * r.riffle;
            var power: Spectrum = @splat(0);
            for (water_parts, [_]f32{ 1.1 - 0.4 * r.riffle, 0.85 + 0.55 * r.riffle, 0.6 + 0.95 * r.riffle, 0.4 + 0.9 * r.riffle }) |part, x| power += part * @as(Spectrum, @splat(2 * w * x * x));
            l.streams.add(power * n.path(s, i, r.at), now.listener.bearing(r.at));
        }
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

        for (n.land.falls, n.land.runs.len..) |f, i| {
            const w = strike(f) / (square(f.foot - p) + 4);
            if (w < 1e-6) continue;
            const heavy = f.flow / (f.flow + 8) * f.height / (f.height + 6);
            const power = on_rock * @as(Spectrum, @splat(1 - 0.7 * f.pool)) + in_pool * @as(Spectrum, @splat(f.pool)) + thud * @as(Spectrum, @splat(4 * heavy));
            l.falls.add(power * @as(Spectrum, @splat(w)) * n.path(s, i, f.foot), now.listener.bearing(f.foot));
            if (w > 1e-3) l.fall_weight += w;
        }

        if (n.land.sea) |sea| for (n.land.shore, n.land.runs.len + n.land.falls.len..) |*c, i| {
            const at: Vec3 = .{ c.at[0], sea.level + 0.1, c.at[1] };
            const away = square(at - p);
            const heard_to = 350.0 * 350.0;
            if (away > heard_to) continue;
            const fade = 1 - away / heard_to;
            const way = n.path(s, i, at);
            var b: [4]shore.Breaker = undefined;
            for (b[0..shore.breakers(c, sea, now.seconds, &b)]) |x| {
                const crest = at + Vec3{ c.out[0] * x.out, 0, c.out[1] * x.out };
                const w = x.loss * x.height * x.height * c.length * fade / (square(crest - p) + 6);
                const high: Spectrum = @splat(smooth(0.1, 0.8, x.height));
                const power = (small_wave + (large_wave - small_wave) * high) * @as(Spectrum, @splat(0.25 + 3 * x.fall)) + plunge * @as(Spectrum, @splat(x.fall));
                l.surf.add(power * @as(Spectrum, @splat(w)) * way, now.listener.bearing(crest));
                if (away < 40 * 40) {
                    l.break_weight += w;
                    if (s.unit() * l.break_weight < w) l.break_at = crest;
                }
            }
            if (away < 80 * 80) {
                const x = shore.wash(sea, now.seconds, c.at[0], c.at[1]);
                const w = x.high * x.high * 100 * c.length * fade / (away + 4);
                const back = x.back * (0.25 + 0.75 * n.land.grid.at(n.land.sand, c.at[0], c.at[1]));
                l.surf.add((rush * @as(Spectrum, @splat(x.up * x.up)) + hiss * @as(Spectrum, @splat(back * back))) * @as(Spectrum, @splat(w)) * way, now.listener.bearing(at));
            }
        };
        n.look = l;
    }

    fn path(n: *Elements, s: *const Scene, i: usize, from: Vec3) Spectrum {
        const now = &s.now;
        const to = now.listener.position;
        const turns = 16;
        if (now.at == 0 or i % turns == now.tick() / look_ticks % turns) n.detours[i] = air.detour(s.ground, from + Vec3{ 0, 0.3, 0 }, to);
        const reach = air.reach(math.length(from - to));
        return if (n.detours[i] == 0) reach else reach * air.behind(n.detours[i]);
    }

    fn weigh(r: Run, p: Vec3) f32 {
        const reach = 130;
        const to = r.at - p;
        const d2 = to[0] * to[0] + to[2] * to[2];
        if (d2 > reach * reach) return 0;
        return r.strength / (d2 + to[1] * to[1] + 3) * (1 - d2 / (reach * reach));
    }

    fn strike(f: Fall) f32 {
        return f.flow * f.height / (1 + f.height / 12);
    }

    fn wind(n: *Elements, s: *const Scene, heard: *Heard) f32 {
        const now = &s.now;
        const near = n.near;
        const pull = 4.62 * now.wind_speed / (now.wind_speed + 9.4);
        const t = @as(f64, @floatFromInt(now.at)) / audio.rate;
        const p = now.listener.position;
        const eddy = air.field((p[0] - now.scroll[0] * 0.5) / 8, (p[2] - now.scroll[1] * 0.5) / 8, 160, 3);
        const blow = (0.26 + 0.50 * air.field((p[0] - now.scroll[0]) / 40, (p[2] - now.scroll[1]) / 40, 64, 3) + 0.19 * eddy) / 0.6;
        const flurry = 0.91 + 0.32 * sway(t * 0.48, 1) + 0.16 * sway(t * 1.6, 2) + 0.16 * @sin(@as(f32, @floatCast(@mod(t * 1.41, tau))));
        const gust = 0.65 * pull * near.exposure * (1 - 0.33 * near.wood - 0.4 * @min(near.water, 1)) * @max(0.05, (0.3 + 0.7 * blow) * flurry);
        const tone: Spectrum = @splat(@log2(@max(200 * now.wind_speed * (0.4 + 0.6 * blow), 60) / 1000) + 4);
        const off = (std.simd.iota(f32, air.octaves) - tone) * @as(Spectrum, @splat(0.9));
        const sigh = @exp(-off * off) * @as(Spectrum, @splat(0.45 * 0.011 * 0.011));
        const open = now.wind_speed * near.exposure * (1 - 0.65 * near.wood) * (0.3 + 0.7 * blow);

        for (0..2) |ear| {
            const k: u32 = @intCast(ear * 8);
            const needles = near.leaves[ear] * near.needles;
            const broad = near.leaves[ear] - needles;
            const leaf = 0.4 - 0.25 * @max(near.sand, near.flowers) + 0.6 * near.grass * (1 - near.leaves[ear]) * (1 - 0.6 * near.flowers) + 1.2 * broad;
            const rustle = 1 + 0.33 * sway(t * 3, 4 + k) + 0.13 * sway(t * 13, 5 + k);
            var power: Spectrum = @splat(0);
            for (air_parts, [_]f32{ 1, 1 + 0.24 * sway(t * 2, 3 + k), leaf * rustle }) |part, x| power += part * @as(Spectrum, @splat(gust * gust * x * x));
            power += sigh * @as(Spectrum, @splat(gust * gust * needles * needles * (1 + 0.3 * sway(t * 1.3, 9 + k))));
            power += blown * @as(Spectrum, @splat(near.sand * std.math.pow(f32, @max(0, now.wind_speed * blow - 5), 2)));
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

    fn water(n: *Elements, s: *const Scene, heard: *Heard) void {
        const near = &n.near;
        const now = &s.now;
        const t = @as(f64, @floatFromInt(now.at)) / audio.rate;
        var flow: [2]Spectrum = undefined;
        var fall: [2]Spectrum = undefined;
        for (&flow, &fall, 0..) |*a, *b, ear| {
            const k: u32 = @intCast(ear * 8);
            a.* = @splat(1 + 0.22 * sway(t * 0.8, 9 + k) + 0.25 * sway(t * 3.8, 6 + k) + 0.15 * sway(t * 13, 7 + k));
            var x: [air.octaves]f32 = undefined;
            for (&x, 0..) |*o, i| o.* = 1 + 0.16 * sway(t * (1.5 + 1.6 * @as(f64, @floatFromInt(i))), 40 + @as(u32, @intCast(i)) + 10 * k);
            b.* = x;
        }
        if (n.look.run_weight > 0 or near.water > 1e-4) heard.plus(near.streams, flow[0], flow[1]);
        if (n.land.falls.len > 0) heard.plus(near.falls, fall[0], fall[1]);
        if (n.land.sea != null) heard.plus(near.surf, fall[1], fall[0]);
    }

    fn leaves(n: *Elements, s: *Scene) void {
        const near = n.near;
        const gust = n.gust;
        const low = near.grass + near.flowers;
        const leafy = (near.leaves[0] + near.leaves[1]) * (1 - near.needles);
        if (!s.chance(9.3 * @min(1, 0.6 * low + leafy) * @min(gust, 1.5))) return;
        const right = s.unit() * (leafy + low) < near.leaves[1] * (1 - near.needles) + 0.5 * low;
        const pan = std.math.sqrt(s.unit()) * @as(f32, if (right) 1 else -1);
        const length = s.between(0.09, 0.9);
        s.play(.{
            .length = length,
            .noise = s.between(0.001, 0.007) * gust,
            .band = .of(s.between(900, 3300), s.between(5200, 10_300), -0.5),
            .shape = .{ .swell = 2 },
            .beat = .{ s.between(5, 21) / length, 0.23 },
        }, .at(pan, 1));
    }

    fn splashes(n: *Elements, s: *Scene) void {
        const total = n.look.run_weight;
        if (total < 1e-4 or !s.chance(14.3 * @min(1, @sqrt(total)) * (0.7 + 0.9 * n.near.riffle))) return;
        const now = &s.now;
        const p = now.listener.position;
        var pick = s.unit() * total;
        const i = for (n.land.runs, 0..) |r, i| {
            pick -= weigh(r, p);
            if (pick < 0) break i;
        } else return;
        const at = n.land.runs[i].at;
        const pan = now.listener.bearing(at);
        const loud = n.near.water * air.muffled(n.detours[i], 1000);
        for (0..s.random().intRangeAtMost(usize, 4, 27)) |_| {
            const small = s.unit() < 0.33;
            const hz = if (small) s.between(1900, 7000) else s.between(360, 1900);
            const length = if (small) s.between(0.008, 0.02) else s.between(0.012, 0.066);
            const gain = if (small) 0.012 + 0.13 * std.math.pow(f32, s.unit(), 4) else s.between(0.010, 0.044);
            s.play(.{
                .length = length,
                .after = s.between(0, 0.26),
                .tone = gain,
                .noise = 0.24 * gain,
                .band = .of(700, 6800, 0),
                .pitch = .{ hz, hz * (1 + 2 * s.between(1.1, 6.8) * length), 0, 0, 0, 0 },
                .pitches = 2,
                .shape = .{ .strike = .{ 0.0007, if (small) s.between(200, 500) else s.between(70, 180) } },
            }, .at(pan + s.between(-0.1, 0.1), loud));
        }
    }

    fn drops(n: *Elements, s: *Scene) void {
        const now = &s.now;
        const total = n.look.fall_weight;
        const p = now.listener.position;
        const often = @min(420, 260 * @sqrt(total));
        const count: usize = @intFromFloat(often / ticks_per_second + s.unit());
        for (0..count) |_| {
            var pick = s.unit() * total;
            const i = for (n.land.falls, 0..) |f, i| {
                const w = strike(f) / (square(f.foot - p) + 4);
                if (w > 1e-3) pick -= w;
                if (pick < 0) break i;
            } else return;
            const f = n.land.falls[i];
            const at = f.foot + Vec3{ s.between(-0.6, 0.6), 0, s.between(-0.6, 0.6) };
            var ears = now.listener.hear(at, 1);
            const d = math.length(at - p);
            for (&ears.gain) |*g| g.* *= air.carry(3000, d) * air.muffled(n.detours[n.land.runs.len + i], 2000);
            const after = s.between(0, 1.0 / @as(f32, ticks_per_second));
            const heft = std.math.pow(f32, s.unit(), 3);
            if (s.unit() < 0.35 + 0.5 * f.pool) {
                var x = bubble(3.26 / lerp(0.0007, 0.0065, heft), lerp(0.05, 0.42, heft) * s.between(0.4, 1));
                x.after = after;
                s.play(x, ears);
            } else s.play(.{
                .length = 0.016,
                .after = after,
                .noise = lerp(0.12, 0.6, heft),
                .band = splats[s.random().uintLessThan(usize, splats.len)],
                .shape = .{ .strike = .{ 0.0002, s.between(300, 800) } },
            }, ears);
        }
        if (s.chance(2.2 * @min(1, 6 * @sqrt(total)))) {
            const f = n.land.falls[s.random().uintLessThan(usize, n.land.falls.len)];
            var x = bubble(s.between(750, 2600), s.between(0.10, 0.28));
            x.echoes = true;
            const at = f.foot + Vec3{ s.between(-2, 2), 0, s.between(-2, 2) };
            if (square(at - p) < 30 * 30) s.send(x, at, 1.5, 1500);
        }
    }

    fn spill(n: *Elements, s: *Scene) void {
        const w = n.look.break_weight;
        if (!s.chance(16 * @min(1, 600 * w))) return;
        const at = n.look.break_at;
        const loud = @min(1, 55 * @sqrt(w)) * s.between(0.4, 1);
        const pan = s.now.listener.bearing(at);
        for (0..s.random().intRangeAtMost(usize, 3, 11)) |_| {
            const heft = s.unit() * s.unit();
            var x = bubble(3.26 / lerp(0.0011, 0.0075, heft), lerp(0.004, 0.020, heft));
            x.after = s.between(0, 0.22);
            s.play(x, .at(pan + s.between(-0.18, 0.18), loud));
        }
    }

    fn shower(n: *Elements, s: *Scene, heard: *Heard) void {
        const now = &s.now;
        const near = &n.near;
        const t = @as(f64, @floatFromInt(now.at)) / audio.rate;
        ease(&near.wet, @min(1, now.rain / 2), if (now.rain > 0) 1.0 / (20.0 * ticks_per_second) else 1.0 / (90.0 * ticks_per_second));
        const p = now.listener.position;
        const cover = n.land.grid.at(n.land.cover, p[0], p[2]);
        const leafy = @min(1, 0.5 * (near.leaves[0] + near.leaves[1]) + 0.6 * cover + 0.35 * (near.grass + near.flowers));
        const wet_ground = @min(1, near.water + if (n.look.break_weight > 0) @as(f32, 0.7) else 0);
        const power = @as(Spectrum, @splat(now.rain / 10)) * (rain_leaves * @as(Spectrum, @splat(leafy)) + rain_ground * @as(Spectrum, @splat(1 - 0.7 * leafy)) + rain_water * @as(Spectrum, @splat(wet_ground)) + rain_heavy * @as(Spectrum, @splat(@min(1, now.rain / 40))));
        const squall = [2]f32{ 1 + 0.18 * sway(t * 0.23, 30) + 0.08 * sway(t * 2.1, 31), 1 + 0.18 * sway(t * 0.23, 30) + 0.08 * sway(t * 2.1, 32) };
        heard.around(power * @as(Spectrum, @splat(squall[0] * squall[0])), power * @as(Spectrum, @splat(squall[1] * squall[1])), 0.12);

        const often = @min(260, 26 * std.math.pow(f32, now.rain, 0.6)) + 9 * near.wet * cover;
        const drips = 9 * near.wet * cover / (often + 1e-6);
        const count: usize = @intFromFloat(often / ticks_per_second + s.unit());
        for (0..count) |_| {
            const drip = s.unit() < drips;
            const heft = std.math.pow(f32, s.unit(), 4) * (0.4 + 0.6 * @min(1, now.rain / 30)) + if (drip) @as(f32, 0.35) else 0;
            const d = s.between(1, 6);
            var ears: audio.Ears = .at(@sin(tau * s.unit()) * 0.95, (if (drip) @as(f32, 0.03) else 0.015) / d * (0.5 + 4 * heft));
            for (&ears.late) |*l| l.* /= 2;
            const after = s.between(0, 1.0 / @as(f32, ticks_per_second));
            if (s.unit() < wet_ground * 0.6) {
                var x = bubble(3.26 / lerp(0.0006, 0.004, heft), 1);
                x.after = after;
                s.play(x, ears);
            } else if (s.unit() < leafy) {
                const hz = s.between(280, 900);
                s.play(.{ .length = 0.03, .after = after, .noise = 1, .tone = 0.55, .pitch = @splat(hz), .band = splats[s.random().uintLessThan(usize, 3)], .shape = .{ .strike = .{ 0.0003, s.between(160, 420) } } }, ears);
            } else s.play(.{ .length = 0.014, .after = after, .noise = 1.2, .band = splats[0], .shape = .{ .strike = .{ 0.0004, s.between(350, 700) } } }, ears);
        }
    }
};

pub fn thunder(s: *Scene, at: Vec3) void {
    const last = s.last orelse return;
    const eye = last.eye;
    const start = @max(s.due, s.mixer.clock.load(.acquire));
    var p = at;
    const heading = tau * s.unit();
    const parts = 44;
    for (0..parts) |i| {
        const k = @as(f32, @floatFromInt(i)) / parts;
        const rise: f32 = if (k < 0.35) 130 else 25;
        p += .{ 150 * k * @cos(heading) + s.between(-90, 90), rise * s.between(0.4, 1.4), 150 * k * @sin(heading) + s.between(-90, 90) };
        const d = math.length(p - eye);
        var top: f32 = 9000;
        while (top > 160 and air.carry(top, d) < 0.25) top *= 0.8;
        const near = smooth(1800, 300, d);
        const length = lerp(s.between(0.7, 2.4), s.between(0.25, 0.9), near);
        const pan = (audio.Listener{ .position = eye, .right = s.now.listener.right }).bearing(p);
        const x: audio.Sound = .{
            .length = length,
            .after = d / 340,
            .noise = audio.level * 90 / (d + 120) * s.between(0.25, 1) * lerp(1, 0.45, k),
            .band = .of(24, top, -0.75),
            .shape = .{ .strike = .{ lerp(0.09, 0.004, near), 4.5 / length } },
            .echoes = true,
        };
        s.mixer.play(start, x, .at(0.7 * pan + s.between(-0.35, 0.35), 1));
    }
}

fn square(v: Vec3) f32 {
    return math.dot(v, v);
}

fn ease(x: *f32, to: f32, share: f32) void {
    x.* += (to - x.*) * share;
}

