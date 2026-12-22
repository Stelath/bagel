//! The falls' plants: turf and shrubs that hang from the cliff's lip, the wood on top of it, the thin trees behind, and
//! what stands between the camera and the water. `x` and `y` are places in the photo, 0 to 1 across and down.

const std = @import("std");
const noise = @import("noise");
const Scene = @import("../world.zig").Scene;
const falls = @import("falls.zig");

/// Half the photo's width over the distance ahead.
const wide = 0.467;
/// What parts the grass: the falls that come over the lip, trickles aside.
const strands = @import("water").strands;

const Edge = struct { p: [2]f32, out: [2]f32 };

/// The lip `along` metres from its right end, its corners rounded as the cliff's are, and the way out over the edge.
fn edge(along: f32) Edge {
    const a = rounded(along - 0.3);
    const b = rounded(along + 0.3);
    const d = [2]f32{ b[0] - a[0], b[1] - a[1] };
    const len = std.math.hypot(d[0], d[1]);
    return .{ .p = .{ (a[0] + b[0]) / 2, (a[1] + b[1]) / 2 }, .out = .{ -d[1] / len, d[0] / len } };
}

fn rounded(along: f32) [2]f32 {
    var sum: [2]f32 = .{ 0, 0 };
    var total: f32 = 0;
    for (0..13) |i| {
        const o = (@as(f32, @floatFromInt(i)) - 6) / 2;
        const w = @exp(-0.5 * o * o);
        var left = along + 1.6 * o;
        const p = for (falls.lip[0 .. falls.lip.len - 1], falls.lip[1..], 0..) |a, b, k| {
            const len = std.math.hypot(b[0] - a[0], b[1] - a[1]);
            if (left <= len or k == falls.lip.len - 2) break [2]f32{ a[0] + (b[0] - a[0]) * left / len, a[1] + (b[1] - a[1]) * left / len };
            left -= len;
        } else unreachable;
        sum = .{ sum[0] + w * p[0], sum[1] + w * p[1] };
        total += w;
    }
    return .{ sum[0] / total, sum[1] / total };
}

/// The turn that points a plant's front, which hangs towards the camera in its own axes, along `out`.
fn facing(out: [2]f32) f32 {
    return std.math.atan2(out[0], -out[1]);
}

/// Metres right of the camera of the photo's column `x`, `ahead` metres off.
fn column(x: f32, ahead: f32) f32 {
    return (2 * x - 1) * wide * ahead;
}

pub fn place(s: *Scene) !void {
    try hang(s);
    try crown(s);
    try behind(s);
    try near(s);
    try around(s);
}

/// Shares of what hangs over the edge, by the photo's column: beards of grass on the left and in the big mat at the
/// right, leaves between them and round both ends.
const Hanging = struct { until: f32, long: f32, mid: f32, short: f32, rust: f32, dead: f32, spill: f32, light: f32, herb: f32, green: f32, lime: f32, gold: f32 };
const hanging = [_]Hanging{
    .{ .until = 0.285, .long = 0, .mid = 0.04, .short = 0.06, .rust = 0.02, .dead = 0, .spill = 0.40, .light = 0.20, .herb = 0.18, .green = 0.05, .lime = 0.03, .gold = 0.02 },
    .{ .until = 0.40, .long = 0.04, .mid = 0.10, .short = 0.08, .rust = 0.10, .dead = 0.02, .spill = 0.03, .light = 0.04, .herb = 0.02, .green = 0.17, .lime = 0.17, .gold = 0.23 },
    .{ .until = 0.53, .long = 0.06, .mid = 0.10, .short = 0.10, .rust = 0.08, .dead = 0.02, .spill = 0.04, .light = 0.05, .herb = 0.03, .green = 0.19, .lime = 0.15, .gold = 0.18 },
    .{ .until = 0.665, .long = 0.03, .mid = 0.10, .short = 0.12, .rust = 0.03, .dead = 0.02, .spill = 0.18, .light = 0.12, .herb = 0.12, .green = 0.16, .lime = 0.08, .gold = 0.04 },
    .{ .until = 0.84, .long = 0.08, .mid = 0.10, .short = 0.06, .rust = 0.06, .dead = 0.07, .spill = 0.18, .light = 0.10, .herb = 0.08, .green = 0.10, .lime = 0.07, .gold = 0.10 },
    .{ .until = 9, .long = 0.03, .mid = 0.06, .short = 0.08, .rust = 0, .dead = 0, .spill = 0.42, .light = 0.12, .herb = 0.20, .green = 0.06, .lime = 0.03, .gold = 0 },
};

fn hang(s: *Scene) !void {
    var along: f32 = 26;
    while (along < 132) : (along += 0.6) {
        const e = edge(along + s.between(-0.2, 0.2));
        const x = 0.5 + e.p[0] / e.p[1] / wide / 2;
        const share = for (hanging) |h| {
            if (x < h.until) break h;
        } else unreachable;
        var clear: f32 = 9;
        if (e.p[1] < 60) for (strands) |w| {
            if (w.width >= 0.2 and w.at[2] > 12) clear = @min(clear, @abs(e.p[0] - w.at[0]) - w.width / 2);
        };
        // The mat bellies out in places and draws back in others.
        const belly = 0.45 * noise.fbm(along / 3.1, 0.5, 71, 2, 0.5);
        for (0..4) |row| {
            // From below the rim up, so that each hides the roots of the one under it.
            if (clear < 0.1 and row < 2) continue;
            const tier = @as(f32, @floatFromInt(row)) - 1;
            const out = 0.45 + belly - 0.5 * @abs(tier) + s.between(-0.12, 0.12);
            const lip = falls.crest(0) - 0.45 + (if (tier < 0) @as(f32, 0.8) else 0.42) * tier + 0.4 * belly + s.between(-0.15, 0.15);
            var pick = s.between(0, 1);
            const names = .{ "long", "mid", "short", "rust", "dead", "spill", "herb", "light", "green", "lime", "gold" };
            const kind: usize = inline for (names, 0..) |name, i| {
                pick -= @field(share, name);
                if (pick < 0) break i;
            } else 2;
            const short = clear < 0.35;
            const kinds = [_][]const u8{ "turf_long", "turf_mid", "turf_short", "turf_rust", "turf_dead", "spill", "herb_tall", "spill_light", "turf_beard_green", "turf_beard_lime", "turf_beard_gold" };
            const chosen = if (short) 2 else kind;
            const right = e.p[0] + e.out[0] * out;
            const ahead = e.p[1] + e.out[1] * out;
            const turn = facing(e.out) + s.between(-0.35, 0.35);
            if (chosen == 6) {
                try s.add("herb_tall", right, ahead, .{ .level = true, .lift = lip - 0.1, .turn = s.between(0, 6.28), .scale = s.between(0.6, 1.0) });
                continue;
            }
            // Here and there a beard hangs far below the rest.
            const heavy = noise.smoothstep(0.05, 0.4, noise.fbm(along / 1.9, 9.5, 73, 2, 0.5));
            const scale = if (short) s.between(0.45, 0.7) else 0.6 * heavy + @max(0.6, 0.95 + 0.7 * noise.fbm(along / 2.3, 3.5, 72, 2, 0.5) + s.between(-0.2, 0.3));
            // They are grown with their lip 3 m over their origin.
            try s.add(kinds[chosen], right, ahead, .{ .level = true, .lift = lip - 3 * scale, .turn = turn, .scale = scale });
        }
        // Single tussocks stand out from the rest into the sun, at every height, and the falls come out between them.
        const bearded: f32 = if (x > 0.27 and x < 0.53) 1.5 else if (x > 0.66 and x < 0.84) 1.2 else if (x > 0.53 and x < 0.66) 0.6 else 0;
        for (0..2) |k| {
            if (clear < 0.3 or s.between(0, 1) > bearded - @as(f32, @floatFromInt(k))) break;
            const beards = [_][]const u8{ "turf_beard_gold", "turf_beard_lime", "turf_beard_green", "turf_rust" };
            const scale = s.between(0.75, 1.5);
            const out = s.between(1.5, 2.2);
            const down = s.between(0.1, 1.0) + 1.1 * noise.smoothstep(0.0, 0.4, noise.fbm(along / 2.7, 21.5, 74, 2, 0.5));
            try s.add(beards[@intFromFloat(s.between(0, 3.99))], e.p[0] + out * e.out[0], e.p[1] + out * e.out[1], .{ .level = true, .lift = falls.crest(0) - down - 3 * scale, .turn = facing(e.out) + s.between(-0.6, 0.6), .scale = scale });
        }
        // Shrubs clothe the far end's face from the lip well down.
        if (x < 0.285) for (0..4) |row| {
            const scale = s.between(0.9, 1.5);
            const down = 1.2 + 1.3 * @as(f32, @floatFromInt(row));
            if (s.between(0, 1) < 0.75 - 0.12 * down) try s.add("spill", e.p[0] + 0.4 * e.out[0], e.p[1] + 0.4 * e.out[1], .{ .level = true, .lift = falls.crest(0) - down - 3 * scale, .turn = facing(e.out) + s.between(-0.4, 0.4), .scale = scale });
        };
    }
}

/// A tree over the lip: the photo's column of its middle, metres behind the lip, and its scale.
const Tree = struct { []const u8, f32, f32, f32 };

fn crown(s: *Scene) !void {
    // Tall herbs and low bushes crowd the edge.
    var along: f32 = 26;
    while (along < 132) : (along += 0.4) {
        const e = edge(along);
        for (0..2) |_| {
            const back = s.between(1.1, 4.4);
            const right = e.p[0] - e.out[0] * back;
            const ahead = e.p[1] - e.out[1] * back;
            const pick = s.between(0, 1);
            const kind = if (pick < 0.44) "herb_tall" else if (pick < 0.60) "burdock" else if (pick < 0.80) "green_bush" else if (pick < 0.88) "yellow_bush" else if (pick < 0.94) "mugwort" else "herb_low";
            const scale = s.between(0.7, 1.35) * @as(f32, if (pick >= 0.44 and pick < 0.60) 1.5 else if (pick >= 0.60 and pick < 0.88) 1.3 else 1);
            try s.add(kind, right, ahead, .{ .level = true, .lift = falls.crest(back), .turn = s.between(0, 6.28), .scale = scale });
        }
    }
    const trees = [_]Tree{
        .{ "maple_dome", 0.505, 3.6, 0.72 }, .{ "maple_thin", 0.555, 4.0, 0.92 }, .{ "maple_dome", 0.460, 3.2, 0.52 },   .{ "maple_yellow", 0.408, 2.8, 0.40 },
        .{ "maple_dome", 0.345, 3.8, 0.84 }, .{ "maple_bush", 0.430, 2.6, 0.55 }, .{ "maple_bush", 0.380, 2.6, 0.55 },   .{ "maple_bush", 0.310, 2.6, 0.58 },
        .{ "maple_dome", 0.282, 3.2, 0.66 }, .{ "maple_bush", 0.262, 2.4, 0.60 }, .{ "maple_thin", 0.262, 3.0, 0.60 },   .{ "maple_bush", 0.235, 2.4, 0.85 },
        .{ "maple_dome", 0.222, 3.0, 0.50 }, .{ "maple_bush", 0.215, 2.2, 0.70 }, .{ "maple_yellow", 0.650, 4.6, 0.85 }, .{ "maple_thin", 0.700, 7.0, 1.35 },
        .{ "maple_thin", 0.745, 6.0, 1.6 },  .{ "maple_thin", 0.815, 5.0, 1.5 },  .{ "maple_layered", 0.880, 4.0, 1.2 }, .{ "maple_bush", 0.850, 2.6, 0.9 },
        .{ "maple_bush", 0.930, 2.6, 1.0 },  .{ "maple_thin", 0.330, 4.2, 0.95 }, .{ "maple_thin", 0.245, 3.4, 0.75 },   .{ "maple_thin", 0.485, 4.5, 1.15 },
    };
    for (trees) |t| {
        // The lip under that column of the photo.
        var a: f32 = 26;
        while (a < 120) : (a += 0.25) {
            const e = edge(a);
            if (e.p[0] > column(t[1], e.p[1])) continue;
            const right = e.p[0] - e.out[0] * t[2];
            const ahead = e.p[1] - e.out[1] * t[2];
            try s.add(t[0], right, ahead, .{ .level = true, .lift = falls.crest(t[2]) - 0.1, .turn = s.between(0, 6.28), .scale = t[3] });
            break;
        }
    }
    // The wood behind them, thick enough to hide the plateau's far side.
    for (0..9) |_| {
        const e = edge(s.between(56, 110));
        const back = s.between(9, 26);
        const kind = if (s.between(0, 1) < 0.25) "maple_dome" else "maple_thin";
        try s.add(kind, e.p[0] - e.out[0] * back, e.p[1] - e.out[1] * back, .{ .turn = s.between(0, 6.28), .scale = s.between(0.4, 0.62) });
    }
}

fn behind(s: *Scene) !void {
    // Thin young trees at the left, some way before the end of the cliff, and the old spruce over them.
    const thin = [_][3]f32{ .{ 0.012, 36, 0.86 }, .{ 0.052, 41, 0.92 }, .{ 0.098, 44, 0.98 }, .{ 0.148, 42, 0.86 }, .{ -0.03, 34, 0.9 } };
    for (thin) |t| try s.add("maple_thin", column(t[0], t[1]), t[1], .{ .turn = s.between(0, 6.28), .scale = t[2] });
    try s.add("old_spruce", column(0.026, 60), 60, .{ .turn = 0.6 });
    try s.add("old_spruce", column(-0.012, 57), 57, .{ .turn = 2.9, .scale = 0.97 });
    // The hazy slope.
    var row: f32 = 78;
    while (row < 178) : (row += 9) {
        var x: f32 = -0.08;
        while (x < 0.26) : (x += 7.5 / row) {
            const ahead = row + s.between(-3, 3);
            const right = column(x, ahead) + s.between(-2, 2);
            if (falls.over(.{ right, ahead })) continue;
            const kind = if (s.between(0, 1) < 0.7) "maple_dome" else "maple_layered";
            try s.add(kind, right, ahead, .{ .turn = s.between(0, 6.28), .scale = s.between(0.5, 0.75) });
        }
    }
    // Low growth under the thin trees.
    for (0..26) |_| {
        const ahead = s.between(24, 62);
        try s.add(if (s.between(0, 1) < 0.5) "green_bush" else "maple_bush", column(s.between(-0.05, 0.17), ahead), ahead, .{ .turn = s.between(0, 6.28), .scale = s.between(0.25, 0.5) });
    }
}

fn near(s: *Scene) !void {
    // Grown in the camera's own frame, each leaf where the photo has it.
    try s.add("maple_front", 0, 0, .{});
    try s.add("dead_trunk", column(0.982, 15), 15, .{});
    try s.add("maple_shoot", column(0.905, 9), 9, .{ .turn = 0.5 });
    try s.add("maple_shoot", column(0.955, 9.4), 9.4, .{ .turn = 2.5, .scale = 0.72 });
    try s.add("maple_shoot", column(0.735, 9), 9, .{ .turn = 4, .scale = 0.42 });
    // A near tree's branches reach in from the right.
    try s.add("maple_layered", column(1.23, 17), 17, .{ .turn = 3.4, .scale = 1.1 });
    const bushes = [_][3]f32{
        .{ 0.03, 5.5, 0.95 }, .{ 0.10, 6.2, 0.95 }, .{ 0.17, 5.6, 0.85 },  .{ 0.235, 6.6, 1.0 }, .{ 0.30, 6.0, 0.95 }, .{ 0.14, 8.0, 1.05 }, .{ 0.22, 8.8, 1.1 }, .{ 0.31, 8.4, 1.0 },
        .{ 0.38, 8.6, 0.8 },  .{ 0.45, 9.5, 0.7 },  .{ 0.52, 10.5, 0.75 }, .{ 0.06, 9.0, 1.1 },  .{ 0.58, 11.5, 0.6 },
    };
    for (bushes) |b| try s.add("yellow_bush", column(b[0], b[1]), b[1], .{ .turn = s.between(0, 6.28), .scale = b[2] * s.between(0.75, 1.5) });
    const saplings = [_][3]f32{ .{ 0.255, 9.0, 1.12 }, .{ 0.315, 8.0, 0.82 }, .{ 0.115, 7.5, 0.9 }, .{ 0.055, 4.6, 1.05 }, .{ 0.02, 4.2, 1.1 }, .{ 0.345, 4.4, 0.95 } };
    for (saplings) |b| try s.add("maple_sapling", column(b[0], b[1]), b[1], .{ .turn = s.between(0, 6.28), .scale = b[2] });
    // Moss in tufts that hang down the mound's sides.
    for (0..240) |_| {
        const a = s.between(-3.6, 0.5); // the side the camera sees
        const r = @sqrt(s.between(0, 1)) * 1.05;
        const right = falls.mound[0] + r * falls.mound[2] * @cos(a);
        const ahead = falls.mound[1] + r * falls.mound[3] * @sin(a);
        const slope = [2]f32{ s.height(right - 0.4, ahead) - s.height(right + 0.4, ahead), s.height(right, ahead - 0.4) - s.height(right, ahead + 0.4) };
        try s.add("moss", right, ahead, .{ .turn = facing(slope) + s.between(-0.5, 0.5), .lean = 0.8, .scale = s.between(0.8, 1.6), .lift = -0.02 });
    }
    // Herbs over the open ground, thicker to the right.
    for (0..440) |_| {
        const ahead = 4 + 22 * @sqrt(s.between(0, 1));
        const right = column(s.between(0.28, 1.05), ahead);
        if (std.math.hypot((right - falls.mound[0]) / falls.mound[2], (ahead - falls.mound[1]) / falls.mound[3]) < 0.95) continue;
        // What stands before the mound lets it be seen.
        const low: f32 = if (@abs(right / ahead / wide / 2 - 0.23) < 0.13) 0.8 else 1;
        const pick = s.between(0, 1);
        const kind = if (pick < 0.72) "herb_low" else if (pick < 0.80) "herb_tall" else if (pick < 0.90) "mugwort" else "cushion";
        try s.add(kind, right, ahead, .{ .turn = s.between(0, 6.28), .scale = low * s.between(0.7, 1.4) * @as(f32, if (pick >= 0.72 and pick < 0.80) 0.55 else 1) });
    }
    const pink = [_][2]f32{ .{ 0.572, 10 }, .{ 0.592, 10.4 }, .{ 0.63, 9.6 }, .{ 0.655, 9.8 }, .{ 0.85, 9.2 }, .{ 0.878, 9.6 }, .{ 0.72, 8.6 } };
    for (pink) |p| try s.add("herb_pink", column(p[0], p[1]), p[1], .{ .turn = s.between(0, 6.28), .scale = s.between(0.75, 0.95) });
}

/// What the photo does not show: woods to the sides and behind, for one who turns round or walks off. The sun is on the
/// left, so there they stand back and leave the falls in the light.
fn around(s: *Scene) !void {
    const Growth = struct { kinds: []const []const u8, count: u32, clear: f32, low: f32, high: f32 };
    const growth = [_]Growth{
        .{ .kinds = &.{ "maple_dome", "maple_layered", "maple_thin", "maple_dome" }, .count = 70, .clear = 6, .low = 0.6, .high = 1.0 },
        .{ .kinds = &.{ "maple_bush", "green_bush", "green_bush", "yellow_bush" }, .count = 130, .clear = 3, .low = 0.6, .high = 1.3 },
        .{ .kinds = &.{ "herb_low", "herb_tall", "mugwort", "burdock", "cushion", "herb_low" }, .count = 900, .clear = 0.8, .low = 0.6, .high = 1.3 },
    };
    // The cliff's own rock ends right of the photo: trees stand before the bare step that goes on from it.
    var along: f32 = 0;
    while (along < 34) : (along += 1.7) {
        const e = edge(along);
        const out = s.between(3, 6);
        const right = e.p[0] + out * e.out[0];
        const ahead = e.p[1] + out * e.out[1];
        if (right < wide * ahead + 9) continue;
        try s.add(if (s.between(0, 1) < 0.5) "maple_dome" else "maple_layered", right, ahead, .{ .turn = s.between(0, 6.28), .scale = s.between(0.8, 1.15) });
        try s.add("maple_bush", right + s.between(-2, 2), ahead - s.between(1, 2.5), .{ .turn = s.between(0, 6.28), .scale = s.between(0.6, 1.0) });
    }
    for (growth, 0..) |g, tier| for (0..g.count) |_| {
        const right = s.between(-62, 48);
        const ahead = s.between(-42, 70);
        const from = [2]f32{ right, ahead };
        if (falls.over(from) or @import("../site.zig").distance(&falls.lip, from) < 5 + g.clear) continue;
        // Out of the photo, and off the glade about its camera.
        const margin: f32 = if (tier == 0 and right < 0) 17 else g.clear;
        if (@abs(right) < wide * @max(ahead, 0) + margin and ahead > -g.clear) continue;
        if (std.math.hypot(right, ahead) < 1.5 * g.clear + 1) continue;
        try s.add(g.kinds[@intFromFloat(s.between(0, 0.999) * @as(f32, @floatFromInt(g.kinds.len)))], right, ahead, .{ .turn = s.between(0, 6.28), .scale = s.between(g.low, g.high) });
    };
}

test "the rounded lip keeps to the line, and out is towards the camera" {
    var along: f32 = 28;
    while (along < 120) : (along += 1) {
        const e = edge(along);
        try std.testing.expect(@import("../site.zig").distance(&falls.lip, e.p) < 1.2);
        try std.testing.expect(!falls.over(.{ e.p[0] + 2 * e.out[0], e.p[1] + 2 * e.out[1] }));
        try std.testing.expect(falls.over(.{ e.p[0] - 2 * e.out[0], e.p[1] - 2 * e.out[1] }));
    }
}
