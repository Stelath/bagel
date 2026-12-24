//! The squirrel's two arms as its own eyes see them. On wood a hand stays where it was put until the body has passed it,
//! then swings on ahead, the other close behind, as a squirrel bounds; in a leap both reach; and both hold the acorn.

const std = @import("std");
const bagel = @import("bagel");
const layout = @import("layout.zig");
const place = @import("place.zig");
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const dot = layout.dot;

/// Metres from the eye to where the hands land: ahead, and to each side.
const ahead_of = 0.082;
const beside = 0.019;
/// How far behind that a hand may get before it steps.
const stride = 0.055;
/// Seconds a step takes, and the second hand follows the first.
const swing = 0.10;
const apart = 0.025;
/// The wrist's height over what the hand lies on.
const wrist = 0.0045;

pub const Pose = enum { flat, reach, grip };

/// What the body is doing, for the hands to follow.
pub const Body = struct {
    eye: V,
    /// Where it looks, unit.
    ahead: V,
    /// Away from what it stands on.
    up: V,
    velocity: V = @splat(0),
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

    /// Puts it where it belongs at once.
    fn settle(h: *Hand, b: Body) void {
        h.on = home(b, h.side);
        h.step = 1;
    }
};

hands: [2]Hand = .{ .{ .side = -1 }, .{ .side = 1 } },
grounded: bool = false,

const Paws = @This();

/// How high a hand rests over the wood that `layout.distance` knows: on the moss, or on the leaves that lie on the ground.
fn rest(p: V, n: V) f32 {
    const moss = layout.moss(p, n);
    // Its shoots stand higher than the cushion they grow from.
    return if (moss > 0.002) moss + 0.007 else if (p[1] - layout.ground(p[0], p[2]) > 0.05) 0 else 0.008;
}

/// Where on the wood the hand of that side goes next.
fn home(b: Body, side: f32) V {
    const front = unit(b.ahead - b.up * splat(dot(b.ahead, b.up)));
    var p = b.eye + front * splat(ahead_of) + cross(front, b.up) * splat(beside * side) - b.up * splat(0.04) + b.velocity * splat(swing);
    for (0..12) |_| p -= layout.normal(p) * splat(layout.distance(p));
    return p;
}

pub fn update(paws: *Paws, b: Body, dt: f32) void {
    const right = unit(cross(b.ahead, b.up));
    const over = cross(right, b.ahead);
    const landed = !b.airborne and b.holds == null and !b.tucked;
    if (landed and !paws.grounded) for (&paws.hands) |*h| {
        // Down from the reach, or back from the acorn.
        h.from = h.at;
        h.on = home(b, h.side);
        h.step = 0;
    };
    paws.grounded = landed;
    for (&paws.hands, 0..) |*h, i| {
        const other = paws.hands[1 - i];
        var at: V = undefined;
        var way: V = undefined;
        var back: V = undefined;
        var pose: Pose = .flat;
        // How fast it goes there; a hand that lies on the wood is there already.
        var haste: f32 = 18;
        if (b.holds) |acorn| {
            pose = .grip;
            // From below, the fingers over it from the outside and their backs to the eye.
            at = acorn + right * splat(0.0185 * h.side) - b.ahead * splat(0.005) - over * splat(0.006);
            way = unit(over + b.ahead * splat(0.35) - right * splat(0.30 * h.side));
            back = unit(right * splat(0.9 * h.side) - b.ahead * splat(0.5) + over * splat(0.5));
        } else if (b.tucked) {
            at = b.eye - b.ahead * splat(0.02) + right * splat(0.015 * h.side) - over * splat(0.045);
            way = b.ahead;
            back = over;
        } else if (b.airborne) {
            pose = .reach;
            at = b.eye + b.ahead * splat(0.092) + right * splat(0.028 * h.side) - over * splat(0.016);
            way = unit(b.ahead * splat(0.55) + over * splat(0.8) + right * splat(0.12 * h.side));
            back = unit(over * splat(0.6) - b.ahead * splat(0.8));
        } else {
            if (h.step >= 1) {
                const next = home(b, h.side);
                const front = unit(b.ahead - b.up * splat(dot(b.ahead, b.up)));
                const lags = dot(next - h.on, front) > stride or layout.length(next - h.on) > 1.3 * stride;
                const waits = other.step < apart / swing;
                // Both go together: one that lags half as far goes along with the other.
                const along = other.step < 0.6 and other.step >= apart / swing and layout.length(next - h.on) > 0.4 * stride;
                if ((lags and !waits) or along) {
                    h.from = h.on;
                    h.on = next;
                    h.step = 0;
                }
            }
            h.step = @min(h.step + dt / swing, 1);
            const n = layout.normal(h.on);
            const lift = @sin(std.math.pi * h.step);
            const p = h.from + (h.on - h.from) * splat(layout.smooth(0, 1, h.step)) + n * splat(0.016 * lift);
            const front = unit(b.ahead - n * splat(dot(b.ahead, n)));
            at = p + n * splat(rest(h.on, n) + wrist);
            // Its fingers trail as it lifts and point down where it lands.
            way = unit(front + cross(front, n) * splat(0.14 * h.side) + n * splat(0.5 * @sin(std.math.tau * h.step) * lift));
            back = n;
            haste = 60;
            if (h.step > 0.15 and h.step < 0.8) pose = .reach;
        }
        const k = splat(1 - @exp(-haste * dt));
        h.at += (at - h.at) * k;
        h.way = unit(h.way + (way - h.way) * k);
        h.back = unit(h.back + (back - h.back) * k);
        h.pose = pose;
    }
}

/// Puts both where they belong at once, after a cut.
pub fn cut(paws: *Paws, b: Body) void {
    for (&paws.hands) |*h| h.settle(b);
    paws.grounded = !b.airborne and b.holds == null and !b.tucked;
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
        const right = unit(cross(b.ahead, b.up));
        const over = cross(right, b.ahead);
        for (paws.hands, l.arms, l.hands) |h, arm, hands| {
            const z = unit(cross(h.way, h.back));
            const hand = place.frame(h.at, h.way, cross(z, h.way), z, 1);
            for (hands, 0..) |id, k| try app.updateInstance(id, if (k == @backingInt(h.pose)) hand else hidden(b));
            // From the wrist towards the shoulder, which is under the eye.
            const shoulder = b.eye - over * splat(0.072) + right * splat(0.026 * h.side) - b.ahead * splat(0.004);
            const x = unit(h.at - shoulder);
            const across = unit(cross(x, h.back));
            try app.updateInstance(arm, place.frame(h.at, x, cross(across, x), across, 1));
        }
    }

    /// Behind the eye, too small to see.
    fn hidden(b: Body) bagel.Instance {
        return .{ .position = b.eye - b.ahead * splat(0.1), .scale = 1e-4, .rotation = .{ 0, 0, 0, 1 } };
    }
};

test "running along the limb, both hands step, land on its moss and never leave the arm's reach" {
    const Squirrel = @import("squirrel.zig");
    var s: Squirrel = .{ .at = layout.limb(0.6) + V{ 0, 0.12, 0 } };
    s.move(@splat(0), 1, 0.02);
    const ahead = unit(.{ 1, -0.2, 0 });
    var paws: Paws = .{};
    paws.cut(.{ .eye = s.head(), .ahead = ahead, .up = s.up });
    var landed = [2]usize{ 0, 0 };
    for (0..180) |_| {
        const before = s.head();
        const was = [2]f32{ paws.hands[0].step, paws.hands[1].step };
        s.move(.{ 1, 0, 0 }, 1, 1.0 / 60.0);
        const b: Body = .{ .eye = s.head(), .ahead = ahead, .up = s.up, .velocity = (s.head() - before) * splat(60) };
        paws.update(b, 1.0 / 60.0);
        for (paws.hands, was, &landed) |h, w, *n| {
            n.* += @intFromBool(w < 1 and h.step == 1);
            try std.testing.expect(layout.length(h.at - b.eye) < 0.21);
            try std.testing.expectApproxEqAbs(0, layout.distance(h.on), 0.002);
            // On the moss, but for what is left of the swing.
            if (h.step == 1) try std.testing.expectApproxEqAbs(rest(h.on, layout.normal(h.on)) + wrist, layout.distance(h.at), 0.012);
        }
    }
    for (landed) |n| try std.testing.expect(n > 12);
}
