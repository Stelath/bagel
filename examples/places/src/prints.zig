//! Who walked the beach before: soles, bare feet and dogs' paws in the dry sand, in strides, most of them along the water.
const std = @import("std");
const bagel = @import("bagel");

const side = 128;
/// A stamp's length and width, metres.
const long = 0.42;
const wide = 0.24;
const kinds = enum { sole, bare, paw, worn };
const pi = std.math.pi;

pub fn press(app: *bagel.App, world: *const bagel.World, x: f32, z: f32, yaw: f32) !void {
    const a = app.allocator;
    const texels = try a.alloc(u8, 4 * side * side * std.enums.values(kinds).len);
    defer a.free(texels);
    draw(texels);
    var marks: std.ArrayList(bagel.Mark) = .empty;
    defer marks.deinit(a);
    var prng = std.Random.DefaultPrng.init(0x7072696e74);
    const rng = prng.random();
    for (0..260) |_| {
        const dog = rng.float(f32) < 0.12;
        const kind: kinds = if (dog) .paw else if (rng.float(f32) < 0.55) .bare else .sole;
        // Metres right of the camera and ahead; most keep near the water, and go up the beach or down it.
        var right = -10 + 34 * std.math.pow(f32, rng.float(f32), 1.6);
        var ahead = -15 + 130 * rng.float(f32);
        var way = (if (rng.boolean()) @as(f32, 0) else pi) + 0.35 * rng.floatNorm(f32);
        const size = (if (kind == .sole) @as(f32, 1.05) else 0.92) * (0.85 + 0.25 * rng.float(f32));
        const stride: f32 = if (dog) 0.36 else 0.62 + 0.16 * rng.float(f32);
        const depth = 0.006 + 0.012 * rng.float(f32);
        // The older ones have slumped and blown over.
        const age = rng.float(f32);
        for (0..20 + rng.uintLessThan(usize, 60)) |step| {
            way += 0.07 * rng.floatNorm(f32);
            ahead += stride * @cos(way);
            right += stride * @sin(way);
            const left = step % 2 == 0;
            const out: f32 = (if (left) @as(f32, -1) else 1) * (if (dog) @as(f32, 0.06) else 0.085);
            const r = right + out * @cos(way);
            const f = ahead - out * @sin(way);
            const px = x + f * @cos(yaw) - r * @sin(yaw);
            const pz = z + f * @sin(yaw) + r * @cos(yaw);
            // The last waves have wiped the sand below this smooth.
            if (world.ground.height(px, pz) < 0.33) continue;
            try marks.append(a, .{
                .x = px,
                .z = pz,
                .turn = yaw + way + (if (left) @as(f32, -0.1) else 0.1) + 0.05 * rng.floatNorm(f32),
                .long = long * size,
                .wide = if (left) -wide * size else wide * size,
                .depth = depth * (0.75 + 0.5 * rng.float(f32)) * (1 - 0.5 * age),
                .stamp = @backingInt(if (age > 0.6 and !dog) .worn else kind),
            });
        }
    }
    try app.drawMarks(marks.items, texels, side, 1.45);
}

fn draw(texels: []u8) void {
    for (std.enums.values(kinds), 0..) |kind, k| for (0..side) |j| for (0..side) |i| {
        const u = (@as(f32, @floatFromInt(i)) + 0.5) / side;
        const v = (@as(f32, @floatFromInt(j)) + 0.5) / side;
        // Metres along the foot, towards the toes, and across it, away from the other foot. Sand gives unevenly.
        const wobble = 0.004 * (lumps(u * 9, v * 5, 3) - 0.5) + 0.003 * (lumps(u * 25, v * 14, 4) - 0.5);
        const p = [2]f32{ (u - 0.5) * long + wobble, (v - 0.5) * wide + wobble };
        const s = shape(kind, p);
        const wall: f32 = if (kind == .worn) 0.03 else 0.010;
        const inside = smooth(wall * 0.5, -wall, s.out);
        // What it pushed aside stands round the edge, most behind the toes, and has fallen back in here and there.
        const ridge = smooth(-0.002, 0.008, s.out) * smooth(if (kind == .worn) 0.045 else 0.030, 0.010, s.out);
        const crumbs = lumps(u * 60, v * 34, 5);
        const edge = smooth(0, 0.06, @min(@min(u, 1 - u), @min(v, 1 - v)));
        const h = edge * (0.34 * ridge * (0.5 + crumbs) - inside * (s.deep + 0.14 * (crumbs - 0.5)));
        const loose = edge * std.math.clamp(ridge * smooth(0.3, 0.6, crumbs) + 0.55 * inside * smooth(0.56, 0.72, crumbs), 0, 1);
        texels[4 * ((k * side + j) * side + i) ..][0..4].* = .{ @intFromFloat(@round(128 + 127 * std.math.clamp(h, -1, 1))), @intFromFloat(@round(255 * loose)), 0, 255 };
    };
}

/// Metres outside the outline, negative within, and how deep it is there, 0 to 1.
fn shape(kind: kinds, p: [2]f32) struct { out: f32, deep: f32 } {
    switch (kind) {
        .sole, .worn => {
            const sole = @min(oval(p, 0.055, 0.004, 0.085, 0.047), @min(oval(p, -0.095, -0.002, 0.050, 0.036), oval(p, -0.02, 0.006, 0.075, 0.032)));
            // The heel and the ball bear the weight, the tread stands in bars.
            const tread: f32 = if (kind == .sole) 0.14 * @sin(p[0] * 2 * pi / 0.016 + 6 * @abs(p[1]) / 0.05) else 0;
            return .{ .out = sole, .deep = 0.72 + tread + 0.24 * smooth(0.02, 0.10, @abs(p[0] + 0.01)) };
        },
        .bare => {
            var out = @min(oval(p, 0.045, 0.000, 0.046, 0.044), oval(p, -0.090, 0.000, 0.034, 0.030));
            // Only the outer edge of the arch comes down.
            out = @min(out, oval(p, -0.025, 0.016, 0.075, 0.018));
            for ([_][4]f32{ .{ 0.112, -0.026, 0.015, 0.012 }, .{ 0.114, -0.004, 0.010, 0.008 }, .{ 0.108, 0.012, 0.009, 0.007 }, .{ 0.099, 0.026, 0.008, 0.007 }, .{ 0.087, 0.038, 0.008, 0.006 } }) |t| out = @min(out, oval(p, t[0], t[1], t[2], t[3]));
            return .{ .out = out, .deep = 0.62 + 0.38 * @max(smooth(-0.05, -0.10, p[0]), smooth(0.02, 0.07, p[0])) };
        },
        .paw => {
            var out = oval(p, -0.012, 0, 0.019, 0.024);
            for ([_][2]f32{ .{ 0.010, -0.027 }, .{ 0.030, -0.011 }, .{ 0.030, 0.011 }, .{ 0.010, 0.027 } }) |t| out = @min(out, oval(p, t[0], t[1], 0.012, 0.008));
            return .{ .out = out, .deep = 0.9 };
        },
    }
}

fn oval(p: [2]f32, x: f32, y: f32, a: f32, b: f32) f32 {
    return (std.math.hypot((p[0] - x) / a, (p[1] - y) / b) - 1) * @min(a, b);
}

/// 0 at `a`, 1 at `b`, whichever is the larger.
fn smooth(a: f32, b: f32, x: f32) f32 {
    const t = std.math.clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

fn lumps(x: f32, y: f32, seed: u32) f32 {
    const fx = x - @floor(x);
    const fy = y - @floor(y);
    const i: i32 = @intFromFloat(@floor(x));
    const j: i32 = @intFromFloat(@floor(y));
    const sx = fx * fx * (3 - 2 * fx);
    const sy = fy * fy * (3 - 2 * fy);
    return std.math.lerp(std.math.lerp(grain(i, j, seed), grain(i + 1, j, seed), sx), std.math.lerp(grain(i, j + 1, seed), grain(i + 1, j + 1, seed), sx), sy);
}

fn grain(i: i32, j: i32, seed: u32) f32 {
    const h = std.hash.int(@as(u64, @as(u32, @bitCast(i))) << 32 | (@as(u32, @bitCast(j)) ^ seed *% 0x9e3779b1));
    return @as(f32, @floatFromInt(h >> 44)) / 1048576;
}
