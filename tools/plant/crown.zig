//! A tree's limbs: masses of leaves are thrown under the crown's surface and filled with places for branches, and the
//! limbs grow to every one of them by space colonisation (Runions et al. 2007), each as thick as what it feeds asks
//! for (Shinozaki et al. 1964).

const std = @import("std");
const plant = @import("plant.zig");
const V = plant.V;
const Axis = plant.Axis;
const splat = plant.splat;
const unit = plant.unit;
const length = plant.length;
const lerp = std.math.lerp;

pub const Crown = struct {
    /// Metres to its top and from side to side, and up to its first limb and its first leaves.
    high: f32,
    wide: f32,
    clear: f32,
    leafy: f32,
    /// The trunk's radius.
    trunk: f32,
    /// How wide it is at 0, its lowest leaves, to 1, its top, a share of its widest.
    outline: *const fn (f32) f32 = dome,
    /// Heavy limbs off the trunk, and how far up into the crown it stays one trunk.
    limbs: u32 = 5,
    leader: f32 = 0.12,
    /// How crooked the trunk is.
    wander: f32 = 0.09,
    /// Radians off upright of the lowest limbs and of the highest.
    spread: [2]f32 = .{ 1.15, 0.3 },
    /// Radius of the masses its leaves stand in, how flat those are, and how far apart, 1 for touching.
    mass: f32 = 1.4,
    flat: f32 = 0.6,
    gap: f32 = 1.05,
    /// Metres between two branches, and how long one is.
    apart: f32 = 0.55,
    branch: f32 = 0.8,
    gnarl: f32 = 0.06,
    foot: Axis.Foot = .{},
    form: Form = .{},

    /// How far one seed's crown strays from another's. With all of it 0 every one has the same outline, which one can tell from
    /// afar whatever its leaves do.
    pub const Form = struct {
        /// Wider and lower, or slimmer and higher, by about this share.
        wide: f32 = 0,
        /// Up or down with the place where it is widest, by about this share of its height.
        peak: f32 = 0,
        /// How far to one side of the trunk its top may stand, a share of its radius.
        side: f32 = 0,
        /// How far past the outline a strong limb carries its leaves and a weak one falls short of it, a share of the radius.
        reach: f32 = 0,
        /// How much higher its leaves may begin, a share of its height: on one side alone, all round, or between the two.
        under: f32 = 0,
        /// How much narrower than the outline it may be at its lowest leaves, 1 for a point.
        narrow: f32 = 0,

        /// A tree that has always stood alone: as far one from another as 25 of them on photographs, most of them oaks.
        pub const open: Form = .{ .wide = 0.2, .peak = 0.15, .side = 0.9, .reach = 0.4, .under = 0.35, .narrow = 0.3 };
    };

    fn dome(q: f32) f32 {
        return std.math.pow(f32, @max(1 - std.math.pow(f32, @abs(2.1 * q - 0.75) / 1.35, 2.4), 0), 0.5);
    }
};

pub const Tree = struct {
    /// The trunk, then its limbs, each before what grows out of it.
    wood: []Axis,
    /// The branches at their ends, for twigs and leaves.
    branches: []Axis,
};

/// Metres a limb grows at a time.
const step = 0.22;

const Skeleton = struct {
    at: std.ArrayList(V) = .empty,
    parent: std.ArrayList(u32) = .empty,

    fn add(s: *Skeleton, gpa: std.mem.Allocator, p: V, on: u32) !u32 {
        try s.at.append(gpa, p);
        try s.parent.append(gpa, on);
        return @intCast(s.at.items.len - 1);
    }
};

/// A crown's outline as one seed has it.
const Drawn = struct {
    c: Crown,
    lean: V,
    /// The outline's heights are drawn to this power, which moves its widest place.
    warp: f32 = 1,
    off: V = @splat(0),
    under: f32 = 0,
    /// Whether its leaves begin higher on one side, 0, or all round, 1.
    even: f32 = 0,
    side: f32 = 0,
    narrow: f32 = 0,
    /// Where each limb carries its leaves, and how far past the outline.
    heads: []const Head = &.{},

    const Head = struct { turn: f32, way: V, more: f32 };

    fn draw(p: *plant.Plant, given: Crown) !Drawn {
        var s: Drawn = .{ .c = given, .lean = p.stray(2) };
        const f = given.form;
        if (std.meta.eql(f, .{})) return s;
        const slim = @exp(f.wide * bell(p));
        s.c.wide *= slim;
        s.c.high /= std.math.pow(f32, slim, 0.35);
        // A dome is widest a little over a third of the way up.
        s.warp = @exp(std.math.e * f.peak * bell(p));
        // One that leans, hangs and tapers all at once stands on a stalk: they share what there is.
        const share: V = .{ p.random.float(f32), p.random.float(f32), p.random.float(f32) };
        const most = share / splat(@max(1, (share[0] + share[1] + share[2]) / 1.6));
        s.side = p.between(0, std.math.tau);
        s.off = V{ @cos(s.side), 0, @sin(s.side) } * splat(0.5 * s.c.wide * f.side * most[0]);
        s.under = f.under * most[1];
        s.even = p.random.float(f32);
        s.narrow = f.narrow * most[2];
        const heads = try p.gpa.alloc(Head, given.limbs);
        var turn = p.between(0, std.math.tau);
        for (heads, 0..) |*h, k| {
            // Seen from the crown's middle, which is above a limb's foot.
            const tilt = 0.35 + lerp(given.spread[0], given.spread[1], (@as(f32, @floatFromInt(k)) + 0.3) / @as(f32, @floatFromInt(given.limbs)));
            h.* = .{ .turn = turn, .way = .{ @cos(turn) * @sin(tilt), @cos(tilt), @sin(turn) * @sin(tilt) }, .more = f.reach * bell(p) };
            turn += plant.golden + 0.3 * p.random.floatNorm(f32);
        }
        s.heads = heads;
        return s;
    }

    /// About 1 up or down, never past 2.
    fn bell(p: *plant.Plant) f32 {
        return std.math.clamp(p.random.floatNorm(f32), -2, 2);
    }

    /// Metres from its middle to its side `q` of the way up, but for what each limb adds.
    fn wide(s: Drawn, q: f32) f32 {
        const w = 0.5 * s.c.wide * s.c.outline(if (s.warp == 1) q else std.math.pow(f32, std.math.clamp(q, 0, 1), s.warp));
        const below = @max(1 - q / 0.35, 0);
        return w * (1 - s.narrow * below * below);
    }

    /// Metres up to its lowest leaves on the side of `p`.
    fn low(s: Drawn, p: V) f32 {
        const turn = std.math.atan2(p[2], p[0]) - s.side;
        const f = 0.5 + 0.4 * @cos(turn + s.lean[2]) + 0.2 * @sin(2 * turn + s.lean[0]);
        return s.c.leafy + s.under * (s.c.high - s.c.leafy) * lerp(std.math.clamp(f, 0, 1), 0.7, s.even);
    }

    /// How far up it `p` is, 0 at the lowest leaves on that side to 1 at its top.
    fn up(s: Drawn, p: V) f32 {
        const foot = s.low(p);
        return (p[1] - foot) / (s.c.high - foot);
    }

    /// How far out of its axis `p` is, 1 on the crown's surface.
    fn depth(s: Drawn, p: V) f32 {
        const q = s.up(p);
        if (q <= 0 or q >= 1) return 9;
        const at = p - s.off * splat(q);
        const turn = std.math.atan2(at[2], at[0]);
        var out: f32 = 1;
        const from = unit(at - V{ 0, lerp(s.c.leafy, s.c.high, 0.4), 0 });
        for (s.heads) |h| out += h.more * @exp(6 * (plant.dot(from, h.way) - 1));
        const side = s.wide(q) * (1 + 0.10 * @sin(2 * turn + s.lean[0]) + 0.08 * @sin(3 * turn + s.lean[1] + 2 * q)) * out;
        return std.math.hypot(at[0], at[2]) / @max(side, 0.01);
    }
};

pub fn crown(p: *plant.Plant, given: Crown) !Tree {
    const gpa = p.gpa;
    const form = try Drawn.draw(p, given);
    const c = form.c;
    // As far as its longest limb may carry a mass.
    var room = 0.6 * c.wide + length(form.off);
    for (form.heads) |h| room = @max(room, (0.6 + 0.5 * h.more) * c.wide + length(form.off));
    const low: V = .{ -room, c.leafy, -room };
    const high: V = .{ room, c.high, room };
    const darts = 6000 * (room / (0.6 * c.wide)) * (room / (0.6 * c.wide));

    // The masses, just under the surface, so that the crown's outline swells and shade gathers between them.
    const Mass = struct {
        at: V,
        r: f32,
        phase: V,

        /// Its surface from its middle, towards `d`: swollen here and there, and flat underneath, where it is dark.
        fn side(m: @This(), d: V) V {
            const swell = 1 + 0.17 * (@sin(3.1 * d[0] + m.phase[0] + 1.2 * @sin(2.3 * d[2] + m.phase[1])) + @sin(3.7 * d[2] + m.phase[2] + 1.1 * @sin(2.9 * d[1] + m.phase[0])));
            return d * splat(m.r * swell) * V{ 1, if (d[1] < 0) 0.5 else 1, 1 };
        }
    };
    var masses: std.ArrayList(Mass) = .empty;
    const squash: V = .{ 1, 1 / c.flat, 1 };
    for (0..@intFromFloat(darts)) |k| {
        const q = low + (high - low) * V{ p.random.float(f32), p.random.float(f32), p.random.float(f32) };
        // The large ones first, then ever smaller ones into the gaps between them, or the sky shows through.
        const r = c.mass * lerp(1.35, 0.6, @as(f32, @floatFromInt(k)) / darts) * p.between(0.8, 1);
        const inside = form.depth(q) + 0.75 * r / @max(form.wide(form.up(q)), 0.01);
        if (inside > 1.05 or (inside < 0.72 and q[1] + r * c.flat < c.high - 0.3)) continue;
        if (q[1] + 0.8 * r * c.flat > c.high) continue;
        for (masses.items) |m| {
            if (length((m.at - q) * squash) < c.gap * (m.r + r)) break;
        } else try masses.append(gpa, .{ .at = q, .r = r, .phase = p.stray(3) });
    }
    if (masses.items.len == 0) return error.CrownTooSmall;

    // The ends of its branches, on the masses' outsides.
    const End = struct { at: V, out: V, on: u32 = 0 };
    var ends: std.ArrayList(End) = .empty;
    const heart: V = .{ 0, lerp(c.leafy, c.high, 0.35), 0 };
    for (0..200000) |_| {
        const m = masses.items[p.random.uintLessThan(usize, masses.items.len)];
        const d = unit(p.stray(1));
        // One in twelve strays into the sky between them.
        const r = if (p.random.uintLessThan(u32, 12) == 0) p.between(1, 1.5) else p.between(0.62, 1);
        const q = m.at + m.side(d) * splat(r) / squash;
        if (q[1] < 0.8 * c.leafy or q[1] < 0.25) continue;
        // Nothing grows in the shade inside a mass.
        const shaded = for (masses.items) |o| {
            if (length((q - o.at) * squash) < 0.6 * o.r) break true;
        } else false;
        if (shaded) continue;
        for (ends.items) |e| {
            if (length((e.at - q) * V{ 1, 1.25, 1 }) < c.apart) break;
        } else try ends.append(gpa, .{ .at = q, .out = unit(d * splat(0.9) + unit(q - heart) * splat(0.7) + V{ 0, 0.25, 0 }) });
    }

    // The trunk and the first of its limbs.
    var s: Skeleton = .{};
    var way = plant.up;
    var top = try s.add(gpa, @splat(0), 0);
    const leader = c.clear + c.leader * (c.high - c.clear);
    while (s.at.items[top][1] < leader) {
        way = unit(way + p.stray(c.wander) + V{ 0, 0.12, 0 });
        top = try s.add(gpa, s.at.items[top] + way * splat(step), top);
    }
    var turn = p.between(0, std.math.tau);
    for (0..c.limbs) |k| {
        const f = (@as(f32, @floatFromInt(k)) + p.between(0, 0.6)) / @as(f32, @floatFromInt(c.limbs));
        const y = lerp(c.clear, leader, f);
        var on: u32 = 0;
        while (on < top and s.at.items[on][1] < y) on += 1;
        turn = if (form.heads.len > 0) form.heads[k].turn else turn + (plant.golden + 0.3 * p.random.floatNorm(f32));
        const tilt = lerp(c.spread[0], c.spread[1], f) + 0.12 * p.random.floatNorm(f32);
        var to = unit(V{ @cos(turn) * @sin(tilt), @cos(tilt), @sin(turn) * @sin(tilt) });
        // Heavy limbs sweep one way for a while, then another.
        var bend = p.stray(0.05);
        for (0..200) |_| {
            const next = s.at.items[on] + to * splat(step);
            if (next[1] < 0.6 * c.clear or form.depth(.{ next[0], @max(next[1], form.low(next) + 0.1), next[2] }) > 0.62) break;
            on = try s.add(gpa, next, on);
            bend = bend * splat(0.8) + p.stray(0.05);
            to = unit(to + bend + V{ 0, 0.02, 0 });
        }
    }

    // From there they reach for the ends.
    const n = ends.items.len;
    const near = try gpa.alloc(u32, n);
    const far = try gpa.alloc(f32, n);
    const waiting = try gpa.alloc(bool, n);
    @memset(waiting, true);
    @memset(far, std.math.inf(f32));
    // No node forks more than once, nor does the next one on either side: a limb goes on and gives off another now and then,
    // and does not end in a bunch of spokes.
    var children: std.ArrayList(u8) = .empty;
    try children.appendNTimes(gpa, 0, s.at.items.len);
    for (s.parent.items[1..]) |on| children.items[on] += 1;
    var seen: usize = 0;
    while (true) {
        for (ends.items, near, far, waiting) |e, *b, *d, w| {
            // Its nearest is taken: it asks all of them again.
            const again = w and seen > 0 and children.items[b.*] > 1;
            if (again) d.* = std.math.inf(f32);
            const from = if (again) 0 else seen;
            for (s.at.items[from..], children.items[from..], from..) |q, taken, i| {
                const off = length(e.at - q);
                // The trunk stays bare.
                if (off < d.* and taken < 2 and (i > top or q[1] > c.clear)) {
                    d.* = off;
                    b.* = @intCast(i);
                }
            }
        }
        seen = s.at.items.len;
        const pull = try gpa.alloc(V, seen);
        @memset(pull, @splat(0));
        for (ends.items, near, far, waiting) |*e, b, d, *w| if (w.*) {
            if (d < 0.8 * c.branch) {
                e.on = b;
                w.* = false;
            } else pull[b] += unit(e.at - s.at.items[b]);
        };
        for (pull, 0..) |x, i| if (length(x) > 0) {
            // Two that pull as hard each way would hold it for ever; the stray decides.
            const back = unit(s.at.items[i] - s.at.items[s.parent.items[i]]);
            _ = try s.add(gpa, s.at.items[i] + unit(unit(x) + back * splat(0.35) + p.stray(0.2) + V{ 0, 0.05, 0 }) * splat(step), @intCast(i));
            children.items[i] += 1;
            try children.append(gpa, 0);
            if (children.items[i] == 2) {
                children.items[s.parent.items[i]] = 2;
                for (s.parent.items[1..], 1..) |on, k| if (on == i and children.items[k] == 1) {
                    children.items[k] = 2;
                };
            }
        };
        if (s.at.items.len == seen) break;
        if (s.at.items.len > 200000) return error.CrownNeverFilled;
    }

    // Thickness by what each feeds, and each limb on along its thickest.
    const count = s.at.items.len;
    const fed = try gpa.alloc(f32, count);
    @memset(fed, 0);
    for (ends.items) |e| fed[e.on] += 1;
    var i = count;
    while (i > 1) {
        i -= 1;
        fed[s.parent.items[i]] += fed[i];
    }
    const main = try gpa.alloc(u32, count);
    @memset(main, 0);
    for (1..count) |k| {
        const on = s.parent.items[k];
        if (fed[k] > 0 and (main[on] == 0 or fed[k] > fed[main[on]])) main[on] = @intCast(k);
    }
    const thin = 0.0075;
    const power = @log(c.trunk / thin) / @log(@as(f32, @floatFromInt(n)));
    for (0..2) |_| for (1..count) |k| if (main[k] != 0) {
        s.at.items[k] = splat(0.5) * s.at.items[k] + splat(0.25) * (s.at.items[s.parent.items[k]] + s.at.items[main[k]]);
    };

    var wood: std.ArrayList(Axis) = .empty;
    // No limb moves once another points at it.
    try wood.ensureTotalCapacity(gpa, count);
    const owner = try gpa.alloc(u32, count);
    for (0..count) |k| {
        const on = s.parent.items[k];
        if (fed[k] == 0 or (k > 0 and main[on] == k)) continue;
        var points: std.ArrayList(V) = .empty;
        var radii: std.ArrayList(f32) = .empty;
        // The trunk goes on down into the ground.
        try points.append(gpa, if (k == 0) .{ 0, -0.35, 0 } else s.at.items[on]);
        try radii.append(gpa, thin * std.math.pow(f32, fed[k], power));
        var x: u32 = @intCast(k);
        while (true) : (x = main[x]) {
            owner[x] = @intCast(wood.items.len);
            try points.append(gpa, s.at.items[x]);
            try radii.append(gpa, thin * std.math.pow(f32, fed[x], power));
            if (main[x] == 0) break;
        }
        // A limb does not shrink all at once where one leaves it.
        const r = radii.items;
        for (0..3) |_| for (1..r.len -| 1) |j| {
            r[j] = 0.5 * r[j] + 0.25 * (r[j - 1] + r[j + 1]);
        };
        wood.appendAssumeCapacity(.{
            .points = points.items,
            .radii = r,
            .on = if (k == 0) null else &wood.items[owner[on]],
            .gnarl = c.gnarl,
            .foot = if (k == 0) c.foot else null,
            .phase = p.stray(3),
        });
    }

    const branches = try gpa.alloc(Axis, n);
    for (branches, ends.items) |*b, e| {
        // From just under the bark: a branch that began in a trunk's middle would have a third of its leaves in the wood.
        const middle = s.at.items[e.on];
        const from = middle + unit(e.at - middle) * splat(@min(0.8 * thin * std.math.pow(f32, fed[e.on], power), 0.6 * length(e.at - middle)));
        const reach = e.at - from;
        const long = @max(length(reach), 0.45 * c.branch) + 0.3 * c.branch;
        // Off the limb at an angle, then round to the light.
        b.* = try p.grow(.{ .at = from, .way = unit(reach) + e.out * splat(0.25), .long = long, .thick = .{ thin, 0.0028 }, .wander = 0.3, .pull = e.out * splat(0.9), .steps = @intFromFloat(@max(3, long / 0.16)), .on = &wood.items[owner[e.on]] });
    }
    return .{ .wood = wood.items, .branches = branches };
}

test "a crown strays from the outline only by the numbers its recipe gives" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const plain: Crown = .{ .high = 12, .wide = 10, .clear = 2, .leafy = 1.8, .trunk = 0.3 };
    var most: f32 = 0;
    for (0..24) |seed| {
        var random: std.Random.DefaultPrng = .init(seed);
        var same = random;
        var p: plant.Plant = .{ .gpa = arena.allocator(), .random = random.random(), .mesh = .{ .gpa = arena.allocator() } };
        // None: the outline as it is, and nothing drawn from the row but what always was, so an old recipe's seeds keep their trees.
        const old: Drawn = try .draw(&p, plain);
        for (0..3) |_| _ = same.random().floatNorm(f32);
        try std.testing.expectEqual(same.random().int(u64), random.random().int(u64));
        const q = 0.3;
        const swell = 1 + 0.10 * @sin(old.lean[0]) + 0.08 * @sin(old.lean[1] + 2 * q);
        const side: V = .{ 0.5 * plain.wide * plain.outline(q) * swell, plain.leafy + q * (plain.high - plain.leafy), 0 };
        try std.testing.expectApproxEqAbs(1, old.depth(side), 1e-4);
        // Each strays, and none so far that it would stand on a stalk.
        var other = plain;
        other.form = .{ .wide = 0.15, .peak = 0.1, .side = 0.8, .reach = 0.3, .under = 0.2, .narrow = 0.45 };
        const new: Drawn = try .draw(&p, other);
        most = @max(most, @abs(new.depth(side + new.off * splat(q)) - 1));
        try std.testing.expect(length(new.off) <= 0.4 * new.c.wide and new.low(side) >= plain.leafy);
        try std.testing.expect(length(new.off) / (0.4 * new.c.wide) + new.under / 0.2 + new.narrow / 0.45 <= 1.61);
    }
    try std.testing.expect(most > 0.1);
}
