//! What people wear, cut out of their own skin: a shirt, a jacket and trousers that hang on them and fold where they bend, and
//! gloves. A garment's image repeats by the metre, so its cloth can be any material.

const std = @import("std");
const vec = @import("material").space;
const surface = @import("surface.zig");
const pose = @import("pose.zig");
const trim = @import("trim.zig");
const joined = @import("shoe.zig").joined;
const V = vec.V;
const splat = vec.splat;
const smooth = vec.smooth;
const Surface = surface.Surface;

pub const Garment = struct {
    /// Metres of cloth to one repeat of its material: the recipe's `size`.
    tile: f32 = 1,
    /// 0 lies close, 1 is an outdoor jacket, 2 far too large. Gloves have none.
    loose: f32 = 1,
    /// For a jacket: it is a shirt with a collar, snaps and pockets, whose sleeves end wide above the elbow.
    shirt: bool = false,
    /// For trousers: they are shorts.
    short: bool = false,
};

/// The quads of `all` where `within`, the metres to the garment's edge, is above 0, and that edge made even. -1 is nowhere near.
fn cut(gpa: std.mem.Allocator, all: Surface, context: anytype, within: fn (@TypeOf(context), V) f32) !Surface {
    const Context = @TypeOf(context);
    var s = try all.only(gpa, context, struct {
        fn f(c: Context, of: Surface, i: usize) bool {
            var sum: f32 = 0;
            for (of.quads[i]) |k| sum += within(c, of.points[k]);
            return sum > 0;
        }
    }.f);
    // Its own points, so that what is worked out for each is not done for the whole body.
    const numbers = try gpa.alloc(u32, s.points.len);
    @memset(numbers, std.math.maxInt(u32));
    var kept: std.ArrayList(u32) = .empty;
    const quads = try gpa.alloc([4]u32, s.quads.len);
    for (quads, s.quads) |*to, q| for (to, q) |*k, i| {
        if (numbers[i] == std.math.maxInt(u32)) {
            numbers[i] = @intCast(kept.items.len);
            try kept.append(gpa, i);
        }
        k.* = numbers[i];
    };
    s.quads = quads;
    s.points = try some(V, gpa, s.points, kept.items);
    s.regions = try some(@typeInfo(@TypeOf(s.regions)).pointer.child, gpa, s.regions, kept.items);
    if (s.moves.len > 0) s.moves = try some(pose.Move, gpa, s.moves, kept.items);
    if (s.follows.len > 0) s.follows = try some(@import("material").Follow, gpa, s.follows, kept.items);
    s.normals = &.{};
    s.open = &.{};
    try s.findNormals(gpa);
    const rim = try s.rim(gpa);
    for (s.points, s.normals, rim) |*p, n, end| {
        const d = within(context, p.*);
        if (!end or @abs(d) > 0.03) continue;
        // Along the skin to the edge, whichever way that is nearest.
        const h = 0.001;
        var up: V = undefined;
        inline for (0..3) |c| {
            var q = p.*;
            q[c] += h;
            up[c] = (within(context, q) - d) / h;
        }
        up -= n * splat(vec.dot(up, n));
        p.* -= up * splat(d / @max(vec.dot(up, up), 0.2));
    }
    // Corners of the net that came to lie across it are drawn out along it.
    const sums = try gpa.alloc(V, s.points.len);
    const counts = try gpa.alloc(f32, s.points.len);
    for (0..4) |_| {
        @memcpy(sums, s.points);
        @memset(counts, 1);
        for (s.quads) |q| for (0..4) |k| for ([_]u32{ q[(k + 1) % 4], q[(k + 3) % 4] }) |i| if (rim[q[k]] and rim[i]) {
            sums[q[k]] += s.points[i];
            counts[q[k]] += 1;
        };
        for (s.points, sums, counts) |*p, sum, c| p.* = sum / splat(c);
    }
    return s;
}

fn some(comptime T: type, gpa: std.mem.Allocator, of: []const T, which: []const u32) ![]T {
    const out = try gpa.alloc(T, which.len);
    for (out, which) |*o, i| o.* = of[i];
    return out;
}

/// Lays a cloth's image over it, `tile` metres to a repeat.
pub fn byTheMetre(gpa: std.mem.Allocator, s: *Surface, tile: f32) !void {
    var area: f64 = 0;
    var flat: f64 = 0;
    for (s.quads, s.uvs) |q, uv| {
        area += vec.length(vec.cross(s.points[q[2]] - s.points[q[0]], s.points[q[3]] - s.points[q[1]]));
        flat += @abs((uv[2][0] - uv[0][0]) * (uv[3][1] - uv[1][1]) - (uv[2][1] - uv[0][1]) * (uv[3][0] - uv[1][0]));
    }
    const by: f32 = @floatCast(@sqrt(area / flat) / tile);
    const uvs = try gpa.alloc([4][2]f32, s.uvs.len);
    for (uvs, s.uvs) |*o, uv| for (o, uv) |*t, u| {
        t.* = .{ u[0] * by, u[1] * by };
    };
    s.uvs = uvs;
}

/// Metres outside the neckline: a ring about the neck, lower in front.
pub fn neckline(eyes: V, p: V) f32 {
    const q = p - eyes;
    return std.math.hypot(q[0], 0.85 * (q[2] + 0.088)) - 0.076 + 0.9 * (-0.184 - q[1]);
}

/// A plain knitted shirt with a round neck and short sleeves; `under` is what they wear beneath it.
pub fn shirt(gpa: std.mem.Allocator, all: Surface, limbs: Limbs, under: ?Surface) !Surface {
    const within = struct {
        fn f(l: Limbs, p: V) f32 {
            const neck = neckline(l.eyes, p) + 0.013;
            if (l.arm(p)) return @min(neck, -l.bare(p));
            return @min(neck, p[1] - (l.eyes[1] - 0.73 * size(l.eyes)));
        }
    }.f;
    var s = try cut(gpa, all, limbs, within);
    const sewn = try hang(gpa, &s, .{ .off = 0.013, .slack = 0.05, .gap = 0.0035, .far = 0.05, .loose = 0.9, .band = 0.018, .within = within }, limbs, 1, under);
    var outer = s;
    outer.points = s.points[0..sewn.points.len];
    outer.quads = s.quads[0..sewn.quads];
    outer.uvs = s.uvs[0..sewn.quads];
    // About the neck it is pressed: a knit gives there, where cloth would pucker.
    const hung = try gpa.dupe(V, outer.points);
    try outer.smoothed(gpa, 30);
    for (outer.points, hung, sewn.points) |*p, was_at, was| p.* = vec.mix(was_at, p.*, smooth(0.060, 0.030, neckline(limbs.eyes, was)));
    try outer.findNormals(gpa);
    // Its edges are bands sewn on, thicker than the rest.
    for (outer.points, outer.normals, sewn.points) |*p, n, was| {
        const in = within(limbs, was) - 0.013;
        p.* += n * splat(0.0008 * smooth(0.0190, 0.0130, in));
    }
    // What is turned in at the edges goes with that.
    var next = outer.points.len;
    for (outer.points, outer.normals, try rings(gpa, outer, turned)) |p, n, r| if (r <= turned) {
        s.points[next] = p - n * splat(0.0009);
        next += 1;
    };
    std.debug.assert(next == s.points.len);
    try s.findNormals(gpa);
    try byTheMetre(gpa, &s, 0.032);
    return s;
}

/// Where the garments end, in metres as he stands: his wrists and elbows, left and right.
pub const Limbs = struct {
    wrists: [2]V,
    elbows: [2]V,
    eyes: V,
    /// The end of each short sleeve, and the way the arm runs there.
    sleeves: ?[2][2]V = null,

    /// With sleeves that end `above` metres above the elbow, whose arms hang from `shoulders`.
    pub fn short(l: Limbs, shoulders: [2]V, above: f32) Limbs {
        var ends: [2][2]V = undefined;
        for (&ends, l.elbows, shoulders) |*s, elbow, shoulder| {
            const way = vec.unit(elbow - shoulder);
            s.* = .{ elbow - way * splat(above), way };
        }
        var out = l;
        out.sleeves = ends;
        return out;
    }
    /// Metres past a jacket's sleeve, down the arm on the side `p` is on.
    pub fn bare(l: Limbs, p: V) f32 {
        const s = (l.sleeves orelse return pastWrist(l, p) + 0.012)[if (p[0] > 0) 0 else 1];
        return vec.dot(p - s[0], s[1]);
    }
    /// Whether that is what ends a jacket there: on the arm, or above it.
    /// shortcut: by where that is on people of usual weight; a chest over 44 cm wide in a short sleeve would be cut.
    fn arm(l: Limbs, p: V) bool {
        const large = size(l.eyes);
        return @abs(p[0]) > 0.33 * large or p[1] > l.eyes[1] - 0.35 * large or (l.sleeves != null and @abs(p[0]) > 0.22 * large and p[1] > l.elbows[0][1] - 0.06);
    }
};
/// How large somebody is whose eyes these are; the places of seams are for 1.
pub fn size(eyes: V) f32 {
    return eyes[1] / 1.604;
}

/// Metres past the wrist on the hand of the side `p` is on.
fn pastWrist(l: Limbs, p: V) f32 {
    const side: usize = if (p[0] > 0) 0 else 1;
    return vec.dot(p - l.wrists[side], vec.unit(l.wrists[side] - l.elbows[side]));
}

/// Has the end of each sleeve go with the forearm, as a ring does, whichever way the hand turns in it: moved as the skin there is,
/// it would crumple in the wrist's own creases.
fn cuffs(s: *Surface, l: Limbs) void {
    const Row = @Vector(12, f32);
    for ([_]f32{ 1, -1 }) |side| {
        var sum: Row = @splat(0);
        var n: f32 = 0;
        for (s.points, s.moves) |p, m| if (p[0] * side > 0.33 and @abs(pastWrist(l, p) + 0.045) < 0.012) {
            sum += @as(Row, m);
            n += 1;
        };
        if (n == 0) continue;
        for (s.points, s.moves) |p, *m| if (p[0] * side > 0.33) {
            const much = smooth(-0.055, -0.035, pastWrist(l, p));
            m.* = @as(Row, m.*) * @as(Row, @splat(1 - much)) + sum * @as(Row, @splat(much / n));
        };
    }
}

/// How a garment hangs, in metres: how far off the skin it is sewn, the least and most it may be from there, and the height, as
/// he stands, below which its ends hang free instead of being bands, `band` wide. It is `slack` too long down each limb, a share, and
/// a cord draws a free end in by `cord` of its length, or it is cut wider there by `flare` metres. `within` is as for `cut`.
const Hang = struct {
    off: f32,
    slack: f32,
    gap: f32,
    far: f32,
    loose: f32,
    band: f32,
    cord: f32 = 0,
    flare: f32 = 0,
    within: fn (Limbs, V) f32,
    /// Whether `p` is in a band, which stays where it is put.
    fn banded(how: Hang, limbs: Limbs, p: V, end: bool) bool {
        return p[1] > how.loose and (end or how.within(limbs, p) < how.band) and (limbs.sleeves == null or @abs(p[0]) < 0.2);
    }
};

/// `under` is what he wears beneath it. A shirt has snaps too.
pub fn jacket(gpa: std.mem.Allocator, all: Surface, limbs: Limbs, garment: Garment, under: ?Surface) !struct { cloth: Surface, buttons: ?Surface = null } {
    const within = struct {
        fn f(l: Limbs, p: V) f32 {
            // By half, so that the whole of a collar is a band.
            const q = p - l.eyes;
            // A long chin reaches as far out as a collar does: in front it ends below that.
            const collar = @min(0.5 * (neckline(l.eyes, p) + 0.05), @max(-0.150 - q[1], -0.045 - q[2]));
            const large = size(l.eyes);
            if (l.arm(p)) return @min(collar, -l.bare(p));
            return @min(collar, p[1] - (l.eyes[1] - 0.81 * large));
        }
    }.f;
    if (garment.shirt) {
        const open = struct {
            fn f(l: Limbs, p: V) f32 {
                const q = p - l.eyes;
                // Its top snap is undone, or a chin that bows would squeeze it out.
                return @min(within(l, p), if (q[2] < -0.07) 1 else @abs(q[0]) - 0.5 * (q[1] - trim.top * size(l.eyes)));
            }
        }.f;
        var s = try cut(gpa, all, limbs, open);
        const sewn = try hang(gpa, &s, .{ .off = 0.022, .slack = 0.12, .gap = 0.006, .far = 0.08, .loose = 0.9, .band = 0.012, .within = open }, limbs, garment.loose, under);
        try byTheMetre(gpa, &s, garment.tile);
        const sewn_on = try trim.shirt(gpa, s, sewn.points, sewn.quads, limbs.eyes, garment.tile);
        return .{ .cloth = try joined(gpa, &.{ s, sewn_on.cloth }), .buttons = sewn_on.buttons };
    }
    var s = try cut(gpa, all, limbs, within);
    _ = try hang(gpa, &s, .{ .off = 0.024, .slack = 0.24, .gap = 0.012, .far = 0.09, .loose = 0.9, .band = 0.022, .cord = 0.10, .within = within }, limbs, garment.loose, under);
    try byTheMetre(gpa, &s, garment.tile);
    return .{ .cloth = s };
}

pub fn trousers(gpa: std.mem.Allocator, all: Surface, limbs: Limbs, garment: Garment, under: ?Surface) !Surface {
    return switch (garment.short) {
        inline else => |short| legs(short, gpa, all, limbs, garment, under),
    };
}

fn legs(comptime short: bool, gpa: std.mem.Allocator, all: Surface, limbs: Limbs, garment: Garment, under: ?Surface) !Surface {
    const within = struct {
        fn f(l: Limbs, p: V) f32 {
            return if (@abs(p[0]) > 0.33 * size(l.eyes)) -1 else @min(waist(l.eyes) - p[1], p[1] - if (short) thigh(l.eyes) else 0.095);
        }
    }.f;
    var s = try cut(gpa, all, limbs, within);
    // Close to him as far down as a jacket covers it; shorts hang free from the waistband.
    _ = try hang(gpa, &s, .{ .off = 0.015, .slack = 0.08, .gap = 0.005, .far = 0.05, .loose = if (short) 0.8 else 0.5, .band = if (short) 0.04 else 0.20, .flare = 0.024, .within = within }, limbs, garment.loose, under);
    try byTheMetre(gpa, &s, garment.tile);
    return s;
}

/// Where trousers begin and shorts end, metres up as he stands.
pub fn waist(eyes: V) f32 {
    return eyes[1] - 0.64 * size(eyes);
}
pub fn thigh(eyes: V) f32 {
    return 0.55 * size(eyes);
}

/// A tube of thin jersey about the neck, half as long again as that, so it lies in rings. It ends beneath a shirt's collar.
pub fn gaiter(gpa: std.mem.Allocator, all: Surface, limbs: Limbs, garment: Garment) !Surface {
    const within = struct {
        fn f(l: Limbs, p: V) f32 {
            const q = p - l.eyes;
            // From under the chin up to the nape.
            return @min(0.012 - neckline(l.eyes, p), -0.138 - 0.42 * (q[2] + 0.04) - q[1]);
        }
    }.f;
    var s = try cut(gpa, all, limbs, within);
    _ = try hang(gpa, &s, .{ .off = 0.006, .slack = 1.4, .gap = 0.002, .far = 0.013, .loose = 0.9, .band = 0, .within = within }, limbs, garment.loose, null);
    try byTheMetre(gpa, &s, garment.tile);
    return s;
}

/// Quads from its edges in a garment is double.
const turned = 6;

/// Lets a garment settle on the posed body: threads that keep their length, too long for the bends they lie in, pushed out by the
/// skin and drawn down by their weight (Müller et al. 2007). Big folds come first, on a coarse net, and finer ones after.
/// Returned is where its first points were as it was sewn, and how many quads those have before the hems'.
/// shortcut: cloth feels what is `under` it and the skin it covers, not its own folds nor other skin; fine for what touches at a bend.
fn hang(gpa: std.mem.Allocator, s: *Surface, comptime how: Hang, limbs: Limbs, loose: f32, under: ?Surface) !struct { points: []const V, quads: usize } {
    const off = how.gap + (how.off - how.gap) * loose;
    try s.findNormals(gpa);
    try s.smoothed(gpa, 6);
    try s.findNormals(gpa);
    // The skin where it goes, and its garment as it was sewn.
    var sewn = s.*;
    sewn.moves = &.{};
    sewn.points = try gpa.dupe(V, s.points);
    const wider = try gpa.alloc(f32, s.points.len);
    // About the neck it is cut as narrow as the band there, or the rest would pucker away from it.
    for (wider, sewn.points) |*w, p| w.* = std.math.lerp(@min(off, 1.2 * how.gap), off, smooth(-0.02, 0.09, neckline(limbs.eyes, p))) + how.flare * smooth(0.8 * how.loose, 0.3 * how.loose, p[1]);
    for (sewn.points, s.normals, wider) |*p, n, w| p.* += n * splat(w);
    if (s.moves.len > 0) {
        cuffs(s, limbs);
        for (s.points, s.moves) |*p, m| p.* = pose.moved(m, p.*);
    }
    s.moves = &.{};
    // Skin moved by bones has corners at an elbow; flesh has none.
    try s.smoothed(gpa, 4);
    try s.findNormals(gpa);
    var skin = s.*;
    skin.points = try gpa.dupe(V, s.points);
    for (s.points, s.normals, 0..) |*p, n, i| {
        // Nothing buckles that is quite even.
        const luck = vec.noise(sewn.points[i] * splat(35), 77) - 0.5;
        p.* += n * splat(wider[i] * (1 + 0.5 * luck));
    }
    for ([_]usize{ 500, 160 }, 0..) |rounds, level| {
        if (level > 0) {
            skin = try skin.finer(gpa);
            sewn = try sewn.finer(gpa);
            s.* = try s.finer(gpa);
        }
        try skin.findNormals(gpa);
        try settle(gpa, s, skin, sewn, how, limbs, loose, under, rounds);
    }
    try iron(gpa, s.*, try rings(gpa, s.*, 2), 6);
    s.* = try s.finer(gpa);
    // Rounding its corners drew it in again.
    const sewn_finer = try sewn.finer(gpa);
    if (under) |of| {
        const u: Under = try .init(gpa, of);
        for (0..3) |_| for (s.points, sewn_finer.points) |*p, was| {
            p.* = u.clear(u.near(p.*) orelse continue, p.*, if (how.banded(limbs, was, false)) 0.25 * how.gap else 0.5 * how.gap);
        };
    }
    const quads = s.quads.len;
    s.* = try turnedIn(gpa, s.*, 0.25 * how.gap, turned);
    try s.findNormals(gpa);
    return .{ .points = sewn_finer.points, .quads = quads };
}

/// How many quads each point lies in from an open edge, up to `most`; past that, one more.
fn rings(gpa: std.mem.Allocator, s: Surface, most: u8) ![]u8 {
    const ring = try gpa.alloc(u8, s.points.len);
    for (ring, try s.rim(gpa)) |*r, end| r.* = if (end) 0 else most + 1;
    for (0..most) |r| for (s.quads) |q| {
        const touches = for (q) |i| {
            if (ring[i] == r) break true;
        } else false;
        if (touches) for (q) |i| {
            ring[i] = @min(ring[i], r + 1);
        };
    };
    return ring;
}

/// Irons the cloth along its open edges flat, whose points move along the edge alone: corners of the net that were drawn out along
/// it may lie folded over.
fn iron(gpa: std.mem.Allocator, s: Surface, ring: []const u8, rounds: usize) !void {
    const sums = try gpa.alloc(V, s.points.len);
    const counts = try gpa.alloc(f32, s.points.len);
    for (0..rounds) |_| {
        @memcpy(sums, s.points);
        @memset(counts, 1);
        for (s.quads) |q| for (0..4) |k| for ([_]u32{ q[(k + 1) % 4], q[(k + 3) % 4] }) |i| if (ring[q[k]] > 0 or ring[i] == 0) {
            sums[q[k]] += s.points[i];
            counts[q[k]] += 1;
        };
        for (s.points, sums, counts, ring) |*p, sum, c, r| if (r <= 2) {
            p.* = sum / splat(c);
        };
    }
}

/// `s` with its open edges folded in: its outer `count` rings of quads once more, `thick` metres further in, and joined to it round the edge.
pub fn turnedIn(gpa: std.mem.Allocator, from: Surface, thick: f32, count: u8) !Surface {
    var s = from;
    const ring = try rings(gpa, s, count);
    try iron(gpa, s, ring, 8);
    try s.findNormals(gpa);
    var points: std.ArrayList(V) = .empty;
    var quads: std.ArrayList([4]u32) = .empty;
    var uvs: std.ArrayList([4][2]f32) = .empty;
    try points.appendSlice(gpa, s.points);
    try quads.appendSlice(gpa, s.quads);
    try uvs.appendSlice(gpa, s.uvs);
    var follows: std.ArrayList(@import("material").Follow) = .empty;
    try follows.appendSlice(gpa, s.follows);
    const inside = try gpa.alloc(u32, s.points.len);
    for (inside, ring, s.points, s.normals, 0..) |*to, r, p, n, i| if (r <= count) {
        to.* = @intCast(points.items.len);
        try points.append(gpa, p - n * splat(thick));
        if (s.follows.len > 0) try follows.append(gpa, s.follows[i]);
    };
    var ways: std.AutoHashMapUnmanaged([2]u32, void) = .empty;
    for (s.quads) |q| for (0..4) |k| try ways.put(gpa, .{ q[k], q[(k + 1) % 4] }, {});
    for (s.quads, s.uvs) |q, uv| {
        const furthest = @max(ring[q[0]], ring[q[1]], ring[q[2]], ring[q[3]]);
        if (furthest > count) continue;
        try quads.append(gpa, .{ inside[q[3]], inside[q[2]], inside[q[1]], inside[q[0]] });
        try uvs.append(gpa, .{ uv[3], uv[2], uv[1], uv[0] });
        for (0..4) |k| {
            const a, const b = .{ q[k], q[(k + 1) % 4] };
            if (ways.contains(.{ b, a })) continue;
            try quads.append(gpa, .{ b, a, inside[a], inside[b] });
            try uvs.append(gpa, .{ uv[(k + 1) % 4], uv[k], uv[k], uv[(k + 1) % 4] });
        }
    }
    return .{ .points = points.items, .regions = &.{}, .follows = follows.items, .quads = quads.items, .uvs = uvs.items };
}

/// What lies under a cloth, found by where it is.
pub const Under = struct {
    const cell = 0.06;
    of: Surface,
    cells: std.AutoHashMapUnmanaged([3]i32, std.ArrayList(u32)) = .empty,

    fn at(p: V) [3]i32 {
        return .{ @intFromFloat(@floor(p[0] / cell)), @intFromFloat(@floor(p[1] / cell)), @intFromFloat(@floor(p[2] / cell)) };
    }
    pub fn init(gpa: std.mem.Allocator, of: Surface) !Under {
        var u: Under = .{ .of = of };
        // What lies on folds is kept off by all of them together: a single one's sides would push it both ways.
        u.of.points = try gpa.dupe(V, of.points);
        try u.of.smoothed(gpa, 16);
        try u.of.findNormals(gpa);
        u.of.points = of.points;
        for (of.points, 0..) |p, i| {
            const got = try u.cells.getOrPutValue(gpa, at(p), .empty);
            try got.value_ptr.append(gpa, @intCast(i));
        }
        return u;
    }
    /// The point of it nearest to `p`, if one is within a cell's width.
    pub fn near(u: Under, p: V) ?u32 {
        const c = at(p);
        var best: ?u32 = null;
        var least: f32 = cell;
        for (0..27) |k| {
            const step = [3]i32{ @intCast(k % 3), @intCast(k / 3 % 3), @intCast(k / 9) };
            const list = u.cells.get(.{ c[0] + step[0] - 1, c[1] + step[1] - 1, c[2] + step[2] - 1 }) orelse continue;
            for (list.items) |i| {
                const far = vec.length(p - u.of.points[i]);
                if (far < least) {
                    least = far;
                    best = i;
                }
            }
        }
        return best;
    }
    /// `p` at least `gap` metres clear of its point `i`.
    pub fn clear(u: Under, i: u32, p: V, gap: f32) V {
        const out = vec.dot(p - u.of.points[i], u.of.normals[i]);
        return if (out < gap and out > -cell) p + u.of.normals[i] * splat(gap - out) else p;
    }
};

const Thread = struct { a: u32, b: u32, long: f32, stiff: f32 };
const Cloth = struct {
    points: []const V,
    slack: f32,
    /// The way the left arm hangs.
    arm: V,

    fn thread(c: Cloth, a: u32, b: u32, stiff: f32) Thread {
        const d = c.points[b] - c.points[a];
        const x = c.points[a][0];
        const down = if (@abs(x) < 0.22) V{ 0, 1, 0 } else V{ std.math.copysign(c.arm[0], x), c.arm[1], c.arm[2] };
        const share = vec.dot(d, down) / @max(vec.length(d), 1e-9);
        // An arm bends more than a back does.
        const slack = c.slack * @as(f32, if (@abs(x) < 0.22) 0.35 else 1);
        return .{ .a = a, .b = b, .long = vec.length(d) * (1 + slack * share * share), .stiff = stiff };
    }
};

fn settle(gpa: std.mem.Allocator, s: *Surface, skin: Surface, sewn: Surface, comptime how: Hang, limbs: Limbs, loose: f32, under: ?Surface, rounds: usize) !void {
    const cloth: Cloth = .{ .points = sewn.points, .slack = how.slack * loose, .arm = vec.unit(limbs.wrists[0] - limbs.elbows[0]) };
    var threads: std.ArrayList(Thread) = .empty;
    var edges: std.AutoArrayHashMapUnmanaged([2]u32, void) = .empty;
    const nearby = try gpa.alloc([4]u32, s.points.len);
    const count = try gpa.alloc(u8, s.points.len);
    @memset(count, 0);
    const rim = try s.rim(gpa);
    var beside: std.AutoHashMapUnmanaged([2]u32, void) = .empty;
    for (s.quads) |q| {
        for (0..2) |k| {
            try threads.append(gpa, cloth.thread(q[k], q[k + 2], 0.35));
            try beside.put(gpa, .{ @min(q[k], q[k + 2]), @max(q[k], q[k + 2]) }, {});
        }
        for (0..4) |k| {
            const a = @min(q[k], q[(k + 1) % 4]);
            const b = @max(q[k], q[(k + 1) % 4]);
            if ((try edges.getOrPut(gpa, .{ a, b })).found_existing) continue;
            try threads.append(gpa, cloth.thread(a, b, 1));
            if (rim[a] and rim[b] and sewn.points[a][1] < how.loose) threads.items[threads.items.len - 1].long *= 1 - how.cord;
            for ([_][2]u32{ .{ a, b }, .{ b, a } }) |e| if (count[e[0]] < 4) {
                nearby[e[0]][count[e[0]]] = e[1];
                count[e[0]] += 1;
            };
        }
    }
    // A band round the limb stays where it is put.
    const held = try gpa.alloc(f32, s.points.len);
    for (held, sewn.points, rim) |*h, p, end| {
        h.* = if (how.banded(limbs, p, end)) 1.2 * how.gap else 0;
    }
    // Two threads on from each other hold the cloth out of sharp bends.
    for (nearby, count) |n, c| for (0..c) |i| for (0..i) |k| {
        if (c != 4 or beside.contains(.{ @min(n[i], n[k]), @max(n[i], n[k]) })) continue;
        try threads.append(gpa, cloth.thread(n[i], n[k], 0.2));
    };
    // Each round starts elsewhere among them, or the cloth would lean the way they are listed.
    var random: std.Random.DefaultPrng = .init(5);
    random.random().shuffle(Thread, threads.items);
    const was = try gpa.dupe(V, s.points);
    const beneath: ?Under = if (under) |u| try .init(gpa, u) else null;
    const nearest = try gpa.alloc(?u32, s.points.len);
    @memset(nearest, null);
    for (0..rounds) |round| {
        if (beneath) |u| if (round % 8 == 0) for (s.points, nearest) |p, *to| {
            to.* = u.near(p);
        };
        for (s.points, was) |*p, *w| {
            const go = (p.* - w.*) * splat(0.94);
            w.* = p.*;
            p.* += go + V{ 0, -2e-5, 0 };
        }
        for (0..4) |_| {
            for (threads.items) |t| {
                const d = s.points[t.b] - s.points[t.a];
                const now = vec.length(d);
                const by = d * splat(0.5 * t.stiff * (now - t.long) / @max(now, 1e-6));
                s.points[t.a] += by;
                s.points[t.b] -= by;
            }
            for (s.points, skin.points, skin.normals, held) |*p, q, n, at| {
                if (at > 0) {
                    p.* = q + n * splat(at);
                    continue;
                }
                var d = p.* - q;
                const out = vec.dot(d, n);
                if (out < how.gap) d += n * splat(how.gap - out);
                const long = vec.length(d);
                if (long > how.far) d *= splat(how.far / long);
                p.* = q + d;
            }
            if (beneath) |u| for (s.points, nearest, held) |*p, at, h| {
                p.* = u.clear(at orelse continue, p.*, if (h > 0) 0.25 * how.gap else how.gap);
            };
        }
    }
}

pub const glove_thickness = 0.0022;

/// Both hands' gloves: thicker over the back, sewn along the fingers' sides, with a strap and a hem at the wrist.
pub fn gloves(gpa: std.mem.Allocator, all: Surface, limbs: Limbs, hands: [2][21]V, garment: Garment) !Surface {
    var s = try cut(gpa, all, limbs, struct {
        fn f(l: Limbs, p: V) f32 {
            return if (@abs(p[0]) < 0.40) -1 else pastWrist(l, p) + 0.055;
        }
    }.f);
    // Nails and knuckles do not show through.
    try s.smoothed(gpa, 5);
    s = try s.finer(gpa);
    try s.findNormals(gpa);
    for (s.points, s.normals) |*p, n| {
        const h = hands[if (p.*[0] > 0) 0 else 1];
        const across = vec.unit(h[17] - h[5]);
        const ahead = vec.unit(h[9] - h[0]);
        const palm = pose.palm(h, across, ahead);
        const past = pastWrist(limbs, p.*);
        // The nearest finger, and how far round it from the back of the hand this is.
        var near: f32 = 1;
        var seam: f32 = 1;
        for (0..5) |finger| for (0..3) |bone| {
            if (finger > 0 and bone == 0 and vec.dot(p.* - h[1 + finger * 4], ahead) < 0) continue;
            const a = h[1 + finger * 4 + bone];
            const b = h[2 + finger * 4 + bone];
            const e = b - a;
            const off = p.* - a - e * splat(std.math.clamp(vec.dot(p.* - a, e) / vec.dot(e, e), 0, 1));
            const far = vec.length(off);
            if (far >= near) continue;
            near = far;
            const up = vec.unit(palm - e * splat(vec.dot(palm, e) / vec.dot(e, e)));
            seam = @abs(@abs(std.math.atan2(vec.dot(off, vec.cross(vec.unit(e), up)), -vec.dot(off, up))) - 1.25) * far;
        };
        const back = smooth(0.2, -0.5, vec.dot(n, palm));
        const strap = smooth(-0.036, -0.034, past) * smooth(-0.010, -0.012, past);
        const hem = smooth(-0.047, -0.049, past);
        const sewn = if (near < 0.02) @exp(-(seam / 0.0008) * (seam / 0.0008)) - 0.6 * @exp(-(seam / 0.0024) * (seam / 0.0024)) else 0;
        p.* += n * splat(glove_thickness + 0.0012 * back + 0.0016 * strap + 0.0012 * hem + 0.002 * smooth(-0.01, -0.05, past) - 0.0006 * sewn);
    }
    try s.findNormals(gpa);
    try byTheMetre(gpa, &s, garment.tile);
    return s;
}

test "a sleeve too long for a bent arm folds, stays off the skin and keeps its length" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const rows = 25;
    const sides = 16;
    var points: [rows * sides]V = undefined;
    var moves: [rows * sides]pose.Move = undefined;
    for (&points, &moves, 0..) |*p, *m, i| {
        const angle = std.math.tau * @as(f32, @floatFromInt(i % sides)) / sides;
        const y = 0.02 * @as(f32, @floatFromInt(i / sides));
        p.* = .{ 0.045 * @sin(angle), y, 0.045 * @cos(angle) };
        // Bent by a right angle past the middle.
        const t = smooth(0.20, 0.28, y) * std.math.pi / 2.0;
        m.* = .{ 1, 0, 0, 0, 0, @cos(t), -@sin(t), 0.24 * (1 - @cos(t)), 0, @sin(t), @cos(t), -0.24 * @sin(t) };
    }
    var quads: [(rows - 1) * sides][4]u32 = undefined;
    var uvs: [(rows - 1) * sides][4][2]f32 = undefined;
    for (&quads, &uvs, 0..) |*q, *uv, i| {
        const a: u32 = @intCast(i);
        const next: u32 = if (a % sides == sides - 1) a + 1 - sides else a + 1;
        q.* = .{ a, next, next + sides, a + sides };
        uv.* = .{ .{ 0, 0 }, .{ 1, 0 }, .{ 1, 1 }, .{ 0, 1 } };
    }
    var regions: [rows * sides]@import("model.zig").Region = @splat(@splat(0));
    var s: Surface = .{ .points = &points, .regions = &regions, .moves = &moves, .quads = &quads, .uvs = &uvs };
    _ = try hang(gpa, &s, .{ .off = 0.015, .slack = 0.1, .gap = 0.004, .far = 0.05, .loose = 0, .band = 0.018, .within = struct {
        fn f(_: Limbs, p: V) f32 {
            return @min(p[1], 0.48 - p[1]);
        }
    }.f }, .{ .wrists = @splat(.{ 0.5, 1, 0 }), .elbows = @splat(.{ 0.4, 1.1, 0 }), .eyes = @splat(0) }, 1, null);
    // Along the outside of the lower half, it goes in and out.
    var least: f32 = 1;
    var most: f32 = 0;
    for (s.points) |p| {
        try std.testing.expect(@reduce(.And, @abs(p) < @as(V, @splat(1))));
        if (p[1] > 0.13 or p[1] < 0.04) continue;
        const r = std.math.hypot(p[0], p[2]);
        try std.testing.expect(r > 0.040);
        least = @min(least, r);
        most = @max(most, r);
    }
    try std.testing.expect(most - least > 0.008);
}

test "a cuff stays a ring when the hand turns in it" {
    const l: Limbs = .{ .wrists = .{ .{ 0.7, 1, 0 }, .{ -0.7, 1, 0 } }, .elbows = .{ .{ 0.45, 1, 0 }, .{ -0.45, 1, 0 } }, .eyes = @splat(0) };
    const still: pose.Move = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 };
    const lifted: pose.Move = .{ 1, 0, 0, 0, 0, 1, 0, 0.05, 0, 0, 1, 0 };
    // Half way up, by where the edge is to be, by it, and as far on the other arm, which nothing holds still.
    var points = [_]V{ .{ 0.655, 1, 0 }, .{ 0.688, 1.03, 0 }, .{ 0.688, 0.97, 0 }, .{ -0.688, 1, 0 } };
    var moves = [_]pose.Move{ still, lifted, still, lifted };
    var s: Surface = .{ .points = &points, .regions = &.{}, .moves = &moves, .quads = &.{}, .uvs = &.{} };
    cuffs(&s, l);
    try std.testing.expectEqual([_]pose.Move{ still, still, still, lifted }, moves);
}

test "a hem goes in under the cloth and leaves no edge open but its own" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const across = 9;
    var points: [across * across]V = undefined;
    for (&points, 0..) |*p, i| p.* = .{ @floatFromInt(i % across), 0, @floatFromInt(i / across) };
    var quads: [(across - 1) * (across - 1)][4]u32 = undefined;
    for (&quads, 0..) |*q, i| {
        const a: u32 = @intCast(i / (across - 1) * across + i % (across - 1));
        q.* = .{ a, a + across, a + across + 1, a + 1 };
    }
    const uvs: [quads.len][4][2]f32 = @splat(@splat(@splat(0)));
    const s = try turnedIn(arena.allocator(), .{ .points = &points, .regions = &.{}, .quads = &quads, .uvs = &uvs }, 0.01, 2);
    for (s.points[points.len..]) |p| try std.testing.expectApproxEqAbs(@as(f32, -0.01), p[1], 1e-6);
    // Two rings in from an edge of nine points, the open edge left is one of five.
    var open: usize = 0;
    for (try s.rim(arena.allocator()), 0..) |end, i| if (end) {
        try std.testing.expect(i >= points.len);
        open += 1;
    };
    try std.testing.expectEqual(16, open);
}

test "cloth is kept off folds by all of them together" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const across = 41;
    // Folds 10 mm high and 20 mm apart, in a cloth that lies flat.
    var points: [across * across]V = undefined;
    for (&points, 0..) |*p, i| {
        const x = 0.004 * @as(f32, @floatFromInt(i % across));
        p.* = .{ x, 0.005 * @sin(x * std.math.tau / 0.02), 0.004 * @as(f32, @floatFromInt(i / across)) };
    }
    var quads: [(across - 1) * (across - 1)][4]u32 = undefined;
    for (&quads, 0..) |*q, i| {
        const a: u32 = @intCast(i / (across - 1) * across + i % (across - 1));
        q.* = .{ a, a + across, a + across + 1, a + 1 };
    }
    const u: Under = try .init(arena.allocator(), .{ .points = &points, .regions = &.{}, .quads = &quads, .uvs = &.{} });
    // Along the middle, from 4 mm under the folds' mean height.
    for (0..20) |i| {
        var p: V = .{ 0.06 + 0.002 * @as(f32, @floatFromInt(i)), -0.004, 0.08 };
        for (0..3) |_| p = u.clear(u.near(p).?, p, 0.006);
        try std.testing.expect(p[1] > 0.005 * @sin(p[0] * std.math.tau / 0.02));
    }
}
