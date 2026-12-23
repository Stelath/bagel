//! What waves do on a shore, for the ear: where along it they break and how hard, and how far the last one has run up
//! the sand, at the moments the sea is drawn doing so.

const std = @import("std");
const Ground = @import("world_format").Ground;
const air = @import("air.zig");
const smooth = air.smooth;
const lerp = std.math.lerp;

/// The sea a game draws.
pub const Sea = struct {
    /// World height of the still water.
    level: f32 = 0,
    /// The waves that run in: metres high two metres deep where their trains agree, and seconds apart.
    swell: f32,
    period: f32 = 5,
};

/// A stretch of the still water's edge.
pub const Shore = struct {
    /// Its middle, x and z, and the way out to sea.
    at: [2]f32,
    out: [2]f32,
    /// Metres of shore it stands for.
    length: f32,
    /// Each metre out from the edge: the depth, the seconds a wave takes from there to the edge, and how much of a
    /// period early or late waves come there.
    depth: [reach]f32,
    arrival: [reach]f32,
    early: [reach]f32,

    const reach = 40;
};

const gravity = 9.81;

/// The wave trains that make the swell: waves a period, height, and the wave number along x and z. `TRAIN` of
/// shaders/seawaves.slang, and what follows is `swellAt` there: change them together, or waves are heard when they are not
/// seen.
const trains = [_][4]f32{
    .{ 1, 0.26, 0.11, -0.07 },    .{ 1.1875, 0.22, -0.19, 0.12 }, .{ 0.875, 0.19, 0.04, 0.21 },
    .{ 1.4375, 0.16, 0.27, 0.2 }, .{ 1.75, 0.13, -0.3, -0.26 },   .{ 2.1875, 0.1, 0.16, -0.46 },
};

/// The swell at x, z, `arrival` seconds before the shore, to `Sea.swell`: its height, and how fast it rises, per second.
/// `early` is `earlyAt` there.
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

/// How fast a wave a hand high runs in over water `depth` metres deep: the higher for its depth the faster than sqrt(g d).
pub fn speed(depth: f32) f32 {
    const d = std.math.clamp(depth, 0.06, 2.5); // `LIVE_DEEPEST` of shaders/live.slang
    return @sqrt(gravity * (d + @min(0.2, 0.7 * d)));
}

/// A wave of a stretch, breaking.
pub const Breaker = struct {
    /// Metres out from the still water's edge.
    out: f32,
    /// Its height over the water before it, metres.
    height: f32,
    /// What it loses to foam and noise, metres of height cubed a second for each metre of shore: a bore's loss.
    loss: f32,
    /// How much of it is just now falling over, 0 to 1.
    fall: f32,
};

/// The waves breaking on `s`, the nearest to the shore first; how many of `into` they fill: the crests along the line out to
/// sea, as high as `shoreWave` there has them.
pub fn breakers(s: *const Shore, sea: Sea, seconds: f64, into: *[4]Breaker) usize {
    var count: usize = 0;
    var last: [2]f32 = .{ 0, 0 };
    for (s.depth, s.arrival, s.early, 0..) |depth_, arrival, early, i| {
        if (arrival > 40 or count == into.len) break;
        const x: f32 = @floatFromInt(i);
        const wave = swellAt(sea, seconds, s.at[0] + s.out[0] * x, s.at[1] + s.out[1] * x, arrival, early);
        defer last = wave;
        // Landward of a crest the water still rises, and past it it falls again.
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

/// The last wave on the sand at the still water's edge.
pub const Wash = struct {
    /// Metres over the still water it reaches now, and at its highest.
    edge: f32,
    high: f32,
    /// How fast it is running up, 1 for a high wave's front, and how much of it is running back, 0 to 1.
    up: f32,
    back: f32,
};

/// `runUp` there, but for its ragged edge: up with a crest, and back over half a period.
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
    // It drains through the sand behind its edge, so it is loudest soon after it turns.
    const down = 1 - o.edge / @max(o.high, 1e-4);
    if (o.up == 0) o.back = smooth(0, 0.25, down) * (1 - down) * (1 - down) * 2.2;
    return o;
}

/// The edge of the still water over `ground`, a stretch in every cell of `spacing` metres it runs through.
pub fn shores(allocator: std.mem.Allocator, ground: Ground, level: f32, spacing: f32) ![]const Shore {
    var out: std.ArrayList(Shore) = .empty;
    errdefer out.deinit(allocator);
    const side: usize = @intFromFloat(ground.spacing * @as(f32, @floatFromInt(ground.n - 1)) / spacing);
    for (0..side) |k| for (0..side) |i| {
        const x = ground.origin + spacing * @as(f32, @floatFromInt(i));
        const z = ground.origin + spacing * @as(f32, @floatFromInt(k));
        // Where the water's edge crosses the cell's sides, going round it.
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
        // A cell it runs through twice is left out: a pinch of sand no longer than itself.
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
            // As `arrivals` of src/render/sea.zig, along the one line. shortcut: straight out, so a wave bent round a
            // point is up to a second off; read the sea's own map once it has one on the CPU.
            if (m > 0) time += 1 / speed((s.depth[m - 1] + depth.*) / 2);
            // Past a bar that stands out of the water nothing comes in.
            if (m > 1 and depth.* == 0) time = 1000;
            arrival.* = time;
            early.* = earlyAt(px, pz);
        }
        try out.append(allocator, s);
    };
    return out.toOwnedSlice(allocator);
}

// Tests ------------------------------------------------------------------------------------------

const testing = std.testing;

test "a shore is found with the sea on its sea side, and waves of many heights come in to break near it and run up" {
    const n = 101;
    const h = try testing.allocator.alloc(f32, n * n);
    defer testing.allocator.free(h);
    // Rising to the east through the water's edge at x = 50.3.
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
        // It never jumps up or back.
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
        // One runs in slowly until it is gone; then the next is the nearest.
        nearest = if (count > 0) b[0].out else 100;
        if (nearest > was + 1) waves += 1;
        was = nearest;
    }
    // About one a period.
    try testing.expect(waves >= 14 and waves <= 40);
    try testing.expect(heights[1] > 2 * heights[0] and up > 0.7 and back > 0.5);
}
