//! What the forest sounds like: wind and leaves, water, footsteps and brushing, birds and crickets, all made as it runs.
//!
//! Everything is decided on ticks of the mixer's own clock, a hundred a second, from the world and where the listener
//! stands in it, so the frame rate changes nothing but how finely a movement is followed. The recipes and their levels
//! are those of the listening study docs/audio.md describes.
const std = @import("std");
const bagel = @import("bagel");
const audio = bagel.audio;
const Vec3 = bagel.math.Vec3;
const Mixer = audio.Mixer;
const lerp = std.math.lerp;
const tau = std.math.tau;

/// Frames a tick lasts.
const tick_frames = audio.ramp;
const ticks_per_second = audio.rate / tick_frames;
/// The study's own scale, 3 dB down to leave room for peaks.
const level = 5.547 * 0.7;
/// The wind the study was made for, in m/s.
const study_wind = 2.6;

/// The forest's beds, in pairs that share a band and not their noise, one for each ear or edge of what they stand for.
const air = [_]Bed{ .{ 72, 440, -0.5, 0.013 }, .{ 300, 2350, -0.8, 0.009 }, .{ 1600, 9800, -0.65, 0.006 } };
const water = [_]Bed{ .{ 95, 495, -0.3, 0.011 }, .{ 380, 1730, -0.3, 0.016 }, .{ 1400, 7100, -0.3, 0.010 }, .{ 4900, 12900, -0.3, 0.004 } };
/// Lowest and highest frequency, tilt and level.
const Bed = struct { f32, f32, f32, f32 };

/// A stretch of running water.
const Run = struct {
    at: Vec3,
    /// How much it gives off, 1 for a metre of the main stream on an even bed.
    strength: f32,
    /// 0 for smooth water to 1 for a riffle.
    riffle: f32,
};

/// The brook in the gravel gully under the flowering bank (`gully` in tools/world/overlook.zig), too small for the
/// world's stream lines: x and z, downstream.
const brook = blk: {
    const heading = 290;
    const polar = [_][2]f32{ .{ 306, 15 }, .{ 285, 16 }, .{ 265, 17 }, .{ 248, 19 }, .{ 232, 24 }, .{ 222, 33 }, .{ 217, 47 }, .{ 214, 70 }, .{ 212, 104 } };
    var out: [polar.len][2]f32 = undefined;
    for (polar, &out) |p, *o| {
        const a = (p[0] + heading) * std.math.rad_per_deg;
        o.* = .{ 2600 + p[1] * @sin(a), -2700 - p[1] * @cos(a) };
    }
    break :blk out;
};

/// The ground's maps, one byte every few metres.
const Maps = struct {
    grass: []const u8,
    litter: []const u8,
    gravel: []const u8,
    rock: []const u8,
    shrubs: []const u8,
    /// How much of the sky the crowns hide, and their height in `canopy_height_unit`s.
    cover: []const u8,
    crowns: []const u8,
};

pub const Forest = struct {
    ground: bagel.world_format.Ground,
    maps: Maps,
    side: usize,
    spacing: f32,
    runs: []const Run,

    random: std.Random.DefaultPrng = .init(7419),
    /// The frame the next tick is due.
    due: u64 = 0,
    /// Where the last tick was heard from, and the clock of the wind then; null before the first.
    last: ?struct { eye: Vec3, scroll: [2]f64 } = null,
    /// Metres a second, smoothed, and metres walked since the last footstep.
    speed: f32 = 0,
    walked: f32 = 0,
    left_foot: bool = false,
    // Smoothed, so that a jump across the world fades.
    near: Near = .{},
    birds: [6]Bird = @splat(.{}),
    crickets: [4]Cricket = @splat(.{}),

    const Near = struct {
        /// Leaves around, 0 to 1, in all and on each side.
        wood: f32 = 0,
        leaves: [2]f32 = .{ 0, 0 },
        grass: f32 = 0,
        /// How open to the wind the ground lies, 1 for level ground.
        exposure: f32 = 1,
        /// The water's loudness, where the middle of it lies between the ears, how far it spreads, how broken it is.
        water: f32 = 0,
        pan: f32 = 0,
        spread: f32 = 0,
        riffle: f32 = 0,
    };

    /// The world as a tick finds it.
    const Now = struct {
        at: u64,
        listener: audio.Listener,
        /// Metres above the ground, and moved since the last tick.
        height: f32,
        moved: f32,
        walking: bool,
        hour: f32,
        wind: f32,
        /// How far the plants' gusts have blown, in metres.
        scroll: [2]f64,
    };

    /// Posts the ticks up to `m.lead` ahead of its clock, following the camera from where the last call left it.
    pub fn update(f: *Forest, m: *Mixer, position: Vec3, target: Vec3, sky: bagel.Environment, walking: bool, dt: f32) void {
        const clock = m.clock.load(.acquire);
        // After a stall, on from now: no burst of what was missed.
        f.due = @max(f.due, clock);
        const count = (clock + m.lead + tick_frames - 1 -| f.due) / tick_frames;
        if (count == 0) return; // `last` stays, so the movement counts on the next one
        const w = sky.weather;
        const along = @as(f64, w.wind_speed) * sky.seconds;
        const scroll = [2]f64{ along * @cos(@as(f64, w.wind_direction)), along * @sin(@as(f64, w.wind_direction)) };
        const cut = if (f.last) |l| bagel.math.length(position - l.eye) > if (walking) 2 else @max(12, 400 * dt) else true;
        if (cut) {
            f.speed = 0;
            f.walked = 0;
        }
        const from = if (cut) @TypeOf(f.last.?){ .eye = position, .scroll = scroll } else f.last.?;
        const forward = target - position;
        const right = bagel.math.normalize(.{ -forward[2], 0, forward[0] });
        for (0..count) |i| {
            const t = @as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(count));
            const eye = from.eye + (position - from.eye) * @as(Vec3, @splat(t));
            f.tick(m, .{
                .at = f.due,
                .listener = .{ .position = eye, .right = right },
                .height = eye[1] - f.ground.height(eye[0], eye[2]),
                .moved = bagel.math.length(position - from.eye) / @as(f32, @floatFromInt(count)),
                .walking = walking,
                .hour = sky.time_of_day,
                .wind = 4.62 * w.wind_speed / (w.wind_speed + 9.4), // 1 at `study_wind`, levelling off in a storm
                .scroll = .{ lerp(from.scroll[0], scroll[0], t), lerp(from.scroll[1], scroll[1], t) },
            });
            f.due += tick_frames;
        }
        f.last = .{ .eye = position, .scroll = scroll };
    }

    fn tick(f: *Forest, m: *Mixer, now: Now) void {
        const n = &f.near;
        f.speed += 0.1 * (now.moved * ticks_per_second - f.speed);
        const total = f.listen(now, if (now.at == 0) 1 else 0.1);
        const gust = f.wind(m, now);
        f.leaves(m, now, gust);
        f.splashes(m, now, total);
        if (now.walking) f.walk(m, now);
        // The plants brushed past, on foot or flying through them.
        if (now.height < 2.6 and f.speed > 0.2) {
            const p = now.listener.position;
            const shrubs = f.map(f.maps.shrubs, p[0], p[2]);
            const pace = f.speed / 1.55;
            if (f.chance(@min(pace, 3) * (7 * n.grass + 11 * shrubs))) f.play(m, now, .{
                .length = f.between(0.2, 0.38),
                .noise = @sqrt(@min(pace, 3)) * lerp(0.003, 0.006, shrubs / (shrubs + n.grass + 0.01)) * f.between(0.6, 1.2),
                .band = .of(f.between(700, 1100), f.between(7000, 10_000), -0.4),
                .shape = .{ .swell = 2 },
                .echoes = true,
            }, .at(f.between(-0.8, 0.8), 1));
        }
        for (&f.birds, 0..) |*b, i| f.sing(m, now, b, i);
        for (&f.crickets, 0..) |*c, i| f.chirp(m, now, c, i);
    }

    /// Takes in what lies around, `share` of the way from what was there before. Returns the weight of all water heard.
    fn listen(f: *Forest, now: Now, share: f32) f32 {
        const p = now.listener.position;
        const n = &f.near;
        // From forty metres up the ground no longer rustles.
        const low = std.math.clamp((45 - now.height) / 30, 0, 1);
        var leaf: [2]f32 = .{ 0, 0 };
        var around: f32 = 0;
        for (0..8) |i| {
            const a = tau / 8.0 * @as(f32, @floatFromInt(i));
            const dir: Vec3 = .{ @cos(a), 0, @sin(a) };
            const c = 0.6 * f.map(f.maps.cover, p[0] + 12 * dir[0], p[2] + 12 * dir[2]) + 0.4 * f.map(f.maps.cover, p[0] + 32 * dir[0], p[2] + 32 * dir[2]);
            const side = bagel.math.dot(dir, now.listener.right);
            leaf[0] += c * (1 - side) / 8;
            leaf[1] += c * (1 + side) / 8;
            around += f.ground.height(p[0] + 90 * dir[0], p[2] + 90 * dir[2]) / 8;
        }
        const over = f.map(f.maps.cover, p[0], p[2]);
        ease(&n.wood, low * smooth(0.1, 0.65, 0.5 * over + 0.25 * (leaf[0] + leaf[1])), share);
        for (&n.leaves, leaf) |*o, l| ease(o, low * @min(1, 1.3 * l), share);
        ease(&n.grass, low * f.map(f.maps.grass, p[0], p[2]), share);
        ease(&n.exposure, std.math.clamp(1 + (p[1] - around) / 70, 0.7, 1.35), share);

        // Every stretch adds its power, so a bend, a fork or a denser line is no louder than its water. A metre of the
        // stream weighs as the square of its distance; standing on its bank comes to about 1.
        var sum: f32 = 0;
        var pan: f32 = 0;
        var pan2: f32 = 0;
        var riffle: f32 = 0;
        for (f.runs) |r| {
            const x = f.weigh(r, p);
            if (x == 0) continue;
            const side = bagel.math.dot(r.at - p, now.listener.right) / (bagel.math.length(r.at - p) + 1);
            sum += x;
            pan += x * side;
            pan2 += x * side * side;
            riffle += x * r.riffle;
        }
        ease(&n.water, @min(1.2, @sqrt(sum)), share);
        if (sum > 0) {
            const mean = pan / sum;
            ease(&n.pan, mean, share);
            ease(&n.spread, @sqrt(@max(0, pan2 / sum - mean * mean)) + 0.12, share);
            ease(&n.riffle, riffle / sum, share);
        }
        return sum;
    }

    fn weigh(_: *const Forest, r: Run, p: Vec3) f32 {
        const reach = 130;
        const dx = r.at[0] - p[0];
        const dz = r.at[2] - p[2];
        const d2 = dx * dx + dz * dz;
        if (d2 > reach * reach) return 0;
        const dy = r.at[1] - p[1];
        // Dies out before the reach, so that stretches come and go unheard.
        return r.strength / (d2 + dy * dy + 3) * (1 - d2 / (reach * reach));
    }

    /// The moving air, by the plants' own gusts, and the beds of the water. Returns the wind's strength at the listener.
    fn wind(f: *Forest, m: *Mixer, now: Now) f32 {
        const n = f.near;
        const t = @as(f64, @floatFromInt(now.at)) / audio.rate;
        const p = now.listener.position;
        // `windAt` of shaders/shared.slang: the same field, passing over the same place. 0.6 is its mean here.
        const eddy = field((p[0] - now.scroll[0] * 0.5) / 8, (p[2] - now.scroll[1] * 0.5) / 8, 160);
        const blow = (0.26 + 0.50 * field((p[0] - now.scroll[0]) / 40, (p[2] - now.scroll[1]) / 40, 64) + 0.19 * eddy) / 0.6;
        const flurry = 0.91 + 0.32 * sway(t * 0.48, 1) + 0.16 * sway(t * 1.6, 2) + 0.16 * @sin(@as(f32, @floatCast(@mod(t * 1.41, tau))));
        const gust = 0.65 * now.wind * n.exposure * (1 - 0.33 * n.wood - 0.4 * @min(n.water, 1)) * @max(0.05, (0.3 + 0.7 * blow) * flurry);

        var to: [audio.bed_count][2]f32 = @splat(.{ 0, 0 });
        for (0..2) |ear| {
            const k: u32 = @intCast(ear * 8);
            const leaf = 0.4 + 0.6 * n.grass * (1 - n.leaves[ear]) + 1.2 * n.leaves[ear];
            const levels = [_]f32{ 1, 1 + 0.24 * sway(t * 2, 3 + k), leaf * (1 + 0.33 * sway(t * 3, 4 + k) + 0.13 * sway(t * 13, 5 + k)) };
            for (levels, air, 0..) |l, a, i| {
                // A little of each ear's air reaches the other, as it does around a head.
                to[2 * i + ear][ear] = level * a[3] * gust * l;
                to[2 * i + ear][1 - ear] = 0.25 * to[2 * i + ear][ear];
            }
            // Low flow throughout, and what breaks over the stones where it drops.
            const flow = n.water * (1 + 0.25 * sway(t * 3.8, 6 + k) + 0.15 * sway(t * 13, 7 + k));
            const edge: audio.Ears = .at(n.pan + n.spread * @as(f32, if (ear == 0) -1.4 else 1.4), 1);
            for (water, [_]f32{ 1.1 - 0.4 * n.riffle, 0.85 + 0.55 * n.riffle, 0.6 + 0.95 * n.riffle, 0.4 + 0.9 * n.riffle }, 0..) |b, l, i| {
                for (&to[2 * (air.len + i) + ear], edge.gain) |*o, g| o.* = level * b[3] * flow * l * g;
            }
        }
        m.levels(now.at, to);
        return gust;
    }

    /// Leaves and grass stirring in passing waves, each somewhere around.
    fn leaves(f: *Forest, m: *Mixer, now: Now, gust: f32) void {
        const n = f.near;
        const leafy = n.leaves[0] + n.leaves[1];
        if (!f.chance(9.3 * @min(1, 0.6 * n.grass + leafy) * @min(gust, 1.5))) return;
        const right = f.unit() * (leafy + n.grass) < n.leaves[1] + 0.5 * n.grass;
        const pan = std.math.sqrt(f.unit()) * @as(f32, if (right) 1 else -1);
        const length = f.between(0.09, 0.9);
        f.play(m, now, .{
            .length = length,
            .noise = f.between(0.001, 0.007) * gust,
            .band = .of(f.between(900, 3300), f.between(5200, 10_300), -0.5),
            .shape = .{ .swell = 2 },
            .beat = .{ f.between(5, 21) / length, 0.23 },
        }, .at(pan, 1));
    }

    /// Bubbles bursting in the water nearby, each cluster at one spot of it.
    fn splashes(f: *Forest, m: *Mixer, now: Now, total: f32) void {
        if (total < 1e-4 or !f.chance(14.3 * @min(1, @sqrt(total)) * (0.7 + 0.9 * f.near.riffle))) return;
        const p = now.listener.position;
        var pick = f.unit() * total;
        const run = for (f.runs) |r| {
            pick -= f.weigh(r, p);
            if (pick < 0) break r;
        } else return;
        const ears = now.listener.hear(run.at, 1);
        const pan = (ears.gain[1] * ears.gain[1] - ears.gain[0] * ears.gain[0]) / (0.88 * (ears.gain[0] * ears.gain[0] + ears.gain[1] * ears.gain[1]));
        for (0..f.random.random().intRangeAtMost(usize, 4, 27)) |_| {
            const hz = f.between(360, 1900);
            const length = f.between(0.012, 0.066);
            const gain = f.between(0.010, 0.044);
            f.play(m, now, .{
                .length = length,
                .after = f.between(0, 0.26),
                .tone = gain,
                .noise = 0.24 * gain,
                .band = .of(700, 6800, 0),
                .pitch = .{ hz, hz * (1 + 2 * f.between(1.1, 6.8) * length), 0, 0, 0, 0 },
                .pitches = 2,
                .shape = .{ .strike = .{ 0.0007, f.between(70, 180) } },
            }, .at(pan + f.between(-0.1, 0.1), f.near.water));
        }
    }

    /// A footstep each stride: the heel, the weight and the push, the plants dragged along and the litter or stones.
    fn walk(f: *Forest, m: *Mixer, now: Now) void {
        if (now.moved == 0) {
            f.walked = 0.35; // so the first step comes soon after setting off
            return;
        }
        f.walked += now.moved;
        const pace = std.math.clamp((f.speed - 1.55) / 2.85, 0, 1);
        const stride = lerp(0.71, 1.25, pace);
        if (f.walked < stride) return;
        f.walked = @mod(f.walked, stride);
        f.left_foot = !f.left_foot;
        const pan: f32 = if (f.left_foot) -0.16 else 0.16;
        const strength = f.between(0.63, 1.04) * lerp(1, 1.5, pace);
        const p = now.listener.position;
        var part = [4]f32{ f.map(f.maps.grass, p[0], p[2]), f.map(f.maps.litter, p[0], p[2]), f.map(f.maps.gravel, p[0], p[2]), f.map(f.maps.rock, p[0], p[2]) };
        const sum = part[0] + part[1] + part[2] + part[3];
        if (sum > 0) {
            for (&part) |*x| x.* /= sum;
        } else part = .{ 1, 0, 0, 0 };
        const grass, const litter, const gravel, const rock = part;
        // Stone answers higher and shorter than soil.
        const hard = 1 + 1.2 * rock;
        for ([_][5]f32{ .{ 0, 0.048, 65, 160, 0.055 }, .{ 0.031, 0.016, 130, 400, 0.07 }, .{ 0.094, 0.013, 235, 830, 0.06 } }) |b| f.play(m, now, .{
            .length = 0.31,
            .after = 0.085 + b[0],
            .noise = b[1] * strength,
            .band = .of(b[2] * hard, b[3] * hard, -0.38),
            .shape = .{ .strike = .{ 0.006 / hard, hard / b[4] } },
            .echoes = true,
        }, .at(pan, 1));
        for ([_][5]f32{ .{ 0, 0.245, 650, 7100, 0.012 }, .{ 0.138, 0.21, 940, 8200, 0.009 } }) |b| f.play(m, now, .{
            .length = b[1] * f.between(0.82, 1.24),
            .after = b[0],
            .noise = b[4] * strength * (1 - 0.7 * rock),
            .band = .of(b[2], b[3], -0.5),
            .shape = .{ .swell = 2 },
            .echoes = true,
        }, .at(pan, 1));
        const cracks: usize = @intFromFloat(33 * (grass + gravel) + 58 * litter + 14 * rock);
        for (0..cracks) |i| {
            const after = 0.085 + f.between(-0.027, 0.195);
            const gain = f.between(0.006, 0.036) * (1 - 0.6 * grass) * strength;
            const ears: audio.Ears = .at(pan + f.between(-0.27, 0.27), 1);
            f.play(m, now, .{
                .length = f.between(0.004, 0.021),
                .after = after,
                .noise = gain,
                .band = .of(f.between(400, 2100), f.between(4100, 13_000), -0.33),
                .shape = .{ .strike = .{ 0.0003, f.between(230, 550) } },
                .echoes = true,
            }, ears);
            // Every fourth stone rings.
            if (i % 4 == 0 and f.unit() < gravel + 0.5 * rock) f.play(m, now, .{
                .length = 0.015,
                .after = after,
                .tone = 1.7 * gain,
                .pitch = @splat(f.between(1100, 3900)),
                .shape = .{ .strike = .{ 0.0003, 600 } },
                .echoes = true,
            }, ears);
        }
    }

    const Bird = struct {
        /// The crown it sits in; null while it looks for one.
        perch: ?Vec3 = null,
        call: Call = .song,
        /// Its own pitch, and this phrase's.
        voice: f32 = 1,
        turn: f32 = 1,
        note: usize = 0,
        /// The frame of its next note.
        next: u64 = 0,
    };

    fn sing(f: *Forest, m: *Mixer, now: Now, b: *Bird, i: usize) void {
        const l = now.listener;
        if (b.perch) |p| {
            const to = p - l.position;
            if (to[0] * to[0] + to[2] * to[2] > 190 * 190) b.perch = null;
        }
        if (b.perch == null) {
            // One bird looks each tick, a few crowns at a time.
            if (now.at / tick_frames % f.birds.len != i) return;
            const p = f.crown(l.position) orelse return;
            b.* = .{ .perch = p, .voice = f.between(0.86, 1.16), .next = now.at + f.seconds(0.5, 9) };
            b.call = f.pickCall(now.hour) orelse .song;
        }
        if (now.at < b.next) return;
        const notes = b.call.notes();
        if (b.note == 0) {
            // Whoever is about at this hour sings; at an hour of silence everyone waits.
            if (b.call.about(now.hour) < 0.05) b.call = f.pickCall(now.hour) orelse {
                b.next = now.at + f.seconds(3, 8);
                return;
            };
            b.turn = b.voice * f.between(0.96, 1.05);
            if (b.call == .dove or b.call == .owl) b.turn = 1 + 0.4 * (b.turn - 1);
        }
        const note = b.call.notes()[b.note];
        // Now and then a phrase leaves out a note.
        if (b.note == 0 or b.call == .dove or b.call == .owl or f.unit() > 0.13) {
            var s: audio.Sound = .{
                .length = note.length * f.between(0.9, 1.15),
                .tone = note.gain * f.between(0.7, 1),
                .pitch = note.hz,
                .pitches = note.pitches,
                .voiced = true,
                .shape = .{ .swell = 1.4 },
                .beat = .{ note.beat, if (note.beat > 0) 0.28 else 0 },
                .echoes = true,
            };
            for (&s.pitch) |*hz| hz.* *= b.turn;
            f.play(m, now, s, l.hear(b.perch.?, 45));
        }
        b.note += 1;
        if (b.note < notes.len) {
            b.next = @max(b.next, now.at -| tick_frames) + @as(u64, @intFromFloat((notes[b.note].at - note.at) * audio.rate));
            return;
        }
        b.note = 0;
        b.next = now.at + @as(u64, @intFromFloat(f.between(3, 11) / @max(0.3, b.call.about(now.hour)) * audio.rate));
        // Another of its kind may answer; and it may fly on.
        if (f.unit() < 0.35) for (&f.birds) |*o| {
            if (o != b and o.perch != null and o.call == b.call and o.note == 0) {
                o.next = now.at + f.seconds(0.7, 1.8);
                break;
            }
        };
        if (f.unit() < 0.12) b.perch = null;
    }

    fn pickCall(f: *Forest, hour: f32) ?Call {
        var sum: f32 = 0;
        for (std.enums.values(Call)) |c| sum += c.about(hour);
        if (sum < 0.05) return null;
        var pick = f.unit() * sum;
        for (std.enums.values(Call)) |c| {
            pick -= c.about(hour);
            if (pick < 0) return c;
        }
        return null;
    }

    /// Up in a tree between 15 and 170 metres away, if a few tries find one.
    fn crown(f: *Forest, eye: Vec3) ?Vec3 {
        for (0..10) |_| {
            const a = tau * f.unit();
            const d = lerp(15, 170, f.unit());
            const x = eye[0] + d * @cos(a);
            const z = eye[2] + d * @sin(a);
            const i = f.texel(x, z) orelse continue;
            const top = @as(f32, @floatFromInt(f.maps.crowns[i])) * bagel.world_format.canopy_height_unit;
            if (f.maps.cover[i] < 110 or top < 4) continue;
            return .{ x, f.ground.height(x, z) + 0.8 * top, z };
        }
        return null;
    }

    const Cricket = struct { at: ?Vec3 = null, hz: f32 = 0, gap: f32 = 0, next: u64 = 0 };

    /// From dusk to dawn, in the grass nearby.
    fn chirp(f: *Forest, m: *Mixer, now: Now, c: *Cricket, i: usize) void {
        const night = @max(smooth(18.6, 19.6, now.hour), 1 - smooth(4, 5, now.hour));
        const p = now.listener.position;
        if (c.at) |at| if (bagel.math.length(at - p) > 40) {
            c.at = null;
        };
        if (night == 0 or now.height > 30) return;
        const at = c.at orelse {
            if (now.at / tick_frames % 8 != i) return;
            const a = tau * f.unit();
            const d = f.between(6, 26);
            const x = p[0] + d * @cos(a);
            const z = p[2] + d * @sin(a);
            if (f.map(f.maps.grass, x, z) < 0.5) return;
            c.* = .{ .at = .{ x, f.ground.height(x, z) + 0.1, z }, .hz = f.between(4200, 4900), .gap = f.between(0.36, 0.6), .next = now.at + f.seconds(0, 2) };
            return;
        };
        if (now.at < c.next) return;
        // Three or four strokes of the wings. It rests now and then.
        f.play(m, now, .{ .length = 0.115, .tone = 0.02 * night, .pitch = @splat(c.hz), .shape = .{ .swell = 0.7 }, .beat = .{ 31, 0.5 } }, now.listener.hear(at, 7));
        c.next = now.at + @as(u64, @intFromFloat(c.gap * f.between(0.96, 1.04) * audio.rate)) + if (f.unit() < 0.05) f.seconds(1, 5) else 0;
    }

    fn play(_: *Forest, m: *Mixer, now: Now, sound: audio.Sound, ears: audio.Ears) void {
        var s = sound;
        s.noise *= level;
        s.tone *= level;
        m.play(now.at, s, ears);
    }

    fn unit(f: *Forest) f32 {
        return f.random.random().float(f32);
    }

    fn between(f: *Forest, a: f32, b: f32) f32 {
        return lerp(a, b, f.unit());
    }

    fn seconds(f: *Forest, a: f32, b: f32) u64 {
        return @intFromFloat(f.between(a, b) * audio.rate);
    }

    /// Whether something that happens `often` times a second does in this tick.
    fn chance(f: *Forest, often: f32) bool {
        return f.unit() * ticks_per_second < often;
    }

    fn texel(f: *const Forest, x: f32, z: f32) ?usize {
        const i = @round((x - f.ground.origin) / f.spacing);
        const k = @round((z - f.ground.origin) / f.spacing);
        const end: f32 = @floatFromInt(f.side - 1);
        if (!(i >= 0 and k >= 0 and i <= end and k <= end)) return null;
        return @as(usize, @intFromFloat(k)) * f.side + @as(usize, @intFromFloat(i));
    }

    /// A map at a point, 0 to 1, between its texels as the ground's shader reads it.
    fn map(f: *const Forest, bytes: []const u8, x: f32, z: f32) f32 {
        const end = @as(f32, @floatFromInt(f.side - 1)) - 0.001;
        const u = std.math.clamp((x - f.ground.origin) / f.spacing, 0, end);
        const v = std.math.clamp((z - f.ground.origin) / f.spacing, 0, end);
        const i = @as(usize, @intFromFloat(v)) * f.side + @as(usize, @intFromFloat(u));
        const s = u - @floor(u);
        const t = v - @floor(v);
        const b = bytes[i..];
        const top = lerp(@as(f32, @floatFromInt(b[0])), @as(f32, @floatFromInt(b[1])), s);
        const low = lerp(@as(f32, @floatFromInt(b[f.side])), @as(f32, @floatFromInt(b[f.side + 1])), s);
        return lerp(top, low, t) / 255;
    }
};

var forest: Forest = undefined;

/// Reads what the sound needs of the world, which then owns it. `reference` for the world with the two clip places.
pub fn init(app: *bagel.App, w: *bagel.World, reference: bool) !void {
    const m = app.audio orelse return;
    const a = w.arena.allocator();
    var maps: Maps = undefined;
    inline for (.{ .{ "grass", "ground_meadow" }, .{ "litter", "ground_litter" }, .{ "gravel", "ground_pebbles" }, .{ "rock", "ground_rock" }, .{ "shrubs", "density_shrub" } }) |n| @field(maps, n[0]) = try w.readMap(a, n[1]);
    const shape = try w.readMap(app.allocator, "canopy_shape");
    defer app.allocator.free(shape);
    const side: usize = w.index.texels;
    if (shape.len != 16 * side * side) return error.UnexpectedCanopy;
    const cover = try a.alloc(u8, side * side);
    const crowns = try a.alloc(u8, side * side);
    for (cover, crowns, 0..) |*c, *top, i| {
        c.* = bagel.world_format.canopyCover(shape, side, i);
        top.* = shape[8 * (i % side) + 16 * side * (i / side)];
    }
    maps.cover = cover;
    maps.crowns = crowns;
    forest = .{ .ground = w.ground, .maps = maps, .side = side, .spacing = w.index.map_spacing, .runs = try runs(a, w.ground, w.stream, if (reference) &brook else &.{}) };
    tune(m);
}

var mute_held = false;

/// Once a frame, after the camera has moved.
pub fn update(app: *bagel.App, walking: bool, dt: f32) void {
    const m = app.audio orelse return;
    const mute = app.input.held(.m);
    if (mute and !mute_held) m.muted.store(!m.muted.raw, .monotonic);
    mute_held = mute;
    const turn = 0.5 * dt * @as(f32, if (app.input.held(.up)) 1 else if (app.input.held(.down)) -1 else 0);
    if (turn != 0) m.volume.store(std.math.clamp(m.volume.raw + turn, 0, 1), .monotonic);
    forest.update(m, app.camera.position, app.camera.target, app.environment, walking, dt);
}

fn tune(m: *Mixer) void {
    var bands: [2 * (air.len + water.len)]audio.Band = undefined;
    for (air ++ water, 0..) |b, i| {
        bands[2 * i] = .of(b[0], b[1], b[2]);
        bands[2 * i + 1] = bands[2 * i];
    }
    m.tune(&bands);
}

/// The water of the world's streams and of `small`, a brook too small for them, a stretch every few metres.
fn runs(a: std.mem.Allocator, ground: bagel.world_format.Ground, lines: []const bagel.world_format.StreamLine, small: []const [2]f32) ![]const Run {
    var out: std.ArrayList(Run) = .empty;
    const stride = 8;
    for (lines) |line| {
        var k: usize = stride;
        while (k < line.points.len) : (k += stride) {
            const p = line.points[k - stride];
            const q = line.points[k];
            const dx = q.x - p.x;
            const dz = q.z - p.z;
            const length = @sqrt(dx * dx + dz * dz);
            // The world's streams fall two to four metres in a hundred, and up to eleven.
            const riffle = smooth(0.02, 0.09, (p.level - q.level) / @max(length, 0.1));
            try out.append(a, .{ .at = .{ (p.x + q.x) / 2, (p.level + q.level) / 2, (p.z + q.z) / 2 }, .strength = length * @sqrt(q.half_width / 2) * (1.5 + 2.5 * riffle), .riffle = riffle });
        }
    }
    if (small.len > 0) for (small[0 .. small.len - 1], small[1..]) |p, q| {
        const length = std.math.hypot(q[0] - p[0], q[1] - p[1]);
        const parts: usize = @intFromFloat(@ceil(length / 3.5));
        for (0..parts) |i| {
            const t = (@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(parts));
            const x = lerp(p[0], q[0], t);
            const z = lerp(p[1], q[1], t);
            // Steep and stony all the way down.
            try out.append(a, .{ .at = .{ x, ground.height(x, z), z }, .strength = 7 * length / @as(f32, @floatFromInt(parts)), .riffle = 0.8 });
        }
    };
    return out.items;
}

const Note = struct {
    /// Seconds from the phrase's start.
    at: f32,
    length: f32,
    hz: [6]f32,
    pitches: u8,
    gain: f32,
    beat: f32 = 0,

    fn of(at: f32, length: f32, comptime hz: []const f32, gain: f32, beat: f32) Note {
        var n: Note = .{ .at = at, .length = length, .hz = @splat(0), .pitches = hz.len, .gain = gain, .beat = beat };
        @memcpy(n.hz[0..hz.len], hz);
        return n;
    }
};

/// Whose voice, and what it sings. They stand for a warbler, a wren, a tit, a chaffinch, a wood pigeon and an owl.
const Call = enum {
    song,
    trill,
    seesaw,
    tumble,
    dove,
    owl,

    fn notes(c: Call) []const Note {
        // Comptime, so that the slices outlive the call.
        return switch (c) {
            .song => &comptime [_]Note{ .of(0, 0.14, &.{ 2490, 2920, 3830, 3290 }, 0.022, 0), .of(0.2, 0.09, &.{ 3200, 2990, 2390 }, 0.022, 0), .of(0.37, 0.235, &.{ 2660, 3270, 2880, 2280, 3100, 2470 }, 0.022, 21) },
            .trill => &comptime repeated(4, 0.107, 0.066, &.{&.{ 4450, 5100, 4700, 3950 }}, 0.011),
            .seesaw => &comptime repeated(8, 0.17, 0.11, &.{ &.{ 5250, 5350, 5200 }, &.{ 3950, 4020, 3900 } }, 0.012),
            .tumble => &comptime tumbling(),
            .dove => &comptime [_]Note{ .of(0, 0.19, &.{ 425, 512, 486, 451 }, 0.012, 6), .of(0.24, 0.40, &.{ 486, 585, 556, 515 }, 0.017, 6), .of(0.72, 0.265, &.{ 383, 461, 438, 406 }, 0.012, 6), .of(1.08, 0.22, &.{ 383, 461, 438, 406 }, 0.011, 6) },
            .owl => &comptime [_]Note{ .of(0, 0.62, &.{ 700, 800, 815, 770 }, 0.017, 0), .of(2.4, 0.13, &.{ 690, 740, 700 }, 0.009, 0), .of(2.75, 1.25, &.{ 760, 790, 805, 800, 780, 700 }, 0.016, 13) },
        };
    }

    fn repeated(comptime count: usize, comptime gap: f32, comptime length: f32, comptime hz: []const []const f32, comptime gain: f32) [count]Note {
        var out: [count]Note = undefined;
        for (&out, 0..) |*n, i| n.* = .of(gap * @as(f32, @floatFromInt(i)), length, hz[i % hz.len], gain, 0);
        return out;
    }

    /// Down in quickening steps to a flourish.
    fn tumbling() [10]Note {
        var out: [10]Note = undefined;
        var at: f32 = 0;
        for (&out, 0..) |*n, i| {
            const hz = 4900 - 235 * @as(f32, @floatFromInt(i));
            n.* = .{ .at = at, .length = 0.075, .hz = .{ hz * 1.12, hz, hz * 0.86, 0, 0, 0 }, .pitches = 3, .gain = 0.015 };
            at += 0.135 - 0.006 * @as(f32, @floatFromInt(i));
        }
        out[9] = .{ .at = at, .length = 0.19, .hz = .{ 2700, 3900, 4300, 3100, 2500, 0 }, .pitches = 5, .gain = 0.018 };
        return out;
    }

    /// How much it is heard at an hour of the day, 0 to 1: most at dawn, least at midday, the owl by night.
    fn about(c: Call, hour: f32) f32 {
        const light = smooth(4, 5, hour) * (1 - smooth(19.3, 20.6, hour));
        const early = 1 - 0.45 * smooth(8, 12, hour) + 0.25 * smooth(16, 18.5, hour);
        return switch (c) {
            .song, .tumble => light * early * (1 - 0.7 * smooth(18.7, 19.6, hour)),
            .trill, .seesaw => 0.8 * light * early * (1 - smooth(18.3, 19.2, hour)),
            .dove => 0.35 * light * (1 + smooth(16.5, 18.5, hour)),
            .owl => 0.8 * @max(smooth(18.7, 19.7, hour), 1 - smooth(4, 5, hour)),
        };
    }
};

fn smooth(a: f32, b: f32, x: f32) f32 {
    const t = std.math.clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

fn ease(x: *f32, to: f32, share: f32) void {
    x.* += (to - x.*) * share;
}

/// `hash01` of shaders/shared.slang.
fn hash(x: u32, y: u32, salt: u32) f32 {
    var h = x *% 0x8da6b343 ^ y *% 0xd8163841 ^ salt *% 0xcb1ab31f;
    h ^= h >> 16;
    h *%= 0x7feb352d;
    h ^= h >> 15;
    h *%= 0x846ca68b;
    h ^= h >> 16;
    return @as(f32, @floatFromInt(h >> 8)) / 16777216;
}

/// Its `valueNoise`, which the plants' gusts are read from.
fn field(x: f64, y: f64, period: u32) f32 {
    const s: f32 = @floatCast(x - @floor(x));
    const t: f32 = @floatCast(y - @floor(y));
    const i: u32 = @intFromFloat(@mod(@floor(x), @as(f64, @floatFromInt(period))));
    const k: u32 = @intFromFloat(@mod(@floor(y), @as(f64, @floatFromInt(period))));
    const next_i = (i + 1) % period;
    const next_k = (k + 1) % period;
    const u = s * s * (3 - 2 * s);
    return lerp(lerp(hash(i, k, 3), hash(next_i, k, 3), u), lerp(hash(i, next_k, 3), hash(next_i, next_k, 3), u), t * t * (3 - 2 * t));
}

/// A smooth wander between -1 and 1, one turn a unit of `t`.
fn sway(t: f64, salt: u32) f32 {
    const i: u32 = @truncate(@as(u64, @intFromFloat(t)));
    const s: f32 = @floatCast(t - @floor(t));
    return 2 * lerp(hash(i, 0, salt + 100), hash(i +% 1, 0, salt + 100), s * s * (3 - 2 * s)) - 1;
}

// Tests ------------------------------------------------------------------------------------------

const testing = std.testing;

/// A flat square kilometre: grass to the west, a wood on gravel to the east, a stream down the middle.
const Plain = struct {
    const side = 256;
    grass: [side * side]u8,
    wood: [side * side]u8,
    none: [side * side]u8,
    crowns: [side * side]u8,
    heights: [side * side]f32,
    stream: [251]Run,
    breeze: f32,
    m: Mixer,
    f: Forest,

    fn init(p: *Plain) void {
        for (0..side * side) |i| p.grass[i] = if (i % side < side / 2) 255 else 0;
        for (&p.wood, p.grass) |*w, g| w.* = 255 - g;
        @memset(&p.none, 0);
        @memset(&p.crowns, 40);
        @memset(&p.heights, 0);
        for (&p.stream, 0..) |*r, i| r.* = .{ .at = .{ 0, 0, 4 * @as(f32, @floatFromInt(i)) - 500 }, .strength = 4, .riffle = 0.5 };
        p.breeze = 3;
        p.m.init();
        tune(&p.m);
        p.f = .{
            .ground = .{ .n = side, .spacing = 4, .origin = -512, .h = &p.heights },
            .maps = .{ .grass = &p.grass, .litter = &p.none, .gravel = &p.wood, .rock = &p.none, .shrubs = &p.none, .cover = &p.wood, .crowns = &p.crowns },
            .side = side,
            .spacing = 4,
            .runs = &p.stream,
        };
    }

    /// Plays `seconds` at `fps` from `from` at `speed` metres a second eastwards, looking north.
    fn run(p: *Plain, out: []f32, fps: usize, from: Vec3, speed: f32, walking: bool) void {
        const frames = audio.rate / fps;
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
    var first: [2 * 3 * audio.rate]f32 = undefined;
    var other: [first.len]f32 = undefined;
    for ([_]usize{ 60, 15, 30, 120 }) |fps| {
        p.init();
        p.run(&other, fps, .{ -40, 1.7, 0 }, 0, true);
        if (fps == 60) first = other;
        var apart: f32 = 0;
        for (first, other) |a, b| apart = @max(apart, @abs(a - b));
        try testing.expect(apart < 0.01); // each frame rate rounds the wind's clock its own way
        try testing.expectEqual(0, p.f.walked - 0.35);

        p.init();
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
    var out: [3][2 * audio.rate]f32 = undefined;
    for (&out, [_]f32{ -6, 6, -200 }) |*o, x| {
        p.init();
        p.breeze = 0;
        p.f.birds = @splat(.{ .perch = .{ x, 5, 0 }, .next = 1 << 60 });
        p.run(o, 60, .{ x, 1.7, 0 }, 0, false);
    }
    const west = loudness(&out[0]);
    const east = loudness(&out[1]);
    try testing.expect(west[1] > 1.3 * west[0] and east[0] > 1.3 * east[1]);
    try testing.expect(west[1] > 2 * loudness(&out[2])[1]);
    p.init();
    p.run(&out[0], 60, .{ -300, 1.7, 0 }, 3, false);
    try testing.expectEqual(0, p.f.walked);
}

test "someone sings by day, the owl at night" {
    try testing.expect(Call.song.about(6) > 0.9 and Call.song.about(13) > 0.4 and Call.song.about(23) == 0);
    try testing.expect(Call.owl.about(13) == 0 and Call.owl.about(23) > 0.5);
    for (std.enums.values(Call)) |c| for (c.notes()) |n| {
        for (n.hz[0..n.pitches]) |hz| try testing.expect(hz > 300 and hz < 6000);
    };
}
