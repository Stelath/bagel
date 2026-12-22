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
    /// The waves that run in: metres high two metres deep, and seconds apart.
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

/// Where a wave stands in its round and which it is, `arrival` seconds before the shore at x, z: its crest is there at
/// `crest` of the way through. The formula the sea is drawn with, `shorePhase` of shaders/seawaves.slang: change them
/// together, or waves are heard when they are not seen.
pub fn phase(sea: Sea, seconds: f64, arrival: f32, early: f32) f64 {
    return (@mod(seconds, 4096 * @as(f64, sea.period)) + arrival) / sea.period + early;
}
const crest = 0.3;

fn earlyAt(x: f32, z: f32) f32 {
    return 0.35 * air.field(x / 19, z / 19, 1024, 71);
}

/// How high wave number `n` is there next to the swell, 0.35 to 1.25: `shoreSize` there.
fn size(x: f32, z: f32, n: f64) f32 {
    const off = 7.31 * @mod(n, 512);
    return lerp(0.35, 1.25, smooth(0.15, 0.85, air.field(x / 9 + off, z / 9 + off, 1024, 72)));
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

/// The waves breaking on `s`, the nearest to the shore first; how many of `into` they fill. `shoreWave` there.
pub fn breakers(s: *const Shore, sea: Sea, seconds: f64, into: *[4]Breaker) usize {
    var count: usize = 0;
    var i: usize = 0;
    var n = @floor(phase(sea, seconds, 0, s.early[0]) - crest) + 1;
    while (count < into.len) : (n += 1) {
        // Out to where this crest is now.
        while (i + 1 < Shore.reach and phase(sea, seconds, s.arrival[i + 1], s.early[i + 1]) < n + crest) i += 1;
        if (i + 1 == Shore.reach or s.arrival[i + 1] > 40) break;
        const from = phase(sea, seconds, s.arrival[i], s.early[i]);
        const to = phase(sea, seconds, s.arrival[i + 1], s.early[i + 1]);
        const t: f32 = @floatCast(std.math.clamp((n + crest - from) / @max(to - from, 1e-6), 0, 1));
        const x = @as(f32, @floatFromInt(i)) + t;
        const depth = @max(lerp(s.depth[i], s.depth[i + 1], t), 0.01);
        const high = sea.swell * size(s.at[0] + s.out[0] * x, s.at[1] + s.out[1] * x, n) * smooth(40, 14, lerp(s.arrival[i], s.arrival[i + 1], t));
        const grown = high * std.math.pow(f32, 2 / @max(depth, 0.05), 0.25);
        const broken = smooth(0.62, 0.95, grown / depth);
        if (broken == 0) continue;
        const h = @min(grown, 0.7 * depth);
        into[count] = .{ .out = x, .height = h, .loss = broken * h * h * h / (depth * depth) * @sqrt(gravity * (depth + h)), .fall = 4 * broken * (1 - broken) };
        count += 1;
    }
    return count;
}

/// The last wave on the sand at the still water's edge.
pub const Wash = struct {
    /// Metres over the still water it reaches now, and at its highest.
    edge: f32,
    high: f32,
    /// How fast it is running up, 1 at its start, and how much of it is running back, 0 to 1.
    up: f32,
    back: f32,
};

/// `runUp` there, but for its ragged edge.
pub fn wash(sea: Sea, seconds: f64, x: f32, z: f32) Wash {
    const s = phase(sea, seconds, 0, earlyAt(x, z)) - crest;
    const n = @floor(s);
    const f: f32 = @floatCast(s - n);
    const low = 0.12 * 0.6 * sea.swell;
    const high = 0.6 * sea.swell * lerp(0.6, 1.1, smooth(0.35, 1.25, size(x, z, n)));
    if (f < 0.25) {
        const a = 0.5 * std.math.pi * f / 0.25;
        return .{ .edge = lerp(low, high, @sin(a)), .high = high, .up = @cos(a), .back = 0 };
    }
    const down = (f - 0.25) / 0.95;
    // It drains through the sand behind its edge, so it is loudest soon after it turns.
    return .{ .edge = lerp(low, high, 1 - down * down), .high = high, .up = 0, .back = smooth(0, 0.25, down) * (1 - down) * (1 - down) * 2.2 };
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

test "a shore is found with the sea on its sea side, and each wave breaks once on its way in, a period after the last" {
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
    // A crest is where `phase` says it is: at the edge as the wash starts up.
    var last: f64 = -1;
    var starts: usize = 0;
    var nearest: f32 = 100;
    for (0..60 * 46) |i| {
        const t = 1000 + @as(f64, @floatFromInt(i)) / 60;
        const w = wash(sea, t, s.at[0], s.at[1]);
        try testing.expect(w.edge <= w.high + 1e-6 and w.high <= 0.67 * sea.swell and w.edge > 0);
        if (w.up > 0.99 and t - last > 1) {
            if (last > 0) try testing.expectApproxEqAbs(4.6, t - last, 0.05);
            last = t;
            starts += 1;
            try testing.expect(nearest < 0.7);
        }
        var b: [4]Breaker = undefined;
        const count = breakers(s, sea, t, &b);
        if (count > 0) nearest = b[0].out;
        for (b[0..count]) |x| try testing.expect(x.height < 0.4 and x.loss > 0 and x.out < 20);
    }
    try testing.expectEqual(10, starts);
}
