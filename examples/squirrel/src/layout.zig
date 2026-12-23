//! Where everything in the wood stands and what shape it has, for the tool that makes the meshes and for the squirrel
//! that climbs them: `distance` is what it clings to. Metres, y up; the home oak stands at the origin.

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
pub fn smooth(from: f32, to: f32, x: f32) f32 {
    const t = std.math.clamp((x - from) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}

/// The ground's height: small swells, a mound where the oak's roots lift it, and hills that close the view.
pub fn ground(x: f32, z: f32) f32 {
    const d = @sqrt(x * x + z * z);
    const swell = 0.034 * @sin(x * 1.7 + 0.8) * @cos(z * 1.3 - 0.4) + 0.022 * @sin(x * 3.1 - z * 2.3 + 1.1) + 0.011 * @sin(x * 6.3 + z * 5.1);
    const hills = smooth(6, 26, d) * (0.55 * @sin(x * 0.13 + 1) * @cos(z * 0.11) + 0.35 * @sin(x * 0.05 - z * 0.07));
    return swell * std.math.clamp(d / 1.2, 0, 1) + 0.075 * @exp(-@max(d - 0.38, 0) / 0.34) + hills + 14 * smooth(40, 150, d);
}

/// Every oak's trunk, before it is turned and scaled: its axis and its radius at height `y`, `turn` round it.
pub fn axis(y: f32) V {
    return .{ 0.030 * (@sin(0.55 * y + 0.4) - @sin(0.4)), y, 0.035 * (@sin(0.42 * y + 2) - @sin(2.0)) };
}
pub fn radius(y: f32, turn: f32) f32 {
    const roots = 0.20 * @exp(-@max(y, -0.1) / 0.22) * (0.75 + 0.35 * @cos(5 * turn + 1) + 0.2 * @cos(3 * turn));
    return 0.305 - 0.0065 * y - 0.17 * smooth(8, top, y) + roots;
}
pub const top = 14.5;

/// The hole in the home oak, on its +x side, and the room behind it.
pub const hole = struct {
    pub const y = 6.60;
    /// Its half width and half height.
    pub const size = 0.072;
    pub const room: V = axis(y) + V{ -0.01, -0.02, 0 };
    pub const room_size: V = .{ 0.19, 0.20, 0.19 };
};

/// The limb under the hole, `s` metres from the trunk's axis, and the neighbour's that ends across the gap from it.
pub const limb_start = 0.26;
pub const limb_end = 4.9;
pub fn limb(s: f32) V {
    const free = smooth(0.2, 1.5, s);
    return axis(hole.y) * V{ 1, 0, 1 } + V{ s, 6.40 + 0.07 * s + 0.055 * @sin(1.55 * s - 0.6) * free + 0.012 * @sin(5.1 * s), -0.10 * @sin(1.15 * s + 0.2) * free - 0.02 * @sin(3.7 * s) };
}
pub fn limbRadius(s: f32) f32 {
    var r = 0.084 * std.math.pow(f32, @max(1 - s / 5.35, 0), 0.72) + 0.035 * @exp(-std.math.pow(f32, (s - 0.24) / 0.1, 2));
    for ([_][2]f32{ .{ 1.15, 0.010 }, .{ 2.05, 0.008 }, .{ 2.95, 0.009 }, .{ 3.75, 0.006 } }) |knot| r += knot[1] * @exp(-std.math.pow(f32, (s - knot[0]) / 0.05, 2));
    return r;
}
pub const landing_start = 5.85;
pub const landing_length = 3.75;
pub fn landing(s: f32) V {
    return .{ landing_start + s, 6.05 + 0.10 * s + 0.03 * @sin(2.2 * s), 0.10 - 0.16 * @sin(0.9 * s + 0.3) - 0.015 * @sin(4.3 * s) };
}
pub fn landingRadius(s: f32) f32 {
    return 0.012 + 0.075 * std.math.pow(f32, @max(s, 0) / landing_length, 0.8);
}

pub const log = struct {
    pub const from: V = .{ 1.35, 0.10, -2.3 };
    pub const to: V = .{ 3.1, 0.13, -0.75 };
    pub const r = 0.13;
};

/// Where the acorn lies to begin with, past the log.
pub const acorn: V = .{ 3.15, 0, -2.0 };

pub const Tree = struct { x: f32, z: f32, turn: f32, scale: f32, kind: u8 };
pub const neighbour: Tree = .{ .x = landing_start + landing_length + 0.05, .z = 0.2, .turn = 0, .scale = 1, .kind = 0 };
/// The oaks around, the neighbour first.
pub const trees = blk: {
    @setEvalBranchQuota(4_000_000);
    var out: [300]Tree = undefined;
    out[0] = neighbour;
    var n = 1;
    var i = 0;
    while (n < out.len) : (i += 1) {
        // Evenly spread at random (Roberts 2018), thinner far off, where the hills hide the gaps.
        const u = @mod(0.5 + 0.7548776662 * @as(f64, i), 1);
        const v = @mod(0.5 + 0.5698402910 * @as(f64, i), 1);
        const far = 3.4 + 115 * u * (0.35 + 0.65 * u);
        const x = far * @cos(std.math.tau * v);
        const z = far * @sin(std.math.tau * v);
        // Clear of the limbs and of the run to the acorn.
        if (x > -1.5 and x < 11.5 and @abs(z) < 3.6) continue;
        const near = for (out[0..n]) |t| {
            const dx = t.x - x;
            const dz = t.z - z;
            if (dx * dx + dz * dz < 3.4 * 3.4) break true;
        } else false;
        if (near) continue;
        out[n] = .{ .x = @floatCast(x), .z = @floatCast(z), .turn = @floatCast(std.math.tau * @mod(7.31 * u + 3.17 * v, 1)), .scale = @floatCast(0.75 + 0.5 * @mod(13.7 * v, 1)), .kind = i % 3 };
        n += 1;
    }
    break :blk out;
};

fn trunk(p: V) f32 {
    const a = axis(p[1]);
    const x = p[0] - a[0];
    const z = p[2] - a[2];
    // The flare leans, so its distance is shorter than the way out from the axis.
    const lean: f32 = if (p[1] < 0.6) 0.75 else 1;
    return @max((@sqrt(x * x + z * z) - radius(p[1], std.math.atan2(z, x))) * lean, p[1] - top);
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

/// Metres from `p` to the nearest thing to cling to, below 0 inside it.
pub fn distance(p: V) f32 {
    var wood = trunk(p);
    // The room and its door are cut out of the oak before its limb joins it, whose top runs level with the door.
    const q = (p - hole.room) / hole.room_size;
    const door = @max(length(p * V{ 0, 1, 1 } - V{ 0, hole.y, axis(hole.y)[2] }) - hole.size, -p[0]);
    wood = @max(wood, -join((length(q) - 1) * 0.19, door, 0.06));
    // The lip grown round the door.
    const out = std.math.hypot(p[1] - hole.y, p[2] - axis(hole.y)[2]);
    wood = @min(wood, std.math.hypot(out - 0.098, p[0] - axis(hole.y)[0] - @sqrt(@max(square(radius(hole.y, 0)) - square(p[2] - axis(hole.y)[2]), 0))) - 0.024);
    wood = join(wood, tube(p, @max(p[0] - axis(hole.y)[0], limb_start), limb_end, limb, limbRadius), 0.02);
    wood = @min(wood, tube(p, p[0] - landing_start, landing_length, landing, landingRadius));
    for (trees) |t| {
        const dx = p[0] - t.x;
        const dz = p[2] - t.z;
        if (dx * dx + dz * dz > 1.5 * 1.5) continue;
        wood = join(wood, trunk(local(t, p)) * t.scale, 0.04);
    }
    const along = std.math.clamp(dot(p - log.from, log.to - log.from) / dot(log.to - log.from, log.to - log.from), 0, 1);
    wood = @min(wood, length(p - log.from - (log.to - log.from) * splat(along)) - log.r);
    return join(wood, (p[1] - ground(p[0], p[2])) * 0.95, 0.05);
}

/// `p` as `t`'s own mesh has it.
fn local(t: Tree, p: V) V {
    const x = p[0] - t.x;
    const z = p[2] - t.z;
    return V{ x * @cos(t.turn) - z * @sin(t.turn), p[1] - ground(t.x, t.z), x * @sin(t.turn) + z * @cos(t.turn) } / splat(t.scale);
}

/// The way straight off the surface near `p`.
pub fn normal(p: V) V {
    const e = 0.004;
    return unit(.{
        distance(p + V{ e, 0, 0 }) - distance(p - V{ e, 0, 0 }),
        distance(p + V{ 0, e, 0 }) - distance(p - V{ 0, e, 0 }),
        distance(p + V{ 0, 0, e }) - distance(p - V{ 0, 0, e }),
    });
}

test "the squirrel fits through its door, and the room behind it is hollow" {
    // From well inside to outside, along the door's middle, it never comes nearer than a paw's width to the wood.
    var x: f32 = 0;
    while (x < 0.5) : (x += 0.01) try std.testing.expect(distance(.{ x, hole.y, axis(hole.y)[2] }) > 0.045);
    try std.testing.expect(distance(.{ -0.25, hole.y, 0 }) < 0);
    try std.testing.expect(distance(.{ 0, 3, 0 }) < -0.2);
}

test "the limb is whole along its top, right up to the door" {
    var s: f32 = 0.35;
    while (s < limb_end) : (s += 0.05) try std.testing.expect(distance(limb(s) + V{ 0, limbRadius(s) - 0.01, 0 }) < 0);
}

test "the limbs join their trunks and leave a gap to leap" {
    try std.testing.expect(distance(limb(0.35)) < 0);
    try std.testing.expect(distance(landing(landing_length)) < 0);
    try std.testing.expect(distance(.{ (limb_end + landing_start) / 2.0, 6.5, 0 }) > 0.3);
}
