const std = @import("std");
const Ground = @import("world_format").Ground;
const air = @import("air.zig");
const smooth = air.smooth;
const lerp = std.math.lerp;

pub const Sea = struct {
    level: f32 = 0,
    swell: f32,
    period: f32 = 5,
};

pub const Shore = struct {
    at: [2]f32,
    out: [2]f32,
    length: f32,
    depth: [reach]f32,
    arrival: [reach]f32,
    early: [reach]f32,

    const reach = 40;
};

const gravity = 9.81;

const trains = [_][4]f32{
    .{ 1, 0.24, 0.1, -0.09 },     .{ 1.1875, 0.21, -0.15, 0.2 }, .{ 0.875, 0.19, 0.04, 0.24 },
    .{ 1.4375, 0.17, 0.2, 0.38 }, .{ 1.75, 0.14, -0.2, -0.46 },  .{ 2.1875, 0.1, 0.1, -0.6 },
};

pub fn swellAt(sea: Sea, seconds: f64, x: f32, z: f32, arrival: f32, early: f32) [2]f32 {
    const s = (@mod(seconds, 4096 * @as(f64, sea.period)) + arrival) / sea.period + early;
    var out: [2]f32 = .{ 0, 0 };
    for (trains) |t| {
        const round: f32 = @floatCast(@mod(t[0] * s, 1));
        const turn = 2 * std.math.pi * round + t[2] * x + t[3] * z;
        out[0] += t[1] * @cos(turn);
        out[1] -= t[1] * @sin(turn) * 2 * std.math.pi * t[0] / sea.period;
    }
    return out;
}

fn earlyAt(x: f32, z: f32) f32 {
    return 0.35 * air.field(x / 19, z / 19, 1024, 71);
}

pub fn speed(depth: f32) f32 {
    const d = std.math.clamp(depth, 0.06, 2.5);
    return @sqrt(gravity * (d + @min(0.2, 0.7 * d)));
}

pub const Breaker = struct {
    out: f32,
    height: f32,
    loss: f32,
    fall: f32,
};

pub fn breakers(s: *const Shore, sea: Sea, seconds: f64, into: *[4]Breaker) usize {
    var count: usize = 0;
    var last: [2]f32 = .{ 0, 0 };
    for (s.depth, s.arrival, s.early, 0..) |depth_, arrival, early, i| {
        if (arrival > 40 or count == into.len) break;
        const x: f32 = @floatFromInt(i);
        const wave = swellAt(sea, seconds, s.at[0] + s.out[0] * x, s.at[1] + s.out[1] * x, arrival, early);
        defer last = wave;
        if (i == 0 or last[1] < 0 or wave[1] >= 0) continue;
        const depth = @max(depth_, 0.01);
        const grown = sea.swell * smooth(40, 14, arrival) * std.math.pow(f32, 2 / @max(depth, 0.05), 0.25);
        const top = grown * @max(wave[0], last[0]);
        const h = @min(top * (1 + 0.8 * top / @max(grown, 1e-3)), 0.6 * depth);
        const broken = smooth(0.35, 0.65, h / depth);
        if (broken == 0) continue;
        const t = last[1] / @max(last[1] - wave[1], 1e-6);
        into[count] = .{ .out = x - 1 + t, .height = h, .loss = broken * h * h * h / (depth * depth) * @sqrt(gravity * (depth + h)), .fall = 4 * broken * (1 - broken) };
        count += 1;
    }
    return count;
}

pub const Wash = struct {
    edge: f32,
    high: f32,
    up: f32,
    back: f32,
};

pub fn wash(sea: Sea, seconds: f64, x: f32, z: f32) Wash {
    const most = 0.6 * sea.swell;
    const early = earlyAt(x, z);
    var o: Wash = .{ .edge = 0, .high = 0, .up = 0, .back = 0 };
    for (0..8) |k| {
        const ago = 0.25 * @as(f32, @floatFromInt(7 - k)) * sea.period;
        const wave = swellAt(sea, seconds, x, z, -ago - 0.12 * sea.period, early);
        const to = most * (0.35 + 1.1 * wave[0]);
        const drained = o.edge - 0.35 * most;
        o.up = if (to > drained) std.math.clamp(wave[1] * sea.period / 4, 0, 1) else 0;
        o.edge = @max(to, drained, 0);
        o.high = @max(o.high, o.edge);
    }
    const down = 1 - o.edge / @max(o.high, 1e-4);
    if (o.up == 0) o.back = smooth(0, 0.25, down) * (1 - down) * (1 - down) * 2.2;
    return o;
}

pub fn shores(allocator: std.mem.Allocator, ground: Ground, level: f32, spacing: f32) ![]const Shore {
    var out: std.ArrayList(Shore) = .empty;
    errdefer out.deinit(allocator);
    const side: usize = @intFromFloat(ground.spacing * @as(f32, @floatFromInt(ground.n - 1)) / spacing);
    for (0..side) |k| for (0..side) |i| {
        const x = ground.origin + spacing * @as(f32, @floatFromInt(i));
        const z = ground.origin + spacing * @as(f32, @floatFromInt(k));
        const corners = [4][2]f32{ .{ x, z }, .{ x + spacing, z }, .{ x + spacing, z + spacing }, .{ x, z + spacing } };
        var h: [4]f32 = undefined;
        for (&h, corners) |*v, c| v.* = ground.height(c[0], c[1]) - level;
        var ends: [4][2]f32 = undefined;
        var count: usize = 0;
        var sum: [2]f32 = .{ 0, 0 };
        for (0..4) |a| {
            const b = (a + 1) % 4;
            for (&sum, corners[a], [2]f32{ x + spacing / 2, z + spacing / 2 }) |*o, c, m| o.* -= h[a] * (c - m);
            if ((h[a] > 0) == (h[b] > 0)) continue;
            const t = h[a] / (h[a] - h[b]);
            ends[count] = .{ lerp(corners[a][0], corners[b][0], t), lerp(corners[a][1], corners[b][1], t) };
            count += 1;
        }
        const fall = std.math.hypot(sum[0], sum[1]);
        if (count != 2 or fall == 0) continue;
        var s: Shore = .{
            .at = .{ (ends[0][0] + ends[1][0]) / 2, (ends[0][1] + ends[1][1]) / 2 },
            .out = .{ sum[0] / fall, sum[1] / fall },
            .length = std.math.hypot(ends[0][0] - ends[1][0], ends[0][1] - ends[1][1]),
            .depth = undefined,
            .arrival = undefined,
            .early = undefined,
        };
        var time: f32 = 0;
        for (&s.depth, &s.arrival, &s.early, 0..) |*depth, *arrival, *early, m| {
            const px = s.at[0] + s.out[0] * @as(f32, @floatFromInt(m));
            const pz = s.at[1] + s.out[1] * @as(f32, @floatFromInt(m));
            depth.* = @max(level - ground.height(px, pz), 0);
            if (m > 0) time += 1 / speed((s.depth[m - 1] + depth.*) / 2);
            if (m > 1 and depth.* == 0) time = 1000;
            arrival.* = time;
            early.* = earlyAt(px, pz);
        }
        try out.append(allocator, s);
    };
    return out.toOwnedSlice(allocator);
}

const testing = std.testing;

test "a shore is found with the sea on its sea side, and waves of many heights come in to break near it and run up" {
    const n = 101;
    const h = try testing.allocator.alloc(f32, n * n);
    defer testing.allocator.free(h);
    for (h, 0..) |*v, i| v.* = 0.035 * (@as(f32, @floatFromInt(i % n)) - 50.3);
    const all = try shores(testing.allocator, .{ .n = n, .spacing = 1, .origin = 0, .h = h }, 0, 4);
    defer testing.allocator.free(all);
    try testing.expectEqual(25, all.len);
    var length: f32 = 0;
    for (all) |s| {
        length += s.length;
        try testing.expectApproxEqAbs(50.3, s.at[0], 0.05);
        try testing.expect(s.out[0] < -0.999);
    }
    try testing.expectApproxEqRel(100, length, 1e-3);

    const sea: Sea = .{ .swell = 0.22, .period = 4.6 };
    const s = &all[9];
    var before = wash(sea, 1000, s.at[0], s.at[1]);
    var nearest: f32 = 100;
    var was: f32 = 100;
    var waves: usize = 0;
    var heights: [2]f32 = .{ 1, 0 };
    var up: f32 = 0;
    var back: f32 = 0;
    for (1..60 * 92) |i| {
        const t = 1000 + @as(f64, @floatFromInt(i)) / 60;
        const w = wash(sea, t, s.at[0], s.at[1]);
        try testing.expect(w.edge >= 0 and w.edge <= w.high and w.high < 0.9 * sea.swell);
        try testing.expect(@abs(w.edge - before.edge) < 0.02);
        before = w;
        up = @max(up, w.up);
        back = @max(back, w.back);
        var b: [4]Breaker = undefined;
        const count = breakers(s, sea, t, &b);
        for (b[0..count]) |x| {
            try testing.expect(x.height < 0.6 and x.loss > 0 and x.out < 35);
            heights = .{ @min(heights[0], x.height), @max(heights[1], x.height) };
        }
        nearest = if (count > 0) b[0].out else 100;
        if (nearest > was + 1) waves += 1;
        was = nearest;
    }
    try testing.expect(waves >= 14 and waves <= 40);
    try testing.expect(heights[1] > 2 * heights[0] and up > 0.7 and back > 0.5);
}
