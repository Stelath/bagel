//! The mixer: continuous beds of noise and short synthesised sounds, panned to two ears, with scattered outdoor
//! reflections and a limiter. It knows no device and no game.
//!
//! One thread, the producer, posts commands stamped with the frame they are due; another, the consumer, calls `mix`,
//! which never allocates, locks, logs or waits. Everything is rendered in slices of a fixed length counted from the
//! start, so the output is the same to the bit however many frames each `mix` asks for.

const std = @import("std");
const math = @import("../math/math.zig");
const Vec3 = math.Vec3;

/// Frames a second, always stereo.
pub const rate = 48_000;
/// Beds of noise that sound all the time, each at its own level. A silent one costs nothing.
pub const bed_count = 18;
/// Short sounds held at once, waiting ones included.
pub const voice_count = 256;
const slice = 160;
/// Frames a bed takes to reach a new level.
pub const ramp = 3 * slice;
/// An envelope and a pitch are worked out this often and joined by lines.
const step = 16;
const queue_length = 1024;
/// Nothing leaves louder than this.
const ceiling = 0.89;
/// The most a sound reaches the far ear after the near one, in frames.
const ear_delay = 29;
const tail = 2 * step;

comptime {
    std.debug.assert(slice % step == 0 and ear_delay <= tail);
}

const V4 = @Vector(4, f32);

/// A band of noise: third-order Butterworth edges, between which the level goes as the frequency to the power `tilt`,
/// scaled to an RMS of 1.
pub const Band = struct {
    // Four biquads in a row, one a lane.
    b0: V4,
    b1: V4,
    b2: V4,
    a1: V4,
    a2: V4,

    const Section = struct { b: [3]f64, a: [2]f64 };

    pub fn of(low: f32, high: f32, tilt: f32) Band {
        const l = @tan(std.math.pi * @as(f64, low) / rate);
        const h = @tan(std.math.pi * @as(f64, @min(high, 0.45 * rate)) / rate);
        const ln = 1 / (1 + l + l * l);
        const hn = 1 / (1 + h + h * h);
        const ends = 1 / ((1 + l) * (1 + h));
        const sections = [4]Section{
            .{ .b = .{ ln, -2 * ln, ln }, .a = .{ 2 * (l * l - 1) * ln, (1 - l + l * l) * ln } },
            .{ .b = .{ h * h * hn, 2 * h * h * hn, h * h * hn }, .a = .{ 2 * (h * h - 1) * hn, (1 - h + h * h) * hn } },
            // The first-order halves of both edges: (1 - z)(1 + z).
            .{ .b = .{ h * ends, 0, -h * ends }, .a = .{ (l - 1) / (l + 1) + (h - 1) / (h + 1), (l - 1) * (h - 1) * ends } },
            slope(low, high, tilt),
        };
        // The level of white noise through it, over the frequencies it passes.
        const points = 24;
        const first = @log(@as(f64, low) / 3);
        const d = (@log(@min(@as(f64, high) * 3, 0.5 * rate)) - first) / points;
        var power: f64 = 0;
        for (0..points) |i| {
            const f = @exp(first + d * (@as(f64, @floatFromInt(i)) + 0.5));
            const c = @cos(std.math.tau * f / rate);
            var p = f * d / (0.5 * rate);
            for (sections) |s| p *= response(s.b, c) / response(.{ 1, s.a[0], s.a[1] }, c);
            power += p;
        }
        const gain = 1 / @sqrt(power);
        var lanes: [5][4]f32 = undefined;
        for (sections, 0..) |s, i| {
            for (lanes[0..3], s.b) |*o, x| o[i] = @floatCast(if (i == 0) x * gain else x);
            for (lanes[3..5], s.a) |*o, x| o[i] = @floatCast(x);
        }
        return .{ .b0 = lanes[0], .b1 = lanes[1], .b2 = lanes[2], .a1 = lanes[3], .a2 = lanes[4] };
    }

    /// Two shelves that together fall by the slope from `low` to `high`.
    fn slope(low: f64, high: f64, tilt: f64) Section {
        const ratio = high / low;
        var s: [2][3]f64 = undefined;
        for (&s, 0..) |*o, i| {
            const middle = low * std.math.pow(f64, ratio, (@as(f64, @floatFromInt(i)) + 0.5) / 2);
            const zero = 1 / @tan(std.math.pi * @min(middle * std.math.pow(f64, ratio, -tilt / 4), 0.49 * rate) / rate);
            const pole = 1 / @tan(std.math.pi * middle * std.math.pow(f64, ratio, tilt / 4) / rate);
            o.* = .{ (1 + zero) / (1 + pole), (1 - zero) / (1 + pole), (1 - pole) / (1 + pole) };
        }
        return .{ .b = .{ s[0][0] * s[1][0], s[0][0] * s[1][1] + s[0][1] * s[1][0], s[0][1] * s[1][1] }, .a = .{ s[0][2] + s[1][2], s[0][2] * s[1][2] } };
    }

    /// |x[0] + x[1] z + x[2] z^2|^2 at the angle whose cosine is `c`.
    fn response(x: [3]f64, c: f64) f64 {
        return x[0] * x[0] + x[1] * x[1] + x[2] * x[2] + 2 * (x[0] * x[1] + x[1] * x[2]) * c + 2 * x[0] * x[2] * (2 * c * c - 1);
    }
};

/// White noise running through a `Band`.
const Noise = struct {
    seed: u32,
    s1: V4 = @splat(0),
    s2: V4 = @splat(0),
    y: V4 = @splat(0),

    inline fn next(n: *Noise, b: *const Band) f32 {
        @setFloatMode(.optimized); // a multiply and an add in one, where there is such a thing
        n.seed ^= n.seed << 13;
        n.seed ^= n.seed >> 17;
        n.seed ^= n.seed << 5;
        // Even over -sqrt 3 to sqrt 3: an RMS of 1.
        const white = @as(f32, @floatFromInt(@as(i32, @bitCast(n.seed)))) * (1.7320508 / 2147483648.0);
        // Each biquad takes what the one before it gave a frame ago, so all four step at once.
        const x = @shuffle(f32, n.y, @as(V4, @splat(white)), [4]i32{ -1, 0, 1, 2 });
        const y = b.b0 * x + n.s1;
        n.s1 = b.b1 * x - b.a1 * y + n.s2;
        n.s2 = b.b2 * x - b.a2 * y;
        n.y = y;
        return y[3];
    }
};

/// What reaches each ear, left then right: a level, and how many frames late.
pub const Ears = struct {
    gain: [2]f32,
    late: [2]u8 = .{ 0, 0 },
    /// The levels a source on the move ends at.
    end: ?[2]f32 = null,

    /// Equal power across `pan`, -1 for the left to 1 for the right. The far ear keeps a little and hears it later.
    pub fn at(pan: f32, gain: f32) Ears {
        const p = std.math.clamp(pan, -1, 1);
        return .{
            .gain = .{ gain * @sqrt(0.5 - 0.44 * p), gain * @sqrt(0.5 + 0.44 * p) },
            .late = .{ @intFromFloat(ear_delay * @max(p, 0)), @intFromFloat(ear_delay * @max(-p, 0)) },
        };
    }
};

/// Where the sound is heard from; `right` is the unit vector towards the right ear. Metres, as everywhere.
pub const Listener = struct {
    position: Vec3,
    right: Vec3,

    /// A source at `p`, at full level within `near` metres and falling as the distance past that.
    pub fn hear(l: Listener, p: Vec3, near: f32) Ears {
        const to = p - l.position;
        const d = math.length(to);
        return .at(math.dot(to, l.right) / (d + 0.2), near / @max(d, near));
    }
};

/// One short sound: a band of noise, a tone, or both, under one envelope.
pub const Sound = struct {
    /// Seconds it lasts, after waiting for `after`.
    length: f32,
    after: f32 = 0,
    /// Levels of the two parts.
    noise: f32 = 0,
    tone: f32 = 0,
    band: Band = undefined,
    /// The tone's frequencies in hertz, `pitches` of them evenly over the length.
    pitch: [6]f32 = @splat(0),
    pitches: u8 = 1,
    /// Levels of the tone's second harmonic and those after it.
    partials: [6]f32 = @splat(0),
    /// A quiver in the pitch, as in a bird's.
    unsteady: bool = false,
    shape: union(enum) {
        /// Half a sine wave to this power.
        swell: f32,
        /// Seconds to rise in and the rate it dies away at, per second.
        strike: [2]f32,
    },
    /// The level beats at this many hertz, by this share.
    beat: [2]f32 = .{ 0, 0 },
    /// Whether the ground and the trees around send it back.
    echoes: bool = false,

    fn envelope(s: *const Sound, frame: u32) f32 {
        const t = @as(f32, @floatFromInt(frame)) / rate;
        if (t >= s.length) return 0;
        const e = switch (s.shape) {
            .swell => |power| swell: {
                const x = @max(0, @sin(std.math.pi * t / s.length)); // rounds below 0 at the very end, which `pow` makes NaN
                break :swell if (power == 2) x * x else std.math.pow(f32, x, power);
            },
            .strike => |k| (1 - @exp(-t / k[0])) * @exp(-t * k[1]),
        };
        return if (s.beat[1] == 0) e else e * (1 - s.beat[1] + s.beat[1] * @cos(std.math.tau * s.beat[0] * t));
    }

    fn hertz(s: *const Sound, frame: u32) f32 {
        const t = @as(f32, @floatFromInt(frame)) / rate;
        const last = s.pitches - 1;
        const x = @min(t / s.length, 1) * @as(f32, @floatFromInt(last));
        const i = @min(@as(usize, @intFromFloat(x)), last);
        const f = std.math.lerp(s.pitch[i], s.pitch[@min(i + 1, last)], x - @as(f32, @floatFromInt(i)));
        return if (s.unsteady) f * (1 + 0.008 * @sin(std.math.tau * 39 * t) + 0.006 * @sin(std.math.tau * 21 * t)) else f;
    }
};

const Voice = struct {
    /// Null for a free one.
    sound: ?Sound = null,
    ears: Ears = undefined,
    noise: Noise = undefined,
    wait: u32 = 0,
    age: u32 = 0,
    /// The envelope at `age`, and the tone's phase in turns.
    level: f32 = 0,
    phase: f32 = 0,
    /// The last frames, for the ear that hears them late.
    past: [tail]f32 = undefined,

    fn gain(v: *const Voice, ear: usize, age: u32) f32 {
        const from = v.ears.gain[ear];
        const end = v.ears.end orelse return from;
        return std.math.lerp(from, end[ear], @min(1, @as(f32, @floatFromInt(age)) / (v.sound.?.length * rate)));
    }

    /// Adds a slice to `out`, whose first `tail` frames are the last of the slice before; false once it is over.
    fn render(v: *Voice, out: *[tail + slice]f32) bool {
        const s = &v.sound.?;
        const frames: u32 = @intFromFloat(@ceil(s.length * rate));
        out[0..tail].* = v.past;
        @memset(out[tail..], 0);
        var at = @min(v.wait, slice);
        v.wait -= at;
        while (at < slice) : (at += step) {
            defer v.age += step;
            if (v.age >= frames) continue;
            const o = out[tail + at ..][0..step];
            const e0 = v.level;
            v.level = s.envelope(v.age + step);
            const e = (v.level - e0) / step;
            if (s.noise != 0) for (o, 0..) |*x, i| {
                x.* = v.noise.next(&s.band) * s.noise * (e0 + e * @as(f32, @floatFromInt(i)));
            };
            if (s.tone != 0) {
                const f0 = s.hertz(v.age) / rate;
                const f1 = s.hertz(v.age + step) / rate;
                const n = std.simd.iota(f32, step);
                const p = @as(Steps, @splat(v.phase)) + n * (@as(Steps, @splat(f0)) + n * @as(Steps, @splat((f1 - f0) / (2 * step))));
                var w = sine(p);
                for (s.partials, 2..) |part, i| {
                    // None that would fold back.
                    if (part != 0 and f0 * @as(f32, @floatFromInt(i)) < 0.45) w += @as(Steps, @splat(part)) * sine(p * @as(Steps, @splat(@floatFromInt(i))));
                }
                const sum: Steps = o.*;
                o.* = sum + w * (@as(Steps, @splat(e0 * s.tone)) + n * @as(Steps, @splat(e * s.tone)));
                v.phase += step * (f0 + f1) / 2;
                v.phase -= @floor(v.phase);
            }
        }
        v.past = out[slice..].*;
        return v.age < frames + tail;
    }
};

const Steps = @Vector(step, f32);

/// The sine of a number of turns, to 4e-6.
fn sine(turns: Steps) Steps {
    const t = turns - @round(turns);
    // Folded to a quarter turn either way.
    const q = @as(Steps, @splat(0.25)) - @abs(@abs(t) - @as(Steps, @splat(0.25)));
    const x = q * @as(Steps, @splat(std.math.tau));
    const z = x * x;
    var y: Steps = @splat(1.0 / 362880.0);
    for ([_]f32{ -1.0 / 5040.0, 1.0 / 120.0, -1.0 / 6.0, 1 }) |c| y = y * z + @as(Steps, @splat(c));
    return @select(f32, t < @as(Steps, @splat(0)), -x * y, x * y);
}

const Bed = struct {
    // Silence for one never given a band.
    band: Band = std.mem.zeroes(Band),
    noise: Noise = undefined,
    level: [2]f32 = .{ 0, 0 },
    /// What it was last told.
    goal: [2]f32 = .{ 0, 0 },
    change: [2]f32 = .{ 0, 0 },
    /// Slices until the level it was last told.
    left: u32 = 0,
};

const Command = struct {
    /// The frame it is due.
    at: u64,
    what: union(enum) {
        sound: struct { Sound, Ears },
        levels: [bed_count][2]f32,
    },
};

/// Scattered returns, each a time and a level, the later the quieter. Each ear's come from what the other heard.
const Echo = struct {
    const taps = 150;
    const longest = rate / 2 + slice;
    delay: [2][taps]u32,
    level: [2][taps]f32,
    // What went in, dulled, up to `end`; the last `longest` frames move to the front when it is full.
    sent: [2][4 * longest]f32,
    end: usize,
    dull: [2][2]f32,

    fn init(e: *Echo) void {
        var prng: std.Random.DefaultPrng = .init(7419);
        const random = prng.random();
        for (&e.delay, &e.level) |*ds, *ls| for (ds, ls) |*d, *l| {
            const t = std.math.lerp(0.019, 0.5, random.float(f32));
            d.* = @intFromFloat(t * rate);
            l.* = (random.float(f32) * 2 - 1) * 0.056 * @exp(-9 * t);
        };
        for (&e.sent) |*s| @memset(s, 0);
        e.end = longest;
        e.dull = @splat(@splat(0));
    }

    fn add(e: *Echo, send: *const [2][slice]f32, out: *[2][slice]f32) void {
        @setFloatMode(.optimized);
        if (e.end + slice > e.sent[0].len) {
            for (&e.sent) |*s| @memcpy(s[0..longest], s[e.end - longest .. e.end]);
            e.end = longest;
        }
        for (&e.sent, send, &e.dull) |*to, *from, *d| for (to[e.end..][0..slice], from) |*o, x| {
            // Two poles at 5 kHz. The offset keeps silence out of the denormals.
            d[0] += 0.48 * (x + 1e-20 - d[0]);
            d[1] += 0.48 * (d[0] - d[1]);
            o.* = d[1];
        };
        for (out, 0..) |*o, ear| {
            var i: usize = 0;
            while (i < slice) : (i += step) {
                var sum: Steps = o[i..][0..step].*;
                for (e.delay[ear], e.level[ear]) |delay, level| {
                    const from: Steps = e.sent[1 - ear][e.end + i - delay ..][0..step].*;
                    sum += from * @as(Steps, @splat(level));
                }
                o[i..][0..step].* = sum;
            }
        }
        e.end += slice;
    }
};

pub const Mixer = struct {
    /// 0 to 1, from any thread. Neither waits in the queue, so both always work.
    volume: std.atomic.Value(f32),
    muted: std.atomic.Value(bool),
    /// Frames mixed so far, for the producer to stamp its commands by.
    clock: std.atomic.Value(u64),
    /// How many frames ahead of `clock` the producer works: more than a frame of the game and a `mix` together.
    lead: u32,
    /// Commands and sounds there was no room for.
    dropped: std.atomic.Value(u32),

    queue: [queue_length]Command,
    // The producer writes `tail`, the consumer `head`.
    head: std.atomic.Value(u32),
    tail: std.atomic.Value(u32),

    // The consumer's own.
    beds: [bed_count]Bed,
    voices: [voice_count]Voice,
    echo: Echo,
    seeds: std.Random.SplitMix64,
    loud: f32,
    /// The slice waiting for the limiter to see the one after it, and what it may be multiplied by.
    held: [2][slice]f32,
    limit: f32,
    gain: f32,
    ready: [2 * slice]f32,
    used: usize,

    /// Sets up in place: it is too large for the stack. Every bed is silent.
    pub fn init(m: *Mixer) void {
        m.volume = .init(1);
        m.muted = .init(false);
        m.clock = .init(0);
        m.lead = rate / 1000 * 60;
        m.dropped = .init(0);
        m.head = .init(0);
        m.tail = .init(0);
        m.seeds = .init(1);
        for (&m.beds) |*b| b.* = .{ .noise = .{ .seed = m.seed() } };
        for (&m.voices) |*v| v.* = .{};
        m.echo.init();
        m.loud = 1;
        m.held = @splat(@splat(0));
        m.limit = 1;
        m.gain = 1;
        m.used = m.ready.len;
    }

    /// Gives the first beds their bands. Before anything plays.
    pub fn tune(m: *Mixer, bands: []const Band) void {
        for (m.beds[0..bands.len], bands) |*b, band| b.band = band;
    }

    /// Producer: starts `s` at frame `at`.
    pub fn play(m: *Mixer, at: u64, s: Sound, ears: Ears) void {
        m.post(.{ .at = at, .what = .{ .sound = .{ s, ears } } });
    }

    /// Producer: brings each bed to its level in each ear, over `ramp` frames from frame `at`. A level below 0 turns the
    /// noise over: a bed in both ears with one of them turned over has no place between them.
    pub fn levels(m: *Mixer, at: u64, to: [bed_count][2]f32) void {
        m.post(.{ .at = at, .what = .{ .levels = to } });
    }

    fn post(m: *Mixer, c: Command) void {
        const end = m.tail.raw;
        if (end -% m.head.load(.acquire) == queue_length) {
            _ = m.dropped.fetchAdd(1, .monotonic);
            return;
        }
        m.queue[end % queue_length] = c;
        m.tail.store(end +% 1, .release);
    }

    fn seed(m: *Mixer) u32 {
        return @as(u32, @truncate(m.seeds.next())) | 1;
    }

    /// Consumer: the next frames, left and right in turn.
    pub fn mix(m: *Mixer, out: []f32) void {
        var rest = out;
        while (rest.len > 0) {
            if (m.used == m.ready.len) {
                m.next();
                m.used = 0;
            }
            const n = @min(rest.len, m.ready.len - m.used);
            @memcpy(rest[0..n], m.ready[m.used..][0..n]);
            m.used += n;
            rest = rest[n..];
        }
    }

    fn next(m: *Mixer) void {
        const now = m.clock.raw;
        const end = m.tail.load(.acquire);
        var head = m.head.raw;
        while (head != end) : (head +%= 1) {
            const c = &m.queue[head % queue_length];
            if (c.at > now) break;
            m.apply(c);
        }
        m.head.store(head, .release);

        var out: [2][slice]f32 = @splat(@splat(0));
        var send: [2][slice]f32 = @splat(@splat(0));
        for (&m.beds) |*b| {
            if (b.left == 0 and b.level[0] == 0 and b.level[1] == 0) continue;
            const change: [2]f32 = if (b.left > 0) b.change else .{ 0, 0 };
            for (0..slice) |i| {
                const x = b.noise.next(&b.band);
                const t: f32 = @floatFromInt(i);
                inline for (0..2) |ear| out[ear][i] += x * (b.level[ear] + t * change[ear]);
            }
            if (b.left == 1) b.level = b.goal else for (&b.level, change) |*l, d| {
                l.* += slice * d;
            }
            b.left -|= 1;
        }
        var buffer: [tail + slice]f32 = undefined;
        for (&m.voices) |*v| {
            if (v.sound == null) continue;
            if (v.wait >= slice) {
                v.wait -= slice;
                continue;
            }
            const from_age = v.age;
            const going = v.render(&buffer);
            for (0..2) |ear| {
                const from = buffer[tail - v.ears.late[ear] ..][0..slice];
                const g = v.gain(ear, from_age);
                const d = (v.gain(ear, v.age) - g) / slice;
                for (&out[ear], from, 0..) |*o, x, i| o.* += (g + d * @as(f32, @floatFromInt(i))) * x;
                if (v.sound.?.echoes) for (&send[ear], from) |*o, x| {
                    o.* += g * x;
                };
            }
            if (!going) v.sound = null;
        }
        m.echo.add(&send, &out);

        // At most 33 ms from silence to full.
        const loud = m.loud + std.math.clamp((if (m.muted.load(.monotonic)) 0 else m.volume.load(.monotonic)) - m.loud, -0.1, 0.1);
        var peak: f32 = 0;
        for (&out) |*o| for (o, 0..) |*x, i| {
            x.* *= m.loud + (loud - m.loud) * @as(f32, @floatFromInt(i)) / slice;
            peak = @max(peak, @abs(x.*));
        };
        m.loud = loud;
        // The gain at each border suits the slices on both sides, so the line between two of them suits all of a slice.
        const limit = ceiling / @max(peak, ceiling);
        const gain = @min(m.limit, limit, m.gain + 0.01);
        for (0..slice) |i| {
            const g = m.gain + (gain - m.gain) * @as(f32, @floatFromInt(i)) / slice;
            for (0..2) |ear| m.ready[2 * i + ear] = m.held[ear][i] * g;
        }
        m.held = out;
        m.limit = limit;
        m.gain = gain;
        m.clock.store(now + slice, .release);
    }

    fn apply(m: *Mixer, c: *const Command) void {
        switch (c.what) {
            .levels => |to| for (&m.beds, to) |*b, t| {
                for (&b.change, b.level, t) |*d, l, x| d.* = (x - l) / ramp;
                b.goal = t;
                b.left = if (std.meta.eql(t, b.level)) 0 else ramp / slice; // a silent bed costs nothing
            },
            .sound => |s| {
                const v = for (&m.voices) |*v| {
                    if (v.sound == null) break v;
                } else {
                    _ = m.dropped.fetchAdd(1, .monotonic);
                    return;
                };
                v.* = .{ .sound = s[0], .ears = s[1], .noise = .{ .seed = m.seed() }, .wait = @as(u32, @intFromFloat(s[0].after * (rate / step))) * step, .level = s[0].envelope(0), .past = @splat(0) };
            },
        }
    }
};

// Tests ------------------------------------------------------------------------------------------

const testing = std.testing;

fn testMixer() !*Mixer {
    const m = try testing.allocator.create(Mixer);
    m.init();
    m.tune(&@as([bed_count - 1]Band, @splat(.of(300, 2000, -0.5))));
    return m;
}

const knock: Sound = .{ .length = 0.02, .tone = 0.5, .pitch = @splat(700), .shape = .{ .swell = 2 } };

fn energy(x: []const f32) [2]f32 {
    var e: [2]f32 = .{ 0, 0 };
    for (x, 0..) |v, i| e[i % 2] += v * v;
    return e;
}

test "a source on the right is louder and earlier in the right ear, and quieter further off" {
    // Looking along -z, right is +x.
    const l: Listener = .{ .position = .{ 10, 2, 5 }, .right = .{ 1, 0, 0 } };
    var out: [2][4800]f32 = undefined;
    for (&out, [_]f32{ 1, 4 }) |*o, far| {
        const m = try testMixer();
        defer testing.allocator.destroy(m);
        m.play(0, knock, l.hear(.{ 10 + 5 * far, 2, 5 }, 5));
        m.mix(o);
    }
    const near = energy(&out[0]);
    try testing.expect(near[1] > 10 * near[0] and near[0] > 0);
    try testing.expectApproxEqRel(near[1] / 16, energy(&out[1])[1], 0.05);
    var first: [2]usize = .{ 0, 0 };
    for (&first, 0..) |*f, ear| while (@abs(out[0][2 * f.* + ear]) < 1e-9) : (f.* += 1) {};
    try testing.expectEqual(27, first[0] - first[1]);
    const behind = l.hear(.{ 10, 2, 9 }, 5);
    try testing.expectEqual(behind.gain[0], behind.gain[1]);
}

test "a band has the level and the slope it says" {
    const b: Band = .of(400, 6400, -0.5);
    var n: Noise = .{ .seed = 1 };
    var sum: f32 = 0;
    for (0..rate) |_| {
        const x = n.next(&b);
        sum += x * x;
    }
    try testing.expectApproxEqRel(1, @sqrt(sum / rate), 0.05);
}

test "the sine is one" {
    const x = std.simd.iota(f32, step) * @as(Steps, @splat(0.137)) - @as(Steps, @splat(1));
    for (@as([step]f32, sine(x)), @as([step]f32, x)) |y, t| try testing.expectApproxEqAbs(@sin(t * std.math.tau), y, 1e-5);
}

test "levels ramp, and a mute fades" {
    const m = try testMixer();
    defer testing.allocator.destroy(m);
    var out: [2 * 9600]f32 = undefined;
    m.levels(0, @splat(.{ 0.3, 0 }));
    for (1..5) |i| {
        m.next();
        try testing.expectApproxEqAbs(@min(0.3, 0.1 * @as(f32, @floatFromInt(i))), m.beds[0].level[0], 1e-6);
    }
    // The last bed was never tuned.
    try testing.expectEqual(0, m.beds[bed_count - 1].noise.y[0]);
    m.levels(0, @splat(.{ 0, 0 }));
    m.mix(&out);
    m.play(0, .{ .length = 0.2, .tone = 0.4, .pitch = @splat(100), .shape = .{ .swell = 0.5 } }, .at(0, 1));
    m.mix(out[0..9600]);
    m.muted.store(true, .monotonic);
    m.mix(out[9600..]);
    // A 100 Hz wave at this level moves by at most 0.0037 a frame.
    for (out[2..], out[0 .. out.len - 2]) |a, b| try testing.expect(@abs(a - b) < 0.006);
    try testing.expectEqual(0, energy(out[2 * 9000 ..])[0]);
}

test "a source on the move ends where it was sent, and its harmonics sound" {
    const m = try testMixer();
    defer testing.allocator.destroy(m);
    m.play(0, .{ .length = 1, .tone = 0.5, .pitch = @splat(200), .partials = .{ 0, 0.5, 0, 0, 0, 0 }, .shape = .{ .swell = 0.1 } }, .{ .gain = .{ 1, 0 }, .end = .{ 0, 1 } });
    var out: [2 * rate]f32 = undefined;
    m.mix(&out);
    const early = energy(out[2 * 4800 .. 2 * 9600]);
    const late = energy(out[2 * 38_400 .. 2 * 43_200]);
    try testing.expect(early[0] > 10 * early[1] and late[1] > 10 * late[0]);
    // 600 Hz bends the wave far more sharply than 200 Hz alone would.
    var bend: f32 = 0;
    for (out[4..9600], out[2..9598], out[0..9596]) |a, b, c| bend = @max(bend, @abs(a - 2 * b + c));
    const alone = 0.5 * std.math.pow(f32, std.math.tau * 200.0 / @as(comptime_float, rate), 2);
    try testing.expect(bend > 2 * alone);
}

test "a swell ends at nothing, not at NaN" {
    const s: Sound = .{ .length = 0.0856666714, .shape = .{ .swell = 1.4 } };
    try std.testing.expectEqual(@as(f32, 0), s.envelope(4112));
}

test "it never clips and stays finite, and gets its voices back" {
    const m = try testMixer();
    defer testing.allocator.destroy(m);
    m.levels(0, @splat(.{ 3, 3 }));
    var out: [2 * rate / 2]f32 = undefined;
    for (0..voice_count + 20) |_| m.play(0, knock, .at(0.3, 1));
    m.mix(&out);
    for (out) |x| try testing.expect(@abs(x) <= ceiling + 1e-6);
    try testing.expectEqual(20, m.dropped.raw);
    for (m.voices) |v| try testing.expectEqual(null, v.sound);
    m.play(0, knock, .at(0, 1));
    m.mix(out[0..320]);
    try testing.expect(m.voices[0].sound != null);
}

test "the same to the bit whatever the block, and an overfull queue drops the rest" {
    var out: [2][2 * 24_000]f32 = undefined;
    for (&out, [_]usize{ 2 * 24_000, 2 * 37 }) |*o, block| {
        const m = try testMixer();
        defer testing.allocator.destroy(m);
        for (0..40) |i| {
            m.levels(i * 480, @splat(.{ 0.01 * @as(f32, @floatFromInt(i % 7)), 0.02 }));
            var s = knock;
            s.after = 0.0007 * @as(f32, @floatFromInt(i));
            s.noise = 0.2;
            s.band = .of(900, 5000, -0.4);
            s.echoes = true;
            m.play(i * 480 + 100, s, .at(0.5, 0.3));
        }
        for (0..queue_length) |_| m.play(1 << 40, knock, .at(0, 1));
        try testing.expectEqual(80, m.dropped.raw);
        var rest: []f32 = o;
        while (rest.len > 0) {
            const n = @min(rest.len, block);
            m.mix(rest[0..n]);
            rest = rest[n..];
        }
    }
    try testing.expectEqualSlices(f32, &out[0], &out[1]);
    try testing.expect(energy(&out[0])[1] > 0.1);
}
