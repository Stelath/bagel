//! The paths falling water takes from a lip: down in a thread, loose once the thread tears, off the rock it strikes or
//! down its face, to the ground. A world's generator traces them once against what stands there (`trace`); the engine
//! then finds any drop at any time with no state (shaders/falls.slang), as every step of a path has a closed form.

const std = @import("std");

const Vec3 = @Vector(3, f32);
pub const gravity = 9.81;
/// Paths of one strand. A drop keeps to the one of its index.
pub const per_strand = 32;
const max_steps = 8;

/// One stretch of a path. With `drag`, the velocity tends to `drift` at that rate a second; without, it holds.
pub const Step = extern struct {
    at: [3]f32,
    /// Seconds after leaving the lip.
    start: f32 = never,
    velocity: [3]f32,
    drag: f32 = 0,
    /// On rock, the way its face looks.
    drift: [3]f32,
    kind: Kind = .thread,

    pub const Kind = enum(u32) { thread = 0, loose = 1, struck = 2, rock = 3 };
    const never = 1e9;
    const none: Step = .{ .at = @splat(0), .velocity = @splat(0), .drift = @splat(0) };

    pub fn place(s: Step, t: f32) Vec3 {
        const dt = t - s.start;
        const at: Vec3 = s.at;
        const v: Vec3 = s.velocity;
        if (s.drag <= 0) return at + v * splat(dt);
        const drift: Vec3 = s.drift;
        return at + drift * splat(dt) + (v - drift) * splat((1 - @exp(-s.drag * dt)) / s.drag);
    }

    pub fn speed(s: Step, t: f32) Vec3 {
        const v: Vec3 = s.velocity;
        if (s.drag <= 0) return v;
        const drift: Vec3 = s.drift;
        return drift + (v - drift) * splat(@exp(-s.drag * (t - s.start)));
    }
};

pub const Path = extern struct {
    /// Seconds until it lands.
    life: f32 = 0,
    /// The speed its drops would fall at in still air, m/s, which tells their size.
    terminal: f32,
    /// Which of the strand's ropes it leaves the lip in.
    thread: u32,
    /// Seconds until it first strikes something.
    strike: f32 = 0,
    steps: [max_steps]Step = @splat(.none),

    pub fn step(p: *const Path, t: f32) Step {
        var i: usize = 0;
        while (i + 1 < max_steps and p.steps[i + 1].start <= t) i += 1;
        return p.steps[i];
    }

    pub fn place(p: *const Path, t: f32) Vec3 {
        return p.step(t).place(t);
    }
};

pub const Paths = [per_strand]Path;

/// Where a line from one point to another first meets a surface, the share of it before that, and the way the surface
/// faces there, towards the line's start.
pub const Hit = struct { share: f32, normal: Vec3 };

pub const Lip = struct {
    from: Vec3,
    /// Metres a second as it leaves, level.
    velocity: Vec3,
    /// Metres across.
    width: f32,
    /// Metres a second it widens by.
    spread: f32,
    threads: u32,
};

/// Terminal speeds: water still in lumps, which goes with the air it pulls along, then ever finer drops. A drop of
/// diameter D mm falls at 9.65 - 10.3 exp(-0.6 D) m/s (Atlas 1973).
const lump = 13;
const terminals = [8]f32{ lump, 7.5, lump, 4.5, lump, 7.5, lump, 2.6 };

/// `surface.hit(from, to)` gives the first `Hit` between two points, or null.
pub fn trace(lip: Lip, random: std.Random, surface: anytype) Paths {
    var paths: Paths = undefined;
    const pace = length(lip.velocity);
    const out: Vec3 = if (pace > 1e-3) lip.velocity / splat(pace) else .{ 1, 0, 0 };
    const across: Vec3 = .{ -out[2], 0, out[0] };
    const threads = @max(lip.threads, 1);
    for (&paths, 0..) |*p, i| {
        // Paths of every size to each rope, whatever its count.
        const thread: u32 = @intCast((i / terminals.len + i) % threads);
        const side: f32 = if (threads > 1) (@as(f32, @floatFromInt(thread)) + 0.5) / @as(f32, @floatFromInt(threads)) * 2 - 1 else 0;
        p.* = .{ .terminal = terminals[i % terminals.len], .thread = thread };
        var s: Step = .{
            .at = lip.from + across * splat(0.35 * lip.width * side),
            .start = 0,
            .velocity = lip.velocity + across * splat(0.55 * lip.spread * side),
            // The air in a rope falls with it.
            .drag = gravity / @as(f32, lump),
            .drift = .{ 0, -lump - 4, 0 },
        };
        // One rope in three holds together for much of the way.
        const tear = 0.15 + 0.4 * random.float(f32) + @as(f32, if (thread % 3 == 1) 0.4 else 0);
        // Fine drops go with the wind the fall itself makes, out and down.
        const fine = 1 - p.terminal / lump;
        const wind = out * splat(0.5 * fine) + across * splat(0.5 * fine * (random.float(f32) * 2 - 1));
        const loose: Step = .{ .at = @splat(0), .velocity = @splat(0), .drag = gravity / p.terminal, .drift = wind + Vec3{ 0, -p.terminal - 4 * (1 - fine), 0 }, .kind = .loose };
        var n: usize = 0;
        while (true) {
            p.steps[n] = s;
            n += 1;
            const until = if (n == 1) tear else s.start + 12;
            const end = fall(s, until, surface);
            p.life = end.t;
            if (end.hit == null and n == 1) {
                s = next(loose, s, end.t);
                continue;
            }
            if (p.strike == 0) p.strike = end.t;
            // Room for one more fall after a run down the rock.
            const hit = end.hit orelse break;
            if (hit.normal[1] > 0.93 or n + 2 > max_steps) break;
            const v = s.speed(end.t);
            const into = @min(dot(v, hit.normal), 0);
            // Most of the speed into the rock is lost, and some of that along it.
            var off = (v - hit.normal * splat(into)) * splat(0.6) - hit.normal * splat(0.2 * into);
            var from = s.place(end.t) + hit.normal * splat(0.03);
            var t = end.t;
            if (random.float(f32) < 0.6 or n + 3 > max_steps) {
                const run = slide(from, off, hit.normal, surface);
                const pieces = @min(max_steps - 1 - n, @as(usize, @intFromFloat(@ceil(run.t / 0.25))), 3);
                for (0..pieces) |k| {
                    const a = run.count * k / pieces;
                    const b = run.count * (k + 1) / pieces;
                    if (b <= a) continue;
                    const dt = Run.every * @as(f32, @floatFromInt(b - a));
                    p.steps[n] = .{ .at = run.points[a], .start = t, .velocity = (run.points[b] - run.points[a]) / splat(dt), .drift = run.normals[(a + b) / 2], .kind = .rock };
                    n += 1;
                    t += dt;
                }
                p.life = t;
                if (run.landed or n >= max_steps) break;
                from = run.points[run.count];
                off = run.velocity;
            }
            s = .{ .at = from, .start = t, .velocity = off, .drag = @max(loose.drag, gravity / 6.0), .drift = loose.drift, .kind = .struck };
        }
    }
    return paths;
}

fn next(like: Step, s: Step, t: f32) Step {
    var n = like;
    n.at = s.place(t);
    n.velocity = s.speed(t);
    n.start = t;
    return n;
}

fn fall(s: Step, until: f32, surface: anytype) struct { t: f32, hit: ?Hit } {
    const dt = 0.01;
    var t = s.start;
    var p: Vec3 = s.at;
    while (t < until) {
        const to = @min(t + dt, until);
        const q = s.place(to);
        if (surface.hit(p, q)) |h| return .{ .t = t + (to - t) * h.share, .hit = h };
        p = q;
        t = to;
    }
    return .{ .t = until, .hit = null };
}

const Run = struct {
    points: [longest + 1]Vec3,
    normals: [longest + 1]Vec3,
    count: usize = 0,
    t: f32 = 0,
    velocity: Vec3 = @splat(0),
    landed: bool = false,

    const every = 0.02;
    const longest = 200;
};

/// Down a face from `from` until it turns under, or levels out and the water stands.
fn slide(from: Vec3, velocity: Vec3, normal: Vec3, surface: anytype) Run {
    var r: Run = .{ .points = undefined, .normals = undefined, .velocity = velocity };
    r.points[0] = from;
    r.normals[0] = normal;
    var n = normal;
    while (r.count < Run.longest) {
        const down = Vec3{ 0, -1, 0 } + n * splat(n[1]);
        // A film on a steep face runs at some 3 m/s.
        r.velocity += (down * splat(3) - r.velocity) * splat(Run.every * 5);
        r.velocity -= n * splat(dot(r.velocity, n));
        const to = r.points[r.count] + r.velocity * splat(Run.every);
        const probe = n * splat(0.2);
        const h = surface.hit(to + probe, to - probe) orelse break;
        r.count += 1;
        r.points[r.count] = to + probe - probe * splat(2 * h.share) + h.normal * splat(0.02);
        n += (h.normal - n) * splat(0.3);
        n /= splat(@max(length(n), 1e-3));
        r.normals[r.count] = n;
        r.t += Run.every;
        if (n[1] < -0.3) break;
        if (n[1] > 0.97) {
            r.landed = true;
            break;
        }
    }
    return r;
}

fn splat(x: f32) Vec3 {
    return @splat(x);
}
fn dot(a: Vec3, b: Vec3) f32 {
    return @reduce(.Add, a * b);
}
fn length(a: Vec3) f32 {
    return @sqrt(dot(a, a));
}

test "water keeps above the ground and off a spur, lands on the ground, and fine drops are the last down" {
    // Level ground at 0, and under the fall a spur that slopes from height 6 at the wall to the ground 3 m out.
    const Spur = struct {
        fn over(p: Vec3) f32 {
            return p[1] - @max(0, 6 - 2 * p[0]);
        }
        pub fn hit(_: @This(), a: Vec3, b: Vec3) ?Hit {
            const from = over(a);
            const to = over(b);
            if (from < 0 or to >= 0) return null;
            const at = a + (b - a) * splat(from / (from - to));
            return .{ .share = from / (from - to), .normal = if (at[0] < 3) .{ 0.8944, 0.4472, 0 } else .{ 0, 1, 0 } };
        }
    };
    var rng = std.Random.DefaultPrng.init(1);
    const paths = trace(.{ .from = .{ 0, 10, 0 }, .velocity = .{ 0.8, 0, 0 }, .width = 0.4, .spread = 0.4, .threads = 4 }, rng.random(), Spur{});
    var ran = false;
    for (&paths) |*p| {
        try std.testing.expect(p.strike > 0.5 and p.strike < p.life);
        var t: f32 = 0;
        while (t < p.life) : (t += 0.01) {
            try std.testing.expect(Spur.over(p.place(t)) > -0.05);
            ran = ran or p.step(t).kind == .rock;
        }
        try std.testing.expect(@abs(p.place(p.life)[1]) < 0.3);
    }
    try std.testing.expect(ran);
    // No spur: 10 m of air tells the sizes apart.
    const Flat = struct {
        pub fn hit(_: @This(), a: Vec3, b: Vec3) ?Hit {
            return if (b[1] < 0) .{ .share = a[1] / (a[1] - b[1]), .normal = .{ 0, 1, 0 } } else null;
        }
    };
    const free = trace(.{ .from = .{ 0, 10, 0 }, .velocity = .{ 0.8, 0, 0 }, .width = 0.4, .spread = 0.4, .threads = 4 }, rng.random(), Flat{});
    try std.testing.expect(free[0].life > 1.4 and free[0].life < 1.8);
    try std.testing.expect(free[7].life > 1.6 * free[0].life);
}
