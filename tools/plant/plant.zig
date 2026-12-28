//! Plants from code. A plant is a Zig file of the game's own that imports this as `plant`, names its materials and grows:
//!
//!     pub const materials = .{ .bark = plant.Bark(.{}), .leaf = plant.Leaf(.{ .wide = 0.3 }) };
//!     pub fn make(p: *plant.Plant) !void { ... }
//!
//! `bagel.makePlant` in a build.zig runs it on the build machine and bakes the mesh. Everything is an `Axis`, from a trunk
//! to the rib of a fern: `Plant.grow` makes one, `along` gives the places on it where the next ones or the leaves go,
//! `over` those on what is drawn already, `wood` and `leaf` draw them, and `crown` makes a whole tree's worth at once.
//! Nothing here is in the game that ships.
//!
//! How a limb's foot is fitted onto what bears it, and the ridges of a trunk's foot, follow ProcThreeTree's junction.js
//! and grow.js (licenses/ProcThreeTree.txt).

const std = @import("std");
const material = @import("material");
const leaves = @import("leaf.zig");
const crowns = @import("crown.zig");
const joints = @import("joints.zig");
const lerp = std.math.lerp;
const smooth = material.smooth;

pub const V = material.space.V;
pub const splat = material.space.splat;
pub const dot = material.space.dot;
pub const cross = material.space.cross;
pub const length = material.space.length;
pub const unit = material.space.unit;
pub const up: V = .{ 0, 1, 0 };
/// Radians from one leaf to the next on most plants. `std.math.pi` puts them in two ranks.
pub const golden = 2.39996;

/// The recipe's materials may also be files of its own, as `bagel.makeMaterial` takes them, that import `material`.
pub const Bark = @import("bark.zig").Bark;
pub const Leaf = leaves.Leaf;
pub const Shape = leaves.Shape;
pub const Tone = leaves.Tone;
pub const dead = leaves.dead;
pub const Crown = crowns.Crown;
pub const Tree = crowns.Tree;

/// Anything long that bears something: a trunk, a twig, the rib of a fern, the stem of a flower.
pub const Axis = struct {
    points: []V,
    /// Metres, one for each point.
    radii: []f32,
    /// What it grew out of, on which `Plant.wood` fits its foot; null for the limb drawn before in whose wood it begins.
    on: ?*const Axis = null,
    /// How much of a collar the bark of what bears it closes round it with, against a living limb of its thickness. One that has
    /// died keeps the collar it had, and is thinner since.
    collar: f32 = 1,
    /// How far from round it is, a share of its radius.
    gnarl: f32 = 0,
    foot: ?Foot = null,
    phase: V = @splat(0),
    /// Its tip is left open, for the break or the cut that is drawn there.
    open: bool = false,

    /// A trunk's foot, spread over the ground on ridges that go down into its roots.
    pub const Foot = struct {
        roots: f32 = 6,
        /// How much further out than the trunk the ridges reach at the ground, in its radii. No two trees have as much of it.
        reach: f32 = 0.9,
        /// How far up most of it is gone, in the trunk's widths.
        high: f32 = 0.7,

        /// `y` metres up `a`, 1 where most of it is gone; it goes no further down than a little under the ground.
        fn up(f: Foot, a: Axis, y: f32) f32 {
            return @max(y / (2 * a.radii[0] * f.high), -0.4);
        }
    };

    /// The place `t`, 0 at the foot to 1 at the tip, on a smooth curve through the points.
    pub fn at(a: Axis, t: f32) V {
        const i, const f = a.split(t);
        const n = a.points.len;
        const p1 = a.points[i];
        const p2 = a.points[i + 1];
        const p0 = if (i > 0) a.points[i - 1] else p1 + p1 - p2;
        const p3 = if (i + 2 < n) a.points[i + 2] else p2 + p2 - p1;
        const b = p2 - p0;
        const c = splat(2) * p0 - splat(5) * p1 + splat(4) * p2 - p3;
        const d = splat(3) * (p1 - p2) + p3 - p0;
        return p1 + splat(0.5 * f) * (b + splat(f) * (c + splat(f) * d));
    }

    pub fn way(a: Axis, t: f32) V {
        return unit(a.at(@min(t + 0.01, 1)) - a.at(@max(t - 0.01, 0)));
    }

    pub fn thick(a: Axis, t: f32) f32 {
        const i, const f = a.split(t);
        return lerp(a.radii[i], a.radii[i + 1], f);
    }

    pub fn long(a: Axis) f32 {
        var sum: f32 = 0;
        for (a.points[1..], a.points[0 .. a.points.len - 1]) |p, q| sum += length(p - q);
        return sum;
    }

    fn split(a: Axis, t: f32) struct { usize, f32 } {
        const x = std.math.clamp(t, 0, 1) * @as(f32, @floatFromInt(a.points.len - 1));
        const i = @min(@as(usize, @intFromFloat(x)), a.points.len - 2);
        return .{ i, x - @as(f32, @floatFromInt(i)) };
    }

    /// Metres from its middle to its side towards `n`, at `t`: more than `thick` where its foot spreads.
    pub fn reach(a: Axis, t: f32, n: V) f32 {
        const p = a.at(t);
        var r = a.thick(t);
        if (a.gnarl > 0) {
            const q = (p + n * splat(r)) / splat(a.radii[0]) + a.phase;
            r *= 1 + a.gnarl * (0.5 * @sin(1.1 * q[0] + 0.5 * q[1] + 0.8 * @sin(0.9 * q[2])) + 0.5 * @sin(1.3 * q[2] - 0.6 * q[1] + 0.7 * @sin(1.2 * q[0])) + 0.35 * @sin(2.3 * q[0] - 1.9 * q[2] + 0.35 * q[1]));
        }
        if (a.foot) |f| {
            const y = f.up(a, p[1]);
            const round = std.math.atan2(n[2], n[0]);
            // No two ridges alike: their angles are pulled about, and one or two on a side lead.
            const wave = f.roots * (round + 0.35 * @sin(round + a.phase[0]) + 0.16 * @sin(2 * round + a.phase[1])) + 0.5 * y;
            const ridge = std.math.pow(f32, 0.5 + 0.5 * @cos(wave), 1.6) * @max(0.5 + 0.45 * @sin(round + a.phase[2]) + 0.3 * @sin(2 * round + a.phase[0]), 0);
            r += a.radii[0] * f.reach * (1 + 0.3 * @sin(2.3 * a.phase[1])) * (0.22 * @exp(-1.2 * y) + 0.78 * ridge * @exp(-2.4 * y));
        }
        return r;
    }

    /// Where on the tile its bark begins: no two limbs of a plant show the same of it at the foot.
    fn start(a: Axis) [2]f32 {
        return .{ a.phase[0] - @floor(a.phase[0]), a.phase[1] - @floor(a.phase[1]) };
    }

    /// Metres from `q` to its side, less than 0 inside, the way out there, and where on it that is.
    fn outside(a: Axis, q: V) struct { f32, V, f32 } {
        var best: f32 = std.math.inf(f32);
        var t: f32 = 0;
        for (a.points[0 .. a.points.len - 1], a.points[1..], 0..) |b, c, i| {
            const d = c - b;
            const f = std.math.clamp(dot(q - b, d) / dot(d, d), 0, 1);
            const off = length(q - b - d * splat(f));
            if (off >= best) continue;
            best = off;
            t = (@as(f32, @floatFromInt(i)) + f) / @as(f32, @floatFromInt(a.points.len - 1));
        }
        const w = a.way(t);
        const arm = q - a.at(t);
        const n = unit(arm - w * splat(dot(arm, w)));
        return .{ dot(arm, n) - a.reach(t, n), n, t };
    }
};

/// A place on an axis where something grows.
pub const Place = struct {
    at: V,
    /// Along the axis, and out of it on the side this one is on.
    way: V,
    out: V,
    /// The axis' radius.
    thick: f32,
    /// 0 at the axis' foot, 1 at its tip.
    t: f32,

    /// `by` radians off the axis towards this side.
    pub fn lean(p: Place, by: f32) V {
        return p.way * splat(@cos(by)) + p.out * splat(@sin(by));
    }
};

pub const Along = struct {
    count: u32,
    from: f32 = 0,
    to: f32 = 1,
    /// Radians from one to the next round the axis, and how far each may stray.
    turn: f32 = golden,
    stray: f32 = 0.2,
    /// How many at one height: 2 for pairs, more for a whorl.
    each: u32 = 1,
    /// Where the first is: 0 is level, on the axis' right. Anywhere if null.
    start: ?f32 = null,
};

pub const Over = struct {
    /// Metres from each to the next, at least.
    apart: f32,
    /// How far up it must face there: 1 only on what is level, -1 underneath as well.
    up: f32 = -1,
};

pub const Shoot = struct {
    at: V = @splat(0),
    way: V = up,
    long: f32,
    /// Radii at its foot and its tip.
    thick: [2]f32,
    /// How crooked it is: about the radians it strays by its tip.
    wander: f32 = 0.2,
    /// What it turns to as it grows: up to the light, down by its weight. At 1 it has turned half way by its tip.
    pull: V = .{ 0, 0.3, 0 },
    steps: u32 = 5,
    on: ?*const Axis = null,
    gnarl: f32 = 0,
    foot: ?Axis.Foot = null,
};

/// What a recipe's `make` is given.
pub const Plant = struct {
    /// An arena: nothing made is freed before it is.
    gpa: std.mem.Allocator,
    random: std.Random,
    mesh: material.Mesh,
    pieces: std.ArrayList(material.Mesh.Piece) = .empty,
    /// The limb that each of those begins with, if it does.
    stems: std.ArrayList(?Axis) = .empty,
    /// The wood drawn in `mesh`, in order.
    clad: std.ArrayList(Clad) = .empty,
    /// The limbs and leaves drawn in `mesh`, in order.
    grown: std.ArrayList(joints.Grown) = .empty,
    /// Metres up that the piece being drawn will stand, for `once`.
    high: f32 = 0,
    skins: std.StringArrayHashMapUnmanaged(Skin) = .empty,
    /// 1 for grown, less for young, more for old: the recipe makes of it what it likes.
    age: f32 = 1,
    /// How far gone the leaves drawn from here on are, 0 for green to 1 for dead: about so many, no two alike, take on the
    /// `fading` of their shape, curl up and hang. A recipe may set it for each frond or branch.
    wilt: f32 = 0,

    /// What a mesh has to know of a material of the recipe's.
    const Skin = struct {
        size: [2]f32,
        /// A leaf's, its sheet and the shape on it.
        sheet: ?leaves.Sheet = null,
        /// A bark's relief, for the mesh to have too, and the metres between corners near the ground that show it.
        relief: ?struct { maker: material.Maker, height: material.Field } = null,
        cell: f32 = 0.018,
    };

    /// `materials` is the recipe's.
    pub fn init(gpa: std.mem.Allocator, random: std.Random, comptime materials: anytype) !Plant {
        var p: Plant = .{ .gpa = gpa, .random = random, .mesh = .{ .gpa = gpa } };
        inline for (@typeInfo(@TypeOf(materials)).@"struct".field_names) |name| {
            const M = @field(materials, name);
            var skin: Skin = .{ .size = M.size };
            if (@hasDecl(M, "shape")) skin.sheet = try leaves.sheet(gpa, name, M.shape) else {
                if (@hasDecl(M, "cell")) skin.cell = M.cell;
                const m: material.Maker = .{ .gpa = gpa, .side = std.math.clamp(std.math.ceilPowerOfTwoAssert(u32, @intFromFloat(2.2 * @max(M.size[0], M.size[1]) / skin.cell)), 256, 2048), .size = M.size };
                const s = try M.make(m);
                const h = try m.blur(s.height, skin.cell / 3);
                var mean: f32 = 0;
                for (h) |x| mean += x / @as(f32, @floatFromInt(h.len));
                for (h) |*x| x.* -= mean;
                skin.relief = .{ .maker = m, .height = h };
            }
            try p.skins.put(gpa, name, skin);
        }
        return p;
    }

    pub fn between(p: *Plant, lo: f32, hi: f32) f32 {
        return lerp(lo, hi, p.random.float(f32));
    }

    /// A small step anywhere, about `by` long each way.
    pub fn stray(p: *Plant, by: f32) V {
        return splat(by) * V{ p.random.floatNorm(f32), p.random.floatNorm(f32), p.random.floatNorm(f32) };
    }

    pub fn grow(p: *Plant, s: Shoot) !Axis {
        const n = s.steps + 1;
        const a: Axis = .{ .points = try p.gpa.alloc(V, n), .radii = try p.gpa.alloc(f32, n), .on = s.on, .gnarl = s.gnarl, .foot = s.foot, .phase = p.stray(3) };
        const step = 1 / @as(f32, @floatFromInt(s.steps));
        var way = unit(s.way);
        var at = s.at;
        for (a.points, a.radii, 0..) |*q, *r, i| {
            q.* = at;
            r.* = lerp(s.thick[0], s.thick[1], std.math.pow(f32, @as(f32, @floatFromInt(i)) * step, 0.85));
            way = unit(way + p.stray(s.wander * @sqrt(step)) + s.pull * splat(step));
            at += way * splat(s.long * step);
        }
        return a;
    }

    /// The places on `a` where things grow, from its foot up.
    pub fn along(p: *Plant, a: Axis, s: Along) ![]Place {
        const places = try p.gpa.alloc(Place, s.count * s.each);
        var turn = s.start orelse p.between(0, std.math.tau);
        for (0..s.count) |i| {
            const t = lerp(s.from, s.to, if (s.count > 1) @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(s.count - 1)) else 0.5);
            const way = a.way(t);
            const right = level(way);
            const top = cross(right, way);
            for (0..s.each) |k| {
                const r = turn + std.math.tau * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(s.each)) + s.stray * p.random.floatNorm(f32);
                places[i * s.each + k] = .{ .at = a.at(t), .way = way, .out = right * splat(@cos(r)) + top * splat(@sin(r)), .thick = a.thick(t), .t = t };
            }
            turn += s.turn;
        }
        return places;
    }

    /// The places all over what is drawn so far in the material `name` where things grow, moss on a stone or grass on a bank:
    /// `way` is straight out of it, `out` any way along it.
    pub fn over(p: *Plant, name: []const u8, o: Over) ![]Place {
        const triangles = for (p.mesh.parts.items) |part| {
            if (std.mem.eql(u8, part.material, name)) break part.triangles.items;
        } else return error.NothingToGrowOn;
        var places: std.ArrayList(Place) = .empty;
        // Those near each other, by cells as wide as they are apart: at most a few in one.
        var near: std.AutoHashMapUnmanaged([3]i32, std.ArrayList(u32)) = .empty;
        // Thrown five times as thick as they may lie, which leaves few gaps.
        var owed: f32 = 0;
        for (triangles) |t| {
            const a: V = p.mesh.positions.items[t[0]];
            const b = @as(V, p.mesh.positions.items[t[1]]) - a;
            const c = @as(V, p.mesh.positions.items[t[2]]) - a;
            const face = cross(b, c);
            owed += 5 * 0.5 * length(face) / (o.apart * o.apart);
            while (owed > p.random.float(f32)) : (owed -= 1) {
                var u = p.random.float(f32);
                var v = p.random.float(f32);
                if (u + v > 1) {
                    u = 1 - u;
                    v = 1 - v;
                }
                var way: V = @splat(0);
                for (t, [3]f32{ 1 - u - v, u, v }) |k, w| way += @as(V, p.mesh.normals.items[k]) * splat(w);
                way = unit(way);
                if (way[1] < o.up) continue;
                const at = a + b * splat(u) + c * splat(v);
                const home: [3]i32 = @as(@Vector(3, i32), @intFromFloat(@floor(at / splat(o.apart))));
                const free = search: for (0..27) |k| {
                    const cell = near.get(.{ home[0] + @as(i32, @intCast(k % 3)) - 1, home[1] + @as(i32, @intCast(k / 3 % 3)) - 1, home[2] + @as(i32, @intCast(k / 9)) - 1 }) orelse continue;
                    for (cell.items) |i| if (length(places.items[i].at - at) < o.apart) break :search false;
                } else true;
                if (!free) continue;
                const cell = try near.getOrPutValue(p.gpa, home, .empty);
                try cell.value_ptr.append(p.gpa, @intCast(places.items.len));
                const turn = p.between(0, std.math.tau);
                const right = level(way);
                try places.append(p.gpa, .{ .at = at, .way = way, .out = right * splat(@cos(turn)) + cross(right, way) * splat(@sin(turn)), .thick = 0, .t = 0 });
            }
        }
        return places.items;
    }

    /// What `draw` draws with `with`, once, for `put` to show in several places: it grows from the origin along x, y is up. For
    /// places about `high` metres up: out of reach leaves are plainer, so what stands both low and high is two.
    pub fn once(p: *Plant, high: f32, with: anytype, draw: fn (*Plant, @TypeOf(with)) anyerror!void) !u32 {
        const rest = p.mesh;
        const grown = p.grown;
        const clad = p.clad;
        p.high = high;
        p.mesh = .{ .gpa = p.gpa };
        p.grown = .empty;
        p.clad = .empty;
        defer {
            p.mesh = rest;
            p.grown = grown;
            p.clad = clad;
            p.high = 0;
        }
        try draw(p, with);
        try p.join(true);
        try p.pieces.append(p.gpa, .{ .mesh = p.mesh });
        try p.stems.append(p.gpa, if (p.clad.items.len > 0) p.clad.items[0].axis else null);
        return @intCast(p.pieces.items.len - 1);
    }

    /// Shows a piece at `at`, growing along `way` and facing about `face`, `size` times as large as it was drawn.
    pub fn put(p: *Plant, which: u32, at: V, way: V, face: V, size: f32) !void {
        const x = unit(way);
        const z = unit(cross(x, face));
        const y = cross(z, x);
        try p.pieces.items[which].places.append(p.gpa, .{ size * x[0], size * x[1], size * x[2], 0, size * y[0], size * y[1], size * y[2], 0, size * z[0], size * z[1], size * z[2], 0, at[0], at[1], at[2], 1 });
        // The piece has none of what bears it, whose bark closes round it here.
        var stem = p.stems.items[which] orelse return;
        stem.points = try p.gpa.dupe(V, stem.points);
        stem.radii = try p.gpa.dupe(f32, stem.radii);
        for (stem.points) |*q| q.* = at + (x * splat(q[0]) + y * splat(q[1]) + z * splat(q[2])) * splat(size);
        for (stem.radii) |*r| r.* *= size;
        if (p.bearer(stem)) |on| try p.collar(stem, on);
    }

    /// The limb drawn before in whose wood `a` begins, if that is the thicker one there.
    fn bearer(p: *const Plant, a: Axis) ?Clad {
        const foot = a.points[0];
        var i = p.clad.items.len;
        while (i > 0) {
            i -= 1;
            const c = p.clad.items[i];
            if (c.axis.radii[0] < a.radii[0]) continue;
            const gap, _, const t = c.axis.outside(foot);
            if (gap < 0 and a.radii[0] < most_of_bearer * c.axis.thick(t)) return c;
        }
        return null;
    }
    /// A limb thicker than this share of what bears it is a fork of it, with no collar.
    const most_of_bearer = 0.8;

    /// Tells the mesh what turns about what in the wind, once all of it is drawn; `placed` for a piece.
    pub fn join(p: *Plant, placed: bool) !void {
        var bears: std.ArrayList(V) = .empty;
        if (!placed) for (p.pieces.items) |piece| for (piece.places.items) |at| try bears.append(p.gpa, at[12..15].*);
        p.mesh.joints = try joints.of(p.gpa, p.mesh, p.grown.items, placed, bears.items) orelse &.{};
    }

    pub fn crown(p: *Plant, c: Crown) !Tree {
        return crowns.crown(p, c);
    }

    /// A leaf of the material `name`, `long` metres, its stalk at `at` and its rib along `way`, facing about `face`.
    pub fn leaf(p: *Plant, name: []const u8, at: V, way: V, face: V, long: f32) !void {
        const first: u32 = @intCast(p.mesh.positions.items.len);
        try leaves.put(p, name, p.skins.get(name).?.sheet orelse return error.NotALeaf, at, way, face, long);
        try p.grown.append(p.gpa, .{ .first = first, .end = @intCast(p.mesh.positions.items.len), .foot = at });
    }

    /// Draws `a` as a closed limb in the bark `name`. The bark runs a whole number of times round it and shrinks evenly as the
    /// limb thins, so it neither stretches nor has a seam, and where the limb is thick its relief is in the mesh too.
    pub fn wood(p: *Plant, name: []const u8, a: Axis) !void {
        const first: u32 = @intCast(p.mesh.positions.items.len);
        const on = if (a.radii[0] < 0.0015) null else p.bearer(a);
        if (on) |c| if (a.on == null or !std.mem.eql(u8, name, c.name) or a.radii[0] < 0.45 * c.axis.thick(c.axis.outside(a.points[0])[2])) {
            try p.collar(a, c);
            var bare = a;
            bare.on = null;
            try p.bark(name, bare);
        } else try p.bark(name, a) else try p.bark(name, a);
        try p.grown.append(p.gpa, .{ .first = first, .end = @intCast(p.mesh.positions.items.len), .foot = a.points[0], .axis = a });
    }

    fn bark(p: *Plant, name: []const u8, a: Axis) !void {
        const skin = p.skins.get(name).?;
        const n_ends = a.points.len - 1;
        const thick = a.radii[0];
        const rough = skin.relief != null and thick > 2.8 * skin.cell;
        const round = std.math.tau * thick / skin.size[0];
        // Too thin for one tile: half round and back again, so that no seam shows.
        const twice = round < 0.6;
        const repeats = if (twice) 0.5 * round / 0.35 else @round(@max(round, 1));

        var sides = sidesFor(a, 0, rough, skin);
        var t: f32 = 0;
        var v = a.start()[1];
        var frame = level(a.way(0));
        var rim: Ring = undefined;
        var rings: std.ArrayList(Clad.Lay) = .empty;
        if (a.on != null and thick > 0.006) {
            rim, t, v = try p.fitted(name, a, a.on.?.*, sides, repeats, twice, skin, frame);
            frame = turned(frame, a.way(t));
        } else rim = try p.ring(a, 0, frame, sides, repeats, twice, v, skin, rough);
        try rings.append(p.gpa, .{ .t = t, .right = frame, .v = v });

        while (t < 1) {
            const r = a.thick(t);
            const i: usize = @min(@as(usize, @intFromFloat(t * @as(f32, @floatFromInt(n_ends)))), n_ends - 1);
            const piece = @max(length(a.points[i + 1] - a.points[i]), 1e-5);
            const speed = piece * @as(f32, @floatFromInt(n_ends));
            // Thin wood bends no more than its points say.
            var step = if (rough and r > 2 * skin.cell) 1.15 * cellAt(a, t, skin) else @min(@max(9 * r, piece), 0.2);
            // Nor does it cut a bend so short that what grows there would hang beside it.
            const now = a.way(t);
            while (step * length(a.way(@min(t + step / speed, 1)) - now) / 8 > 0.6 * r) step *= 0.5;
            const next = if (t + 1.4 * step / speed >= 1) 1 else t + step / speed;
            const shrunk = tileScale(r, repeats, twice, skin);
            v -= (next - t) * speed / (shrunk * skin.size[1]);
            t = next;
            frame = turned(frame, a.way(t));
            const wanted = sidesFor(a, t, rough, skin);
            const after = if (sides % 2 == 0 and sides / 2 >= wanted) sides / 2 else sides;
            const new = try p.ring(a, t, frame, after, repeats, twice, v, skin, rough);
            try p.stitch(name, rim, new);
            rim = new;
            sides = after;
            try rings.append(p.gpa, .{ .t = t, .right = frame, .v = v });
        }
        try p.clad.append(p.gpa, .{ .name = name, .axis = a, .repeats = repeats, .twice = twice, .rough = rough, .rings = rings.items });
        if (a.open) return;
        // Its tip.
        const tip = try p.mesh.vertex(a.at(1) + a.way(1) * splat(1.5 * a.thick(1)), a.way(1), .{ a.start()[0] + 0.5 * repeats, v });
        for (0..sides) |k| try p.mesh.triangle(name, .{ rim.first + @as(u32, @intCast(k)), rim.first + @as(u32, @intCast(k + 1)), tip });
    }

    const Ring = struct { first: u32, sides: u32 };

    /// A limb and how its bark lies on it, for the collars of what grows out of it.
    const Clad = struct {
        name: []const u8,
        axis: Axis,
        repeats: f32,
        twice: bool,
        rough: bool,
        rings: []const Lay,

        const Lay = struct { t: f32, right: V, v: f32 };
        const Spot = struct { at: V, out: V, round: f32, uv: [2]f32 };

        /// Its bark nearest to `q`, relief and all. `round` is in turns, within half of one of `beside`.
        fn spot(c: Clad, skin: Skin, q: V, beside: f32) Spot {
            const gap, const out, const t = c.axis.outside(q);
            var i: usize = 0;
            while (i + 2 < c.rings.len and c.rings[i + 1].t < t) i += 1;
            const lo = c.rings[i];
            const hi = c.rings[@min(i + 1, c.rings.len - 1)];
            const f = std.math.clamp((t - lo.t) / @max(hi.t - lo.t, 1e-6), 0, 1);
            const way = c.axis.way(t);
            const right = turned(lo.right * splat(1 - f) + hi.right * splat(f), way);
            const turns = std.math.atan2(dot(out, cross(way, right)), dot(out, right)) / std.math.tau;
            const round = turns - @round(turns - beside);
            const x = round - @floor(round);
            const where = [2]f32{ c.axis.start()[0] + c.repeats * if (c.twice) 1 - @abs(1 - 2 * x) else round, lerp(lo.v, hi.v, f) };
            const r = c.axis.reach(t, out);
            const bump = if (c.rough) relief(skin, where, tileScale(c.axis.thick(t), c.repeats, c.twice, skin)) * smooth(1.1 * skin.cell, 2.8 * skin.cell, r) else 0;
            return .{ .at = q - out * splat(gap - bump), .out = out, .round = round, .uv = where };
        }
    };

    /// The bark of `on` closed round the foot of `a`, further below than above, up to an uneven edge that `a`'s own comes out from
    /// under: the shape and its numbers after ProcThreeTree's junctions (licenses/).
    fn collar(p: *Plant, a: Axis, on: Clad) !void {
        const skin = p.skins.get(on.name).?;
        const r = a.radii[0];
        const way = a.way(0);
        const right = level(way);
        const foot = a.at(0);
        const t = on.axis.outside(foot)[2];
        const up_it = on.axis.way(t);
        const much = a.collar * (1 - smooth(0.4, most_of_bearer, r / on.axis.thick(t)));
        if (much <= 0) return;
        const sides: u32 = if (r > 0.02) 16 else if (r > 0.004) 10 else 6;
        const rows: u32 = if (r > 0.02) 7 else if (r > 0.004) 5 else 3;
        // Where its middle comes out.
        const farthest = 4 * on.axis.reach(t, unit(way - up_it * splat(dot(way, up_it)))) + r;
        const middle = emerges(on.axis, foot, way, farthest);
        const heart = on.spot(skin, foot + way * splat(middle), 0);
        const at = try p.gpa.alloc(V, (rows + 1) * (sides + 1));
        const where = try p.gpa.alloc([2]f32, at.len);
        const facing = try p.gpa.alloc(V, at.len);
        for (0..sides + 1) |k| {
            const n = side(k, sides, right, way);
            const angle = material.Mesh.around(k, sides);
            const corner = foot + n * splat(r) + way * splat(emerges(on.axis, foot + n * splat(r), way, farthest));
            const above = dot(n, up_it);
            const wide = much * r * (0.47 - 0.15 * above + 0.06 * above * above) + 0.02 * r;
            const out = on.axis.outside(corner)[1];
            const spread = unit(n - out * splat(dot(n, out)) + way * splat(1e-4));
            const base = on.spot(skin, corner + spread * splat(wide), heart.round);
            const high = r * (0.7 + 0.5 * much) * (1 + 0.22 * @sin(2 * angle + a.phase[0]) + 0.13 * @sin(5 * angle + a.phase[1]));
            // Along the limb from the corner; no farther than it goes.
            const from = dot(corner - foot, way);
            const s = @min((from + high) / a.long(), 0.7);
            const n_to = side(k, sides, turned(right, a.way(s)), a.way(s));
            const top = a.at(s) + n_to * splat(a.reach(s, n_to));
            // The bark is a sheet from the foot up to the edge, and lies as far in on what bears it.
            const run = length(corner - base.at) + length(top - corner);
            for (0..rows + 1) |j| {
                const f = @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(rows));
                const i = j * (sides + 1) + k;
                const lip: f32 = if (j == 0) -0.09 else if (j == rows) -0.05 else 0.05 + 0.05 * f;
                const swell = unit(base.out * splat(1 - f) + n_to * splat(f));
                at[i] = base.at * splat((1 - f) * (1 - f)) + corner * splat(2 * f * (1 - f)) + top * splat(f * f) + swell * splat(lip * r);
                facing[i] = swell;
                const in = @max(r + wide - f * run, 0.3 * r);
                where[i] = on.spot(skin, heart.at + spread * splat(in), heart.round).uv;
            }
        }
        const first: u32 = @intCast(p.mesh.positions.items.len);
        for (0..rows + 1) |j| for (0..sides + 1) |k| {
            const i = j * (sides + 1) + k;
            const beside = (sides + 1) * j;
            const round = at[beside + (k + 1) % sides] - at[beside + (k + sides - 1) % sides];
            const along_it = at[@min(j + 1, rows) * (sides + 1) + k] - at[(j -| 1) * (sides + 1) + k];
            const n = unit(cross(round, along_it));
            _ = try p.mesh.vertex(at[i], if (j == 0) facing[i] else n * splat(std.math.sign(dot(n, facing[i]))), where[i]);
        };
        for (0..rows) |j| for (0..sides) |k| {
            const i = first + @as(u32, @intCast(j * (sides + 1) + k));
            try p.mesh.triangle(on.name, .{ i, i + 1, i + sides + 2 });
            try p.mesh.triangle(on.name, .{ i, i + sides + 2, i + sides + 1 });
        };
    }

    /// Metres along `way` from `from` in the wood of `on` to where that ends, `most` at the most.
    fn emerges(on: Axis, from: V, way: V, most: f32) f32 {
        var inside: f32 = 0;
        var beyond = most;
        const step = most / 24;
        for (1..25) |i| {
            const x = step * @as(f32, @floatFromInt(i));
            if (on.outside(from + way * splat(x))[0] >= 0) {
                beyond = x;
                inside = x - step;
                break;
            }
        } else return most;
        for (0..8) |_| {
            const mid = 0.5 * (inside + beyond);
            if (on.outside(from + way * splat(mid))[0] < 0) inside = mid else beyond = mid;
        }
        return beyond;
    }

    /// What `skin`'s tile is shrunk by on wood `r` thick.
    fn tileScale(r: f32, repeats: f32, twice: bool, skin: Skin) f32 {
        const round = std.math.tau * r / skin.size[0];
        return @max((if (twice) 0.5 * round else round) / repeats, 0.02);
    }

    /// Triangles about this long where one can tell the bark's plates, and longer the further up they are.
    fn cellAt(a: Axis, t: f32, skin: Skin) f32 {
        return skin.cell * @max(1, a.at(t)[1] / 1.5);
    }

    fn sidesFor(a: Axis, t: f32, rough: bool, skin: Skin) u32 {
        const r = a.thick(t) * if (a.foot) |f| 1 + 0.5 * f.reach * @exp(-1.5 * f.up(a, a.at(t)[1])) else 1;
        const smoothly = std.math.pi / std.math.acos(1 - @min((0.0007 + 0.02 * r) / r, 0.5));
        const wanted: u32 = @intFromFloat(@ceil(if (rough and r > 2 * skin.cell) @max(std.math.tau * r / cellAt(a, t, skin), smoothly) else smoothly));
        // Even as far as it is likely to be halved.
        return if (wanted > 48) (wanted + 15) / 16 * 16 else if (wanted > 12) (wanted + 7) / 8 * 8 else if (wanted > 6) 8 else if (r > 0.003) 4 else 3;
    }

    fn side(k: usize, sides: u32, right: V, way: V) V {
        const angle = material.Mesh.around(k, sides);
        return right * splat(@cos(angle)) + cross(way, right) * splat(@sin(angle));
    }

    fn uv(a: Axis, k: usize, sides: u32, repeats: f32, twice: bool, v: f32) [2]f32 {
        const u = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(sides));
        return .{ a.start()[0] + repeats * if (twice) 1 - @abs(1 - 2 * u) else u, v };
    }

    fn relief(skin: Skin, at: [2]f32, shrunk: f32) f32 {
        const it = skin.relief orelse return 0;
        const s: f32 = @floatFromInt(it.maker.side);
        return shrunk * it.maker.sample(it.height, .{ at[0] * s, at[1] * s });
    }

    fn ring(p: *Plant, a: Axis, t: f32, right: V, sides: u32, repeats: f32, twice: bool, v: f32, skin: Skin, rough: bool) !Ring {
        const at = a.at(t);
        const way = a.way(t);
        const shrunk = tileScale(a.thick(t), repeats, twice, skin);
        const first: u32 = @intCast(p.mesh.positions.items.len);
        for (0..sides + 1) |k| {
            const n = side(k, sides, right, way);
            const where = uv(a, k, sides, repeats, twice, v);
            const r = a.reach(t, n);
            const e = 0.12;
            const across = cross(way, n);
            const before = a.reach(t, unit(n - across * splat(e)));
            const after = a.reach(t, unit(n + across * splat(e)));
            const below = a.reach(@max(t - 0.01, 0), n);
            const above = a.reach(@min(t + 0.01, 1), n);
            const run = @max(length(a.at(@min(t + 0.01, 1)) - a.at(@max(t - 0.01, 0))), 1e-5);
            const facing = n - across * splat((after - before) / (2 * e * r)) - way * splat(std.math.clamp((above - below) / run, -2, 2));
            const bumps = if (rough and skin.relief != null) relief(skin, where, shrunk) * smooth(1.1 * skin.cell, 2.8 * skin.cell, r) else 0;
            _ = try p.mesh.vertex(at + n * splat(r + bumps), facing, where);
        }
        return .{ .first = first, .sides = sides };
    }

    /// Joins two rings of which the second has as many sides or half as many.
    fn stitch(p: *Plant, name: []const u8, a: Ring, b: Ring) !void {
        for (0..b.sides) |k| {
            const i: u32 = @intCast(k);
            if (a.sides == b.sides) {
                try p.mesh.triangle(name, .{ a.first + i, a.first + i + 1, b.first + i + 1 });
                try p.mesh.triangle(name, .{ a.first + i, b.first + i + 1, b.first + i });
            } else {
                try p.mesh.triangle(name, .{ a.first + 2 * i, a.first + 2 * i + 1, b.first + i });
                try p.mesh.triangle(name, .{ a.first + 2 * i + 1, b.first + i + 1, b.first + i });
                try p.mesh.triangle(name, .{ a.first + 2 * i + 1, a.first + 2 * i + 2, b.first + i + 1 });
            }
        }
    }

    /// The foot of a limb, spread over the side of what bears it, whose way out it takes on there. Returns the last ring,
    /// where on the limb that is and how far the bark has run.
    fn fitted(p: *Plant, name: []const u8, a: Axis, on: Axis, sides: u32, repeats: f32, twice: bool, skin: Skin, right: V) !struct { Ring, f32, f32 } {
        const r = a.radii[0];
        const rows: u32 = if (r > 0.02) 5 else 3;
        const way = a.way(0);
        const run = a.long();
        const wide = 0.75 * r;
        const leaves_at = try p.gpa.alloc(f32, sides + 1);
        var last: f32 = 0;
        for (leaves_at, 0..) |*s, k| {
            const n = side(k, sides, right, way);
            // Out of the wood for good.
            var inside: f32 = 0;
            var x: f32 = 0;
            while (x < 6 * on.radii[0] and x < 0.6 * run) : (x += 0.2 * r) if (on.outside(a.at(0) + way * splat(x) + n * splat(r))[0] < 0) {
                inside = x;
            };
            var beyond = inside + 0.2 * r;
            for (0..8) |_| {
                const mid = 0.5 * (inside + beyond);
                if (on.outside(a.at(0) + way * splat(mid) + n * splat(r))[0] < 0) inside = mid else beyond = mid;
            }
            s.* = inside;
            last = @max(last, inside);
        }
        leaves_at[sides] = leaves_at[0];
        const end = @min((last + 1.6 * wide) / run, 0.8);
        const shrunk = tileScale(r, repeats, twice, skin);
        const to = a.at(end);
        const to_way = a.way(end);
        const to_right = turned(right, to_way);
        var rim: Ring = undefined;
        for (0..rows + 1) |j| {
            const first: u32 = @intCast(p.mesh.positions.items.len);
            const f = @as(f32, @floatFromInt(j)) / @as(f32, @floatFromInt(rows));
            for (0..sides + 1) |k| {
                const n = side(k, sides, right, way);
                const corner = a.at(0) + way * splat(leaves_at[k]) + n * splat(r);
                const facing = on.outside(corner)[1];
                var foot = corner + unit(n - facing * splat(dot(n, facing)) + way * splat(1e-4)) * splat(wide);
                const gap, const foot_facing, _ = on.outside(foot);
                // A little under the bark of what bears it.
                foot -= foot_facing * splat(gap + 0.004 + 0.04 * r);
                const n_to = side(k, sides, to_right, to_way);
                const top = to + n_to * splat(a.reach(end, n_to));
                const at = foot * splat((1 - f) * (1 - f)) + corner * splat(2 * f * (1 - f)) + top * splat(f * f);
                const where = uv(a, k, sides, repeats, twice, a.start()[1] - f * end * run / (shrunk * skin.size[1]));
                _ = try p.mesh.vertex(at, foot_facing * splat(1 - smooth(0, 1, f)) + n_to * splat(smooth(0, 1, f)), where);
            }
            const new: Ring = .{ .first = first, .sides = sides };
            if (j > 0) try p.stitch(name, rim, new);
            rim = new;
        }
        return .{ rim, end, a.start()[1] - end * run / (shrunk * skin.size[1]) };
    }
};

/// Level, and square to `way`.
fn level(way: V) V {
    return unit(cross(way, if (@abs(way[1]) > 0.995) V{ 0, 0, 1 } else up));
}

/// `right` brought along to an axis that now goes `way`.
fn turned(right: V, way: V) V {
    return unit(right - way * splat(dot(right, way)));
}

test {
    _ = leaves;
    _ = joints;
    _ = crowns;
}

const Sapling = struct {
    const materials = .{ .bark = Bark(.{ .texels = 64 }), .leaf = Leaf(.{ .texels = 64 }) };

    fn grow(gpa: std.mem.Allocator, seed: u64) !Plant {
        var random: std.Random.DefaultPrng = .init(seed);
        var p: Plant = try .init(gpa, random.random(), materials);
        const tree = try p.crown(.{ .high = 3, .wide = 2.2, .clear = 0.8, .leafy = 0.7, .trunk = 0.07, .mass = 0.5 });
        for (tree.wood) |limb| try p.wood("bark", limb);
        for (tree.branches) |b| {
            try p.wood("bark", b);
            for (try p.along(b, .{ .count = 6, .from = 0.3 })) |l| try p.leaf("leaf", l.at, l.lean(0.9), up, 0.1);
        }
        return p;
    }
};

/// The connected pieces of a part: for each vertex, one that stands for all of its piece. Corners at one place are one.
fn pieces(gpa: std.mem.Allocator, m: material.Mesh, part: usize) ![]u32 {
    const of = try gpa.alloc(u32, m.positions.items.len);
    var places: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
    for (of, m.positions.items, 0..) |*o, q, i| o.* = (try places.getOrPutValue(gpa, @bitCast(q), @intCast(i))).value_ptr.*;
    for (m.parts.items[part].triangles.items) |t| for (t[1..]) |c| {
        const a = root(of, t[0]);
        of[root(of, c)] = a;
    };
    for (0..of.len) |i| of[i] = root(of, @intCast(i));
    return of;
}

fn root(of: []u32, from: u32) u32 {
    var i = from;
    while (of[i] != i) i = of[i];
    return i;
}

test "one seed grows one plant, to the bit, and another another" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = try Sapling.grow(arena.allocator(), 3);
    const b = try Sapling.grow(arena.allocator(), 3);
    const c = try Sapling.grow(arena.allocator(), 4);
    try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.mesh.positions.items), std.mem.sliceAsBytes(b.mesh.positions.items));
    try std.testing.expect(!std.mem.eql(u8, std.mem.sliceAsBytes(a.mesh.positions.items), std.mem.sliceAsBytes(c.mesh.positions.items)));
}

test "wood is closed but for its foot, no leaf hangs beside its twig, and neither costs more than it should" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const p = try Sapling.grow(gpa, 1);
    const m = p.mesh;
    const wood = m.parts.items[0].triangles.items;
    const sheets = m.parts.items[1].triangles.items;
    var high: f32 = 0;
    for (m.positions.items, m.normals.items) |q, n| {
        for (q ++ n) |x| try std.testing.expect(std.math.isFinite(x));
        high = @max(high, q[1]);
    }
    try std.testing.expectApproxEqAbs(3, high, 0.6);

    // Corners less edges and with triangles come to 1 for a sheet with no hole in it: a limb that is open at its foot alone. A
    // collar, open at both ends, comes to 0.
    const Edge = [2][3]u32;
    var edges: std.AutoHashMapUnmanaged(Edge, i32) = .empty;
    var corners: std.AutoHashMapUnmanaged([3]u32, void) = .empty;
    const of = try pieces(gpa, m, 0);
    var sums: std.AutoHashMapUnmanaged(u32, i32) = .empty;
    for (wood) |t| {
        const sum = (try sums.getOrPutValue(gpa, of[t[0]], 0)).value_ptr;
        sum.* += 1;
        for (0..3) |k| {
            const from: [3]u32 = @bitCast(m.positions.items[t[k]]);
            const to: [3]u32 = @bitCast(m.positions.items[t[(k + 1) % 3]]);
            try std.testing.expect(!std.mem.eql(u32, &from, &to));
            if (!(try corners.getOrPut(gpa, from)).found_existing) sum.* += 1;
            const ahead = std.mem.lessThan(u32, &from, &to);
            const e = try edges.getOrPut(gpa, if (ahead) .{ from, to } else .{ to, from });
            if (!e.found_existing) {
                e.value_ptr.* = 0;
                sum.* -= 1;
            }
            e.value_ptr.* += if (ahead) 1 else -1;
        }
    }
    // Two triangles walk the edge between them once each way.
    var it = edges.valueIterator();
    while (it.next()) |n| try std.testing.expect(@abs(n.*) <= 1);
    var limbs: usize = 0;
    var collars: usize = 0;
    var all = sums.valueIterator();
    while (all.next()) |n| switch (n.*) {
        0 => collars += 1,
        1 => limbs += 1,
        else => return error.WoodHasAHole,
    };
    try std.testing.expectEqual(p.clad.items.len, limbs);
    try std.testing.expect(limbs > 25 and collars > 12);

    // Every leaf in reach is one piece, whose first corners stand in the wood that bears it.
    const leaf_of = try pieces(gpa, m, 1);
    var found: std.AutoHashMapUnmanaged(u32, void) = .empty;
    for (sheets) |t| try found.put(gpa, leaf_of[t[0]], {});
    var count: u32 = 0;
    for (p.grown.items) |g| {
        if (g.axis != null) continue;
        try std.testing.expect(for (p.grown.items) |bearer| {
            const a = bearer.axis orelse continue;
            if (a.outside(g.foot)[0] < 0.0005) break true;
        } else false);
        const q: V = m.positions.items[g.first];
        if (g.foot[1] >= leaves.in_reach) continue;
        try std.testing.expect(length(q - g.foot) < 0.0015);
        count += 1;
    }
    try std.testing.expectEqual(count, found.count());
    // Its stalk is 15 of them.
    try std.testing.expect(sheets.len <= (16 + 15) * count);
    try std.testing.expect(wood.len < 20000);
}

test "what grows over a stone stands on it, apart, and where it faces up" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var random: std.Random.DefaultPrng = .init(1);
    var p: Plant = .{ .gpa = arena.allocator(), .random = random.random(), .mesh = .{ .gpa = arena.allocator() } };
    try std.testing.expectError(error.NothingToGrowOn, p.over("rock", .{ .apart = 0.1 }));
    // A ball a metre across.
    var profile: [33][2]f32 = undefined;
    for (&profile, 0..) |*q, i| {
        const a = std.math.pi * (@as(f32, @floatFromInt(i)) / 32 - 0.5);
        q.* = .{ 0.5 * @cos(a), 0.5 * @sin(a) };
    }
    try p.mesh.lathe("rock", &profile, 64, .{ 1, 1 });
    const places = try p.over("rock", .{ .apart = 0.05, .up = 0.5 });
    // A quarter of it faces up as far as that, and discs that size thrown at random fill a little over half of it.
    try std.testing.expect(places.len > 200 and places.len < 400);
    for (places, 0..) |a, i| {
        try std.testing.expectApproxEqAbs(0.5, length(a.at), 0.002);
        try std.testing.expect(a.way[1] >= 0.5 and @abs(dot(a.way, a.out)) < 1e-4);
        for (places[0..i]) |b| try std.testing.expect(length(a.at - b.at) >= 0.05);
    }
}

test "a trunk's foot is half as wide again as the trunk, thick or thin, and one side of it leads" {
    var random: std.Random.DefaultPrng = .init(1);
    var p: Plant = .{ .gpa = std.testing.allocator, .random = random.random(), .mesh = .{ .gpa = std.testing.allocator } };
    var mean: [2]f32 = @splat(0);
    var uneven: f32 = 0;
    for (0..40) |k| {
        const r: f32 = if (k % 2 == 0) 0.4 else 0.05;
        var points = [_]V{ @splat(0), .{ 0, 8, 0 } };
        var radii: [2]f32 = @splat(r);
        const a: Axis = .{ .points = &points, .radii = &radii, .foot = .{}, .phase = p.stray(3) };
        for (&mean, [2]f32{ 0, 2 * r }, 0..) |*m, y, high| {
            // Its two sides as one sees them from somewhere.
            var side: [2]f32 = @splat(0);
            for (0..256) |i| {
                const n = Plant.side(i, 256, .{ 1, 0, 0 }, up);
                const out = n[0] * a.reach(y / 8, n) / r;
                side[0] = @max(side[0], out);
                side[1] = @max(side[1], -out);
            }
            const wide = 0.5 * (side[0] + side[1]);
            try std.testing.expect(wide > 1 and wide < if (high == 0) @as(f32, 2.1) else 1.1);
            m.* += wide / 40;
            if (high == 0) uneven += @abs(side[0] - side[1]) / 40;
        }
    }
    // Photographs of eight trunks: 1.2 to 1.7, 1.5 in the middle, and 1.01 to 1.05 one width up.
    try std.testing.expectApproxEqAbs(1.5, mean[0], 0.1);
    try std.testing.expect(mean[1] < 1.06 and uneven > 0.15);
}
