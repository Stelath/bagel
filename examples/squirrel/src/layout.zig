const std = @import("std");
pub const V = @Vector(3, f32);

pub fn splat(x: f32) V {
    return @splat(x);
}
pub fn dot(a: V, b: V) f32 {
    return @reduce(.Add, a * b);
}
pub fn length(a: V) f32 {
    return @sqrt(dot(a, a));
}
pub fn unit(a: V) V {
    return a / splat(@max(length(a), 1e-9));
}
pub fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
pub fn turned(v: V, a: V, b: V) V {
    const k = cross(a, b);
    return v + cross(k, v) + cross(k, cross(k, v)) / splat(@max(1 + dot(a, b), 0.1));
}
pub fn smooth(from: f32, to: f32, x: f32) f32 {
    const t = std.math.clamp((x - from) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}

pub fn ground(x: f32, z: f32) f32 {
    const d = @sqrt(x * x + z * z);
    const swell = 0.034 * @sin(x * 1.7 + 0.8) * @cos(z * 1.3 - 0.4) + 0.022 * @sin(x * 3.1 - z * 2.3 + 1.1) + 0.011 * @sin(x * 6.3 + z * 5.1);
    const hills = smooth(6, 26, d) * (0.55 * @sin(x * 0.13 + 1) * @cos(z * 0.11) + 0.35 * @sin(x * 0.05 - z * 0.07));
    return swell * std.math.clamp(d / 1.2, 0, 1) + 0.075 * @exp(-@max(d - 0.38, 0) / 0.34) + hills + 14 * smooth(40, 150, d);
}

pub fn axis(y: f32) V {
    return .{ 0.030 * (@sin(0.55 * y + 0.4) - @sin(0.4)), y, 0.035 * (@sin(0.42 * y + 2) - @sin(2.0)) };
}
pub fn radius(y: f32, turn: f32) f32 {
    const roots = 0.20 * @exp(-@max(y, -0.1) / 0.22) * (0.75 + 0.35 * @cos(5 * turn + 1) + 0.2 * @cos(3 * turn));
    return 0.305 - 0.0065 * y - 0.17 * smooth(8, top, y) + roots;
}
pub const top = 14.5;

pub const hole = struct {
    pub const y = 6.565;
    pub const size = 0.060;
    pub const narrow = 1.2;
    pub const room: V = axis(y) + V{ 0.085, 0.045, 0 };
    pub const room_size: V = .{ 0.165, 0.155, 0.130 };
};

pub const limb_start = 0.26;
pub const limb_end = 4.75;
pub fn limb(s: f32) V {
    const free = smooth(0.2, 1.5, s);
    return axis(hole.y) * V{ 1, 0, 1 } + V{ s, 6.40 + 0.07 * s + 0.055 * @sin(1.55 * s - 0.6) * free + 0.012 * @sin(5.1 * s), -0.10 * @sin(1.15 * s + 0.2) * free - 0.02 * @sin(3.7 * s) };
}
pub fn limbRadius(s: f32) f32 {
    var r = 0.084 * std.math.pow(f32, @max(1 - s / 5.35, 0), 0.72) + 0.006 * @exp(-std.math.pow(f32, (s - 0.24) / 0.1, 2));
    for ([_][2]f32{ .{ 1.15, 0.010 }, .{ 2.05, 0.008 }, .{ 2.95, 0.009 }, .{ 3.75, 0.006 } }) |knot| r += knot[1] * @exp(-std.math.pow(f32, (s - knot[0]) / 0.05, 2));
    return r;
}
pub const landing_start = 6.55;
pub const landing_length = 3.4;
pub fn landing(s: f32) V {
    return .{ landing_start + s, 6.02 + 0.10 * s + 0.03 * @sin(2.2 * s), 0.10 - 0.16 * @sin(0.9 * s + 0.3) - 0.015 * @sin(4.3 * s) };
}
pub fn landingRadius(s: f32) f32 {
    return 0.012 + 0.050 * std.math.pow(f32, @max(s, 0) / landing_length, 0.7);
}

pub const path_start: V = .{ 0.62, 0, -0.40 };
pub const acorn: V = .{ 2.78, 0, -1.92 };
pub const path_way = unit(acorn - path_start);
pub const acorn_run = length(acorn - path_start);
pub fn beside(along: f32, left: f32) V {
    return path_start + path_way * splat(along) + V{ path_way[2], 0, -path_way[0] } * splat(left);
}
pub fn offPath(x: f32, z: f32) f32 {
    const p = V{ x, 0, z } - path_start;
    const along = std.math.clamp(dot(p, path_way), 0, 1.22 * length(acorn - path_start));
    return length(p - path_way * splat(along));
}

pub const log = struct {
    pub const from: V = .{ 2.395, 0.085, 0.44 };
    pub const to: V = .{ 1.660, 0.030, -1.30 };
    pub const r = 0.034;
};

pub const sun: V = unit(.{ 0.730, 0.454, -0.511 });

pub const Tree = struct { x: f32, z: f32, turn: f32, scale: f32, kind: u8 };
pub const girths = [_]f32{ 0.92, 0.86, 0.66, 0.5 };
pub const neighbour: Tree = .{ .x = 10.12, .z = 0.12, .turn = 0, .scale = 1, .kind = 0 };

pub fn open(x: f32, z: f32, room: f32, tall: f32) bool {
    if (x > -0.4 - room and x < 10.2 + room and @abs(z) < room) return false;
    if (x > -0.4 - room and x < 4 + room and z < 1 and z > -3 - room) return false;
    for ([_][4]f32{ .{ 0, 0, 0.20, 6.6 }, .{ 5, 0, 0.20, 6.6 }, .{ 8, 0, 0.16, 6.2 }, .{ acorn[0], acorn[2], 0.14, 0 } }) |from| {
        const dx = x - from[0];
        const dz = z - from[1];
        const along = (dx * sun[0] + dz * sun[2]) / std.math.hypot(sun[0], sun[2]);
        const across = @abs(dx * sun[2] - dz * sun[0]) / std.math.hypot(sun[0], sun[2]);
        const far = (tall - from[3]) * std.math.hypot(sun[0], sun[2]) / sun[1];
        if (along > 0 and along < far and across < 0.4 * room + from[2] * along) return false;
    }
    return true;
}

pub fn shade(p: V) f32 {
    var least: f32 = 1e9;
    for ([_][2]V{ .{ hole.room, limb(limb_end) }, .{ landing(0), landing(3) }, .{ acorn + V{ -0.5, 0, 0.3 }, acorn + V{ 0.4, 0, -0.4 } } }) |run| {
        const a = p - run[0] - sun * splat(dot(p - run[0], sun));
        const b = run[1] - run[0] - sun * splat(dot(run[1] - run[0], sun));
        const near = std.math.clamp(dot(a, b) / dot(b, b), 0, 1);
        if (dot(p - run[0], sun) > 0.3) least = @min(least, length(a - b * splat(near)));
    }
    return least;
}

pub const near_wood = 42;
pub const trees = blk: {
    @setEvalBranchQuota(2_000_000);
    var out: [96]Tree = undefined;
    out[0] = neighbour;
    var n = 1;
    var seed: std.Random.SplitMix64 = .init(3);
    while (n < out.len) {
        var u: [4]f32 = undefined;
        for (&u) |*v| v.* = @as(f32, @floatFromInt(seed.next() >> 40)) / (1 << 24);
        const far = near_wood * @sqrt(u[0]);
        const x = far * @cos(std.math.tau * u[1]);
        const z = far * @sin(std.math.tau * u[1]);
        if (!open(x, z, 2.4, 16)) continue;
        const crowded = for (out[0..n]) |t| {
            const dx = t.x - x;
            const dz = t.z - z;
            if (dx * dx + dz * dz < 3.2 * 3.2) break true;
        } else false;
        if (crowded) continue;
        out[n] = .{ .x = x, .z = z, .turn = std.math.tau * u[2], .scale = 0.85 + 0.4 * u[3], .kind = 1 + n % 3 };
        n += 1;
    }
    break :blk out;
};

fn trunk(p: V, girth: f32) f32 {
    const a = axis(p[1]);
    const x = p[0] - a[0];
    const z = p[2] - a[2];
    const lean = 0.75 + 0.25 * smooth(0.6, 1, p[1]);
    return @max((@sqrt(x * x + z * z) - girth * radius(p[1], std.math.atan2(z, x))) * lean, p[1] - top);
}

fn tube(p: V, s: f32, end: f32, comptime at: fn (f32) V, comptime r: fn (f32) f32) f32 {
    const t = std.math.clamp(s, 0, end);
    return length(p - at(t)) - r(t);
}

fn square(a: f32) f32 {
    return a * a;
}

fn join(a: f32, b: f32, k: f32) f32 {
    const h = @max(k - @abs(a - b), 0) / k;
    return @min(a, b) - h * h * k * 0.25;
}

pub fn moss(p: V, n: V) f32 {
    const at: [2]f32 = if (p[1] < 5) .{ if (p[0] * p[0] + p[2] * p[2] < 1) @as(f32, 0.10) else -0.40, 1 } else if (p[0] < 5.5) .{ 0.42 - 0.055 * p[0], 0.85 } else .{ 0.02, 1 };
    const q = p * V{ 1, 1, 1.6 };
    const cover = smooth(0.28, 0.62, 0.45 * at[1] * n[1] + 0.34 * waves(q * splat(13)) + 0.26 * waves(q * splat(52)) + at[0]);
    if (cover == 0) return 0;
    return cover * (0.002 + 0.009 * smooth(-0.6, 0.8, waves(q * splat(85))));
}

fn waves(p: V) f32 {
    const q = p + sin(V{ p[1], p[2], p[0] } * splat(0.63) + V{ 1.1, 2.7, 0.4 }) * splat(1.4);
    const s = sin(q + V{ 0.3, 1.9, 4.1 }) + sin(V{ q[2], q[0], q[1] } * splat(1.37) + V{ 2.2, 0.7, 5.3 });
    return 0.36 * (s[0] + s[1] + s[2]);
}
fn sin(p: V) V {
    return @sin(p);
}

/// After the film's `nz2`.
pub fn mossy(x: f32, z: f32) f32 {
    var sum: f32 = 0.5;
    for ([_]V{ .{ 0.5379, 4.7327, 5.0320 }, .{ 3.6560, 3.8695, 2.7200 }, .{ 3.0084, 4.2664, 4.6131 }, .{ 0.7139, 5.6669, 3.2451 }, .{ 2.7043, 6.8501, 4.6336 }, .{ 6.0054, 5.0194, 4.0729 }, .{ 4.3722, 5.0710, 0.0094 } }) |w| {
        const a = x * @cos(w[0]) - z * @sin(w[0]);
        const b = -z * @cos(w[0]) - x * @sin(w[0]);
        sum += @sin(a * w[1] + w[2] + 1.3 * @sin(0.6 * b * w[1] + 2 * w[2])) / 9;
    }
    for ([_][3]f32{ .{ acorn_run - 0.02, 0.105, 0.080 }, .{ acorn_run - 0.13, 0.110, 0.085 }, .{ acorn_run - 0.10, 0.045, 0.048 }, .{ acorn_run + 0.05, 0.045, 0.034 }, .{ acorn_run - 0.075, -0.100, 0.050 } }) |patch| {
        const p = beside(patch[0], patch[1]);
        sum = @max(sum, 0.77 - 0.09 * std.math.hypot(p[0] - x, p[2] - z) / patch[2]);
    }
    return smooth(0.60, 0.73, sum);
}

pub const fallen = [_]u8{ 2, 2, 3, 3, 3, 4, 4, 4, 4, 4, 4, 5, 5, 5, 5, 5, 5, 5, 6, 6, 6, 6, 6, 7, 7, 7, 7 };

pub fn distance(p: V) f32 {
    var wood = trunk(p, 1);
    const q = (p - hole.room) / hole.room_size;
    const out = std.math.hypot(p[1] - hole.y, hole.narrow * (p[2] - axis(hole.y)[2]));
    const door = @max(out - hole.size, -p[0]);
    wood = @max(wood, -join((length(q) - 1) * 0.13, door, 0.05));
    wood = @min(wood, std.math.hypot(out - hole.size - 0.022, p[0] - axis(hole.y)[0] - @sqrt(@max(square(radius(hole.y, 0)) - square(p[2] - axis(hole.y)[2]), 0))) - 0.024);
    wood = join(wood, tube(p, @max(p[0] - axis(hole.y)[0], limb_start), limb_end, limb, limbRadius), 0.02);
    wood = @min(wood, tube(p, p[0] - landing_start, landing_length, landing, landingRadius));
    for (trees) |t| {
        const dx = p[0] - t.x;
        const dz = p[2] - t.z;
        if (dx * dx + dz * dz > 1.5 * 1.5) continue;
        wood = join(wood, trunk(local(t, p), girths[t.kind]) * t.scale, 0.04);
    }
    const along = std.math.clamp(dot(p - log.from, log.to - log.from) / dot(log.to - log.from, log.to - log.from), 0, 1);
    wood = @min(wood, length(p - log.from - (log.to - log.from) * splat(along)) - log.r);
    return join(wood, (p[1] - ground(p[0], p[2])) * 0.95, 0.05);
}

fn local(t: Tree, p: V) V {
    const x = p[0] - t.x;
    const z = p[2] - t.z;
    return V{ x * @cos(t.turn) - z * @sin(t.turn), p[1] - ground(t.x, t.z), x * @sin(t.turn) + z * @cos(t.turn) } / splat(t.scale);
}

pub fn normal(p: V) V {
    return facing(p, 0.004);
}

pub fn facing(p: V, e: f32) V {
    return unit(.{
        distance(p + V{ e, 0, 0 }) - distance(p - V{ e, 0, 0 }),
        distance(p + V{ 0, e, 0 }) - distance(p - V{ 0, e, 0 }),
        distance(p + V{ 0, 0, e }) - distance(p - V{ 0, 0, e }),
    });
}

test "the squirrel fits through its door, and the room behind it is hollow" {
    var x: f32 = 0;
    while (x < 0.5) : (x += 0.01) try std.testing.expect(distance(.{ x, hole.y, axis(hole.y)[2] }) > 0.04);
    try std.testing.expect(distance(.{ -0.25, hole.y, 0 }) < 0);
    try std.testing.expect(distance(.{ 0, 3, 0 }) < -0.2);
}

test "the limb is whole along its top, right up to the door" {
    var s: f32 = 0.35;
    while (s < limb_end) : (s += 0.05) try std.testing.expect(distance(limb(s) + V{ 0, limbRadius(s) - 0.01, 0 }) < 0);
}

test "the sun reaches the limb, the landing and the acorn past every trunk" {
    for ([_]V{ limb(1) + V{ 0, 0.12, 0 }, limb(3) + V{ 0, 0.12, 0 }, limb(4.6) + V{ 0, 0.12, 0 }, landing(1) + V{ 0, 0.12, 0 }, acorn + V{ 0, 0.1, 0 } }) |from| {
        var t: f32 = 0.05;
        while (t < 45) : (t += 0.05) try std.testing.expect(distance(from + sun * splat(t)) > 0);
    }
}

test "the limbs join their trunks and leave a gap to leap" {
    try std.testing.expect(distance(limb(0.35)) < 0);
    try std.testing.expect(distance(landing(landing_length)) < 0);
    try std.testing.expect(distance(.{ (limb_end + landing_start) / 2.0, 6.5, 0 }) > 0.3);
}
