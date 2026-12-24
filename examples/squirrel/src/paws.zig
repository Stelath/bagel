//! The squirrel's two arms as its own eyes see them. On wood they keep time with its bounds: a hand stays where it was put
//! while the body passes over it, then swings on ahead, the other close behind; in a leap both reach, and are down before
//! the body is; and both hold the acorn.

const std = @import("std");
const bagel = @import("bagel");
const layout = @import("layout.zig");
const place = @import("place.zig");
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const dot = layout.dot;

/// Metres from the eye to where the hands lie at rest: ahead, and to each side; and how much further ahead they land in a run.
const ahead_of = 0.078;
const beside = 0.022;
const reach = 0.028;
/// The share of a bound that a hand stays down.
const down = 0.34;
/// How far a hand may be from where it belongs before it steps there at rest, and how many such steps it could make a second.
const astray = 0.05;
const steps = 5;
/// How far a wrist may be from the shoulder.
const longest = 0.155;
/// The wrist's height over what the hand lies on.
const wrist = 0.0045;

pub const Pose = enum { flat, reach, grip };

/// What the body is doing, for the hands to follow.
pub const Body = struct {
    eye: V,
    /// Where it looks and what is up to its eye, unit, and the way its body points.
    ahead: V,
    over: V,
    front: V,
    /// Away from what it stands on.
    up: V,
    velocity: V = @splat(0),
    /// Its bounds so far, and how many it makes a second.
    phase: f32 = 0,
    pace: f32 = 0,
    airborne: bool = false,
    /// In the hollow, its arms folded under it.
    tucked: bool = false,
    /// The acorn's middle, while it carries it.
    holds: ?V = null,
};

pub const Hand = struct {
    /// -1 left, 1 right.
    side: f32,
    /// The wrist, the way its fingers point and its back's.
    at: V = @splat(0),
    way: V = .{ 1, 0, 0 },
    back: V = .{ 0, 1, 0 },
    pose: Pose = .flat,
    /// Where it lies or lands, and where it swings from; `step` goes from 0 to 1.
    on: V = @splat(0),
    from: V = @splat(0),
    step: f32 = 1,
    /// What it was last busy with, and what is left of the way here from there.
    does: Busy = .run,
    late: [3]V = @splat(@splat(0)),
};
const Busy = enum { run, leap, tuck, hold };

hands: [2]Hand = .{ .{ .side = -1 }, .{ .side = 1 } },

const Paws = @This();

/// How high a hand rests over the wood that `layout.distance` knows: on the moss, or on the leaves that lie on the ground.
fn rest(p: V, n: V) f32 {
    const moss = layout.moss(p, n);
    // Its shoots stand higher than the cushion they grow from.
    return if (moss > 0.002) moss + 0.007 else if (p[1] - layout.ground(p[0], p[2]) > 0.05) 0 else 0.008;
}

/// Where on the wood the hand of that side belongs `soon` seconds from now.
fn home(b: Body, side: f32, soon: f32) V {
    const front = unit(b.front - b.up * splat(dot(b.front, b.up)));
    var p = b.eye + front * splat(ahead_of + reach * @min(b.pace / 3, 1)) + cross(front, b.up) * splat(beside * side) - b.up * splat(0.04) + b.velocity * splat(soon);
    for (0..12) |_| p -= layout.normal(p) * splat(layout.distance(p));
    return p;
}

/// Where the arm to a hand `at` comes from: under the eye, and further back before a hand that passes there.
fn shoulder(b: Body, side: f32, at: V) V {
    const back = @max(0.05 - dot(at - b.eye, b.ahead), 0);
    return b.eye - b.over * splat(0.072) + cross(b.ahead, b.over) * splat(0.040 * side) - b.ahead * splat(0.004 + back);
}

pub fn update(paws: *Paws, b: Body, dt: f32) void {
    const right = cross(b.ahead, b.over);
    const does: Busy = if (b.holds != null) .hold else if (b.tucked) .tuck else if (b.airborne) .leap else .run;
    for (&paws.hands, 0..) |*h, i| {
        var at: V = undefined;
        var way: V = undefined;
        var back: V = undefined;
        var pose: Pose = .flat;
        switch (does) {
            .hold => {
                pose = .grip;
                // From below, the fingers over it from the outside and their backs to the eye.
                at = b.holds.? + right * splat(0.0185 * h.side) - b.ahead * splat(0.005) - b.over * splat(0.006);
                way = unit(b.over + b.ahead * splat(0.35) - right * splat(0.30 * h.side));
                back = unit(right * splat(0.9 * h.side) - b.ahead * splat(0.5) + b.over * splat(0.5));
            },
            .tuck => {
                at = b.eye - b.ahead * splat(0.02) + right * splat(0.015 * h.side) - b.over * splat(0.045);
                way = b.ahead;
                back = b.over;
            },
            .leap => {
                pose = .reach;
                at = b.eye + b.ahead * splat(0.092) + right * splat(0.028 * h.side) - b.over * splat(0.016);
                way = unit(b.ahead * splat(0.55) + b.over * splat(0.8) + right * splat(0.12 * h.side));
                back = unit(b.over * splat(0.6) - b.ahead * splat(0.8));
                // Down to the wood it falls to, before the rest of it.
                const lands = if (dot(b.velocity, b.up) < 0) layout.smooth(0.24, 0.10, layout.distance(b.eye)) else 0;
                h.step = 1;
                h.on = home(b, h.side, 0);
                const n = layout.normal(h.on);
                at += (h.on + n * splat(rest(h.on, n) + wrist) - at) * splat(lands);
                way = unit(way + (b.front - way) * splat(lands));
                back = unit(back + (n - back) * splat(lands));
                if (lands > 0.7) pose = .flat;
            },
            .run => {
                if (h.does != .run) {
                    h.on = home(b, h.side, 0);
                    h.step = 1;
                }
                const other = paws.hands[1 - i];
                // On a trunk it goes hand over hand, elsewhere both land nearly together.
                const follows = if (h.side < 0) 0 else 0.08 + 0.26 * (1 - @min(@abs(b.up[1]), 1));
                const part = @mod(b.phase - follows, 1);
                const far = layout.length(home(b, h.side, 0) - h.on);
                const lifts = part > down and part < down + 0.3 and far > 0.4 * astray;
                if (h.step == 1 and (lifts or (b.pace < 1 and far > astray and other.step == 1))) {
                    h.from = h.on;
                    h.step = 0;
                }
                if (h.step < 1) {
                    const rate = @max(b.pace / (1 - down), steps);
                    h.step = @min(h.step + rate * dt, 1);
                    // It knows where it will land until just before.
                    if (h.step < 0.9) h.on = home(b, h.side, (1 - h.step) / rate);
                }
                const n = layout.normal(h.on);
                const swings = std.math.pow(f32, @max(@sin(std.math.pi * std.math.pow(f32, h.step, 0.8)), 0), 1.2);
                const high = @min(0.22 * layout.length(h.on - h.from) + 0.004, 0.030) * swings;
                const front = unit(b.front - n * splat(dot(b.front, n)));
                at = h.from + (h.on - h.from) * splat(layout.smooth(0, 0.88, h.step)) + n * splat(rest(h.on, n) + wrist + high);
                // Its fingers trail as it lifts, and it lands on its heel.
                const tips = if (h.step == 1) 0 else 0.35 * bump(h.step, 0.74, 0.17) - 0.66 * bump(h.step, 0.12, 0.13);
                way = unit((front + cross(front, n) * splat(0.12 * h.side)) * splat(@cos(tips)) + n * splat(@sin(tips)));
                back = unit(n * splat(@cos(tips)) - front * splat(@sin(tips)));
                if (h.step > 0.1 and h.step < 0.9) pose = .reach;
                // No further than the arm goes, where the body has yet to turn up a trunk.
                const from = shoulder(b, h.side, at);
                at = from + (at - from) * splat(@min(longest / layout.length(at - from), 1));
            },
        }
        const to = [3]V{ at, way, back };
        // From what it did before it eases over, and never trails behind what it does.
        if (h.does != does) for (&h.late, [3]V{ h.at, h.way, h.back }, to) |*l, was, now| {
            l.* = was - now;
        };
        h.does = does;
        for (&h.late) |*l| l.* *= splat(@exp(-18 * dt));
        h.at = at + h.late[0];
        h.way = unit(way + h.late[1]);
        h.back = unit(back + h.late[2]);
        h.pose = pose;
    }
}
fn bump(x: f32, middle: f32, wide: f32) f32 {
    return @exp(-(x - middle) * (x - middle) / (wide * wide));
}

/// Puts both where they belong at once, after a cut.
pub fn cut(paws: *Paws, b: Body) void {
    for (&paws.hands) |*h| {
        h.on = home(b, h.side, 0);
        h.step = 1;
    }
    paws.update(b, 100);
}

/// An arm and the three shapes of each hand, of which one shows.
pub const Limbs = struct {
    arms: [2]bagel.InstanceId,
    hands: [2][3]bagel.InstanceId,

    pub fn init(app: *bagel.App) !Limbs {
        var l: Limbs = undefined;
        const mesh = try app.addDetailMesh("arm", .{});
        for (&l.arms) |*a| a.* = try app.addInstance(mesh, place.still);
        for ([_][]const u8{ "hand_flat", "hand_reach", "hand_grip" }, 0..) |name, k| {
            const hand = try app.addDetailMesh(name, .{});
            for (&l.hands) |*h| h[k] = try app.addInstance(hand, place.still);
        }
        return l;
    }

    pub fn show(l: Limbs, app: *bagel.App, paws: Paws, b: Body) !void {
        for (paws.hands, l.arms, l.hands) |h, arm, hands| {
            const z = unit(cross(h.way, h.back));
            const hand = place.frame(h.at, h.way, cross(z, h.way), z, 1);
            for (hands, 0..) |id, k| try app.updateInstance(id, if (k == @backingInt(h.pose)) hand else hidden(b));
            const x = unit(h.at - shoulder(b, h.side, h.at));
            const across = unit(cross(x, h.back));
            try app.updateInstance(arm, place.frame(h.at, x, cross(across, x), across, 1));
        }
    }

    /// Behind the eye, too small to see.
    fn hidden(b: Body) bagel.Instance {
        return .{ .position = b.eye - b.ahead * splat(0.1), .scale = 1e-4, .rotation = .{ 0, 0, 0, 1 } };
    }
};

test "running along the limb, both hands step with its bounds, land on its moss and never leave the arm's reach" {
    const Squirrel = @import("squirrel.zig");
    var s: Squirrel = .init(layout.limb(0.6) + V{ 0, 0.12, 0 });
    s.ahead = unit(.{ 1, -0.2, 0 });
    var paws: Paws = .{};
    paws.cut(s.body());
    var landed = [2]usize{ 0, 0 };
    for (0..180) |_| {
        const was = [2]f32{ paws.hands[0].step, paws.hands[1].step };
        s.move(.{ 1, 0, 0 }, 1, 1.0 / 60.0);
        const b = s.body();
        paws.update(b, 1.0 / 60.0);
        for (paws.hands, was, &landed) |h, w, *n| {
            n.* += @intFromBool(w < 1 and h.step == 1);
            try std.testing.expect(layout.length(h.at - b.eye) < 0.21);
            try std.testing.expectApproxEqAbs(0, layout.distance(h.on), 0.002);
            if (h.step == 1) try std.testing.expectApproxEqAbs(rest(h.on, layout.normal(h.on)) + wrist, layout.distance(h.at), 0.002);
        }
    }
    // Three seconds of it, as often as it bounds.
    for (landed) |n| try std.testing.expect(n > 9 and n < 14);
}
