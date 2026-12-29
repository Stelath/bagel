//! Hairs as thin ribbons: on the head, brows and lashes, and the stubble of a beard. Each grows from a place of the skin,
//! follows its neighbours and is pushed out of the skin it lies on. A ribbon's normals are not its face's: they point along
//! the hair, which is what `bagel.people` lights it by.

const std = @import("std");
const vec = @import("material").space;
const model = @import("model.zig");
const surface = @import("surface.zig");
const skin = @import("skin.zig");
const known_face = @import("face.zig");
const cap = @import("cap.zig");
const pose = @import("pose.zig");
const wear = @import("wear.zig");
const tresses = @import("tresses.zig");
const Look = @import("person.zig").Look;
const V = vec.V;
const smooth = vec.smooth;
const splat = vec.splat;

/// Finds the skin's nearest vertex, no further off than `size` metres.
pub const Near = struct {
    size: f32 = 0.006,
    s: surface.Surface,
    map: std.AutoHashMapUnmanaged([3]i32, std.ArrayList(u32)) = .empty,

    fn cell(n: Near, p: V) [3]i32 {
        const c: @Vector(3, i32) = @intFromFloat(@floor(p / splat(n.size)));
        return c;
    }
    pub fn init(gpa: std.mem.Allocator, s: surface.Surface, used: []const bool, size: f32) !Near {
        var out: Near = .{ .s = s, .size = size };
        for (s.points, used, 0..) |p, u, i| if (u) {
            const got = try out.map.getOrPut(gpa, out.cell(p));
            if (!got.found_existing) got.value_ptr.* = .empty;
            try got.value_ptr.append(gpa, @intCast(i));
        };
        return out;
    }
    pub fn of(gpa: std.mem.Allocator, s: surface.Surface, size: f32) !Near {
        const used = try gpa.alloc(bool, s.points.len);
        defer gpa.free(used);
        @memset(used, false);
        for (s.quads) |q| for (q) |i| {
            used[i] = true;
        };
        return .init(gpa, s, used, size);
    }
    pub fn vertex(n: Near, p: V) ?u32 {
        const c = n.cell(p);
        var best: f32 = 1;
        var found: ?u32 = null;
        for (0..27) |k| {
            const d = [3]i32{ @intCast(k % 3), @intCast(k / 3 % 3), @intCast(k / 9) };
            const list = n.map.get(.{ c[0] + d[0] - 1, c[1] + d[1] - 1, c[2] + d[2] - 1 }) orelse continue;
            for (list.items) |i| {
                const e = p - n.s.points[i];
                const far = vec.dot(e, e);
                if (far < best) {
                    best = far;
                    found = i;
                }
            }
        }
        return found;
    }
    /// `p`, moved out to `over` metres above the skin where it was lower.
    pub fn outside(n: Near, p: V, over: f32) V {
        const i = n.vertex(p) orelse return p;
        const h = vec.dot(p - n.s.points[i], n.s.normals[i]);
        return if (h < over) p + n.s.normals[i] * splat(over - h) else p;
    }
};

/// Which part of the hairs' image is for each kind: brows, lashes and beard are darker than what grows on the head, and the down
/// on the face is nearly clear, so that a gap keeps it out of the lashes when the image is small. `edge` is where the head's hair begins.
const Kind = enum { face, brow, lash, down, head, edge };
const columns = std.enums.EnumArray(Kind, [2]f32).init(.{ .face = .{ 0.0078, 0.09375 }, .brow = .{ 0.0078, 0.09375 }, .lash = .{ 0.09375, 0.125 }, .down = .{ 0.140625, 0.1875 }, .head = .{ 0.1875, 1 }, .edge = .{ 0.1875, 1 } });

pub const Grower = struct {
    mesh: *@import("material").Mesh,
    look: Look,
    s: surface.Surface,
    near: Near,
    /// Between the eyes.
    eyes: V,
    luck: std.Random,
    /// The area of the hairs that are painted on the skin as well as grown, by the skin's vertex nearest to them.
    painted: []f32,
    brows: skin.Brows,

    pub fn init(mesh: *@import("material").Mesh, look: Look, s: surface.Surface, eyes: V, luck: std.Random, known: ?known_face.Face) !Grower {
        const painted = try mesh.gpa.alloc(f32, s.points.len);
        @memset(painted, 0);
        return .{ .mesh = mesh, .look = look, .s = s, .near = try .of(mesh.gpa, s, 0.006), .eyes = eyes, .luck = luck, .painted = painted, .brows = try skin.brows(mesh.gpa, known) };
    }

    /// Has the vertices made next go with the skin nearest to `p`.
    pub fn on(g: Grower, p: V) void {
        if (g.s.follows.len > 0) if (g.near.vertex(p)) |i| {
            g.mesh.follow = g.s.follows[i];
        };
    }

    /// Has them go with the point of a lid's edge `rim` nearest to `p`: the skin of a low fold may lie nearer still.
    pub fn onLid(g: Grower, p: V, rim: []const u32) void {
        if (g.s.follows.len == 0) return;
        var best = rim[0];
        for (rim) |i| {
            if (vec.length(g.s.points[i] - p) < vec.length(g.s.points[best] - p)) best = i;
        }
        g.mesh.follow = g.s.follows[best];
    }

    /// What sets a long hair apart: how pale it is among its kind, 0 to 1, the point of the net that its end goes with, and whether
    /// `wide` is a round hair's, which shows it from every side.
    pub const Long = struct { tone: f32, low: u16, round: bool = false, tones: ?[4]u8 = null };

    /// A ribbon along `points`, `wide` at its root and `tip` of that at its end, coloured as the hair of the `kind` is.
    pub fn ribbon(g: Grower, kind: Kind, points: []const V, wide: f32, face: V, tip: f32, long: ?Long) !void {
        const m = g.mesh;
        const first: u32 = @intCast(m.positions.items.len);
        if (kind != .lash) g.on(points[0]);
        // Stubble and the like are painted on the skin too, and left out from afar. Brows are hairs alone, which paint under them would make one brown patch.
        const part = if (kind == .head or kind == .brow) "hair" else "brows";
        const from, const to = columns.get(kind);
        var column = std.math.lerp(from, to - 0.004, if (long) |l| l.tone else 0.2 + 0.6 * g.luck.float(f32));
        const root = m.follow;
        var went: f32 = 0;
        // Turned any way about itself, a ribbon shows 2 / pi of its width; turned to the skin's outside it would show an edge where one
        // looks along the skin, as from before a face over the top of its head.
        const round = if (long) |l| l.round else false;
        // Mascara holds the upper lashes together in the plane of the row.
        const spread: f32 = if (round) std.math.pi else if (kind == .lash and face[1] > 0) 1.8 - 0.8 * std.math.clamp(g.look.eyes.lined, 0, 1) else 1.8;
        const turn = (g.luck.float(f32) - 0.5) * spread;
        for (points, 0..) |p, i| {
            const way = vec.unit(points[@min(i + 1, points.len - 1)] - points[i -| 1]);
            const across = vec.unit(vec.cross(way, face));
            const side = across * splat(@cos(turn)) + vec.cross(way, across) * splat(@sin(turn));
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(points.len - 1));
            // It comes out of the skin as a point too, or it would seem to stand on it.
            const half = 0.5 * wide * @as(f32, if (round) 0.5 * std.math.pi else 1) * std.math.lerp(1, tip, t * t) * @as(f32, if (i == 0) 0.35 else 1);
            // A head that turns leaves what lies on the shoulders there.
            if (i > 0) went += vec.length(p - points[i - 1]);
            if (long) |l| if (root) |r| {
                const low = smooth(0.12, 0.30, went);
                const all = r.share[0] + r.share[1] + r.share[2];
                m.follow = .{ .at = .{ r.at[0], r.at[1], r.at[2], l.low }, .share = .{ r.share[0] / all * (1 - low), r.share[1] / all * (1 - low), r.share[2] / all * (1 - low), low } };
            };
            // Regrowth is measured along the shaft, even on short or unevenly sampled hairs.
            const v = if (kind == .head or kind == .edge) pigment(went, g.look.hair.length) else t;
            if (long) |l| if (l.tones) |tones| {
                column = std.math.lerp(from, to - 0.004, grade(tones, went));
            };
            _ = try m.vertex(p - side * splat(half), way, .{ column, v });
            _ = try m.vertex(p + side * splat(half), way, .{ column + 0.004, v });
        }
        for (0..points.len - 1) |i| {
            const a = first + @as(u32, @intCast(i * 2));
            try m.triangle(part, .{ a, a + 1, a + 3 });
            try m.triangle(part, .{ a, a + 3, a + 2 });
        }
    }

    /// Has the skin under the hair along `points` painted with it.
    pub fn covers(g: Grower, points: []const V, wide: f32, tip: f32) void {
        for (points[1..], points[0 .. points.len - 1], 0..) |b, a, i| {
            const v = g.near.vertex((a + b) * splat(0.5)) orelse continue;
            const t = (@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(points.len - 1));
            // Turned any way about itself, a ribbon hides 2 / pi of its width.
            g.painted[v] += 0.64 * wide * std.math.lerp(1, tip, t * t) * vec.length(b - a);
        }
    }

    /// The hairs' area over a square metre of the skin at each of its points, evened out over what is near.
    pub fn cover(g: Grower) ![]f32 {
        const gpa = g.mesh.gpa;
        const skin_area = try gpa.alloc(f32, g.painted.len);
        @memset(skin_area, 0);
        for (g.s.quads) |q| {
            const area = 0.5 * vec.length(vec.cross(g.s.points[q[2]] - g.s.points[q[0]], g.s.points[q[3]] - g.s.points[q[1]]));
            for (q) |i| skin_area[i] += 0.25 * area;
        }
        // Both by the same rule, so that what is spread stays as much as it was.
        const next = try gpa.alloc([2]f32, g.painted.len);
        for (0..2) |_| {
            for (next, g.painted, skin_area) |*n, hairs, area| n.* = .{ hairs, area };
            for (g.s.quads) |q| for (0..4) |k| {
                next[q[k]][0] += 0.25 * g.painted[q[(k + 1) % 4]];
                next[q[k]][1] += 0.25 * skin_area[q[(k + 1) % 4]];
            };
            for (next, g.painted, skin_area) |n, *hairs, *area| hairs.*, area.* = n;
        }
        const out = try gpa.alloc(f32, g.painted.len);
        for (out, g.painted, skin_area) |*o, hairs, area| o.* = hairs / @max(area, 1e-9);
        return out;
    }

    fn place(g: Grower, quad: usize, a: f32, b: f32) surface.Place {
        const w = [4]f32{ (1 - a) * (1 - b), a * (1 - b), a * b, (1 - a) * b };
        var out: surface.Place = .{ .p = @splat(0), .n = @splat(0), .uv = @splat(0), .region = @splat(0) };
        for (g.s.quads[quad], w, g.s.uvs[quad]) |i, x, t| {
            out.p += g.s.points[i] * splat(x);
            out.n += g.s.normals[i] * splat(x);
            for (&out.uv, t) |*o, v| o.* += v * x;
            for (&out.region, g.s.regions[i]) |*o, v| o.* += v * x;
        }
        out.n = vec.unit(out.n);
        return out;
    }

    /// Calls `each` with `to` at places on the skin, `density` to a square metre where `much` is 1.
    pub fn strew(g: Grower, density: f32, much: fn (skin.Growth) f32, to: anytype, each: fn (@TypeOf(to), surface.Place, f32) anyerror!void) !void {
        for (g.s.quads, 0..) |q, i| {
            const area = 0.5 * vec.length(vec.cross(g.s.points[q[2]] - g.s.points[q[0]], g.s.points[q[3]] - g.s.points[q[1]]));
            const middle = g.place(i, 0.5, 0.5);
            // The mouth's lining has its image among the scalp's.
            if (skin.mouth(middle.region) > 0.1) continue;
            const here = much(skin.growth(middle.uv, skin.ragged(middle.p - g.eyes, g.look), g.look.sex, g.brows));
            const want = area * density * here;
            var n: usize = @intFromFloat(want);
            if (g.luck.float(f32) < want - @floor(want)) n += 1;
            for (0..n) |_| try each(to, g.place(i, g.luck.float(f32), g.luck.float(f32)), here);
        }
    }

    pub fn head(g: Grower) !void {
        if (g.look.hair.groom == null and g.look.hair.length < tresses.least) try g.strew(1_900_000, struct {
            fn f(x: skin.Growth) f32 {
                return x.scalp * (0.4 + 0.6 * x.scalp);
            }
        }.f, g, onHead);
        if (g.look.hair.beard > 0) try g.strew(320_000 * g.look.hair.beard, struct {
            fn f(x: skin.Growth) f32 {
                return x.beard;
            }
        }.f, g, stubble);
        if (g.look.hair.down > 0) try g.strew(240_000 * g.look.hair.down, struct {
            fn f(x: skin.Growth) f32 {
                return (1 - x.scalp) * (1 - x.brow);
            }
        }.f, g, onSkin);
        // Changing brow density must not reroll the groom and eyelashes.
        var random: std.Random.DefaultPrng = .init(g.look.seed +% 901);
        var brow = g;
        brow.luck = random.random();
        try brow.strew(3_000_000 * g.look.hair.brows, struct {
            fn f(x: skin.Growth) f32 {
                return x.brow;
            }
        }.f, brow, onBrow);
    }

    /// Hair is combed over the scalp and lies in layers: each rises from its root to its own height in the mass and then follows
    /// the head. Locks part, and within one the hairs of a strand close up towards their tips.
    fn onHead(g: Grower, x: surface.Place, much: f32) !void {
        const seed: u32 = @truncate(g.look.seed +% 900);
        const root = x.p - g.eyes;
        const capped = g.look.wears.cap != null;
        if (capped and root[1] > cap.edge + 0.012) return;
        const lock = vec.cells(root * splat(1.0 / 0.017) + splat(0.35 * vec.noise(root * splat(160), seed + 4)), seed);
        const strand = vec.cells(root * splat(1.0 / 0.0048) + splat(0.3 * vec.noise(root * splat(420), seed + 5)), seed + 1);
        const heart = strand.at * splat(0.0048);
        // The scissors take over from the clipper where the head rounds off, not all along one line.
        // Above the forehead it starts lower.
        const brow = smooth(-0.050, -0.010, root[2]) * smooth(0.075, 0.045, @abs(root[0]));
        const top = smooth(0.046, 0.108, root[1] + 0.055 * brow + 0.012 * vec.noise(root * splat(45), seed + 9));
        const front = top * smooth(-0.035, 0.010, root[2]);
        // Clipped short there, it is thin as well, and the skin shows.
        const kept = std.math.clamp(skin.faded(root, g.look) + 0.12 * vec.noise(root * splat(60), seed + 10), 0, 1);
        if (g.luck.float(f32) > std.math.lerp(0.9, 1, kept)) return;
        const stray = g.luck.float(f32) < 0.025;
        const cut = std.math.pow(f32, g.look.hair.sides, 1 - top) * std.math.pow(f32, 0.07, 1 - kept) * (0.80 + 0.25 * lock.id) * (0.86 + 0.22 * strand.id) * (0.70 + 0.34 * @sqrt(g.luck.float(f32)));
        // Short, fine and pale where the hair begins.
        const nape = smooth(-0.020, -0.075, root[1]) * smooth(-0.09, -0.13, root[2]);
        const long = @max(g.look.hair.length * cut * std.math.lerp(0.22, 1, much) * std.math.lerp(1, 0.45, nape), 0.0008);
        // Away from the crown: forward on top and to one side, down and back at the sides. Each lock has its own mind.
        const whorl = V{ 0.012, 0.088, -0.135 };
        const about = lock.at * splat(0.017);
        const sway = V{ vec.noise(about * splat(41), seed + 1), vec.noise(about * splat(41), seed + 2), vec.noise(about * splat(41), seed + 3) } * splat(0.36) +
            V{ vec.noise(heart * splat(230), seed + 6), vec.noise(heart * splat(230), seed + 7), vec.noise(heart * splat(230), seed + 8) } * splat(0.30);
        const own = V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) } * splat(if (stray) 0.30 else 0.07);
        // It turns about the crown.
        const away = root - whorl;
        const swirl = vec.unit(vec.cross(x.n, away)) * splat(1.3 * smooth(0.045, 0.004, vec.length(away)));
        const comb = vec.unit(away) + swirl + V{ 0.55 * top + 0.5 * front, 0.6 * front - 0.9 * (1 - top), -0.35 * (1 - top) - 1.7 * front } + sway + own;
        // How high over the scalp it comes to lie.
        const layer = g.luck.float(f32);
        // Cut short it stands.
        const height = long * std.math.lerp(std.math.lerp(0.22, 0.24 + 0.14 * lock.id + 0.26 * front, top), 0.68, smooth(0.024, 0.004, long)) * (0.15 + 0.85 * layer) * (if (stray) @as(f32, 1.5) else 1);
        var most: [7]V = undefined;
        const points = most[0..if (long < 0.005) 3 else 7];
        points[0] = x.p - x.n * splat(0.0004);
        var n = x.n;
        const step = long / @as(f32, @floatFromInt(points.len - 1));
        for (points[1..], points[0 .. points.len - 1], 1..) |*p, before, i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(points.len - 1));
            const rise = height * (@exp(-3.2 * (t - 1.0 / @as(f32, @floatFromInt(points.len - 1)))) - @exp(-3.2 * t));
            const flat = vec.unit(comb - n * splat(vec.dot(comb, n)));
            p.* = g.near.outside(before + flat * splat(@sqrt(@max(step * step - rise * rise, 0))) + n * splat(rise), 0.0003 + 0.6 * height * (1 - @exp(-3.2 * t)));
            if (g.near.vertex(p.*)) |v| n = vec.unit(vec.mix(n, g.s.normals[v], 0.6));
        }
        if (!stray) {
            const pull = (heart - root) * splat((0.45 + 0.35 * g.luck.float(f32)) * smooth(0, 0.028, long));
            const flat = pull - x.n * splat(vec.dot(pull, x.n));
            for (points[1..], 1..) |*p, i| {
                const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(points.len - 1));
                p.* += flat * splat(t * @sqrt(t));
            }
        }
        // No hair is straight.
        const bend = V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) } * splat(0.06 * long);
        const curl = V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) } * splat(0.02 * long);
        for (points[1..], 1..) |*p, i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(points.len - 1));
            p.* = g.near.outside(p.* + bend * splat(t * t) + curl * splat(@sin(6 * t)), 0.0002);
        }
        // A cap presses it flat.
        if (capped) for (points) |*p| {
            const i = g.near.vertex(p.*) orelse continue;
            const high = vec.dot(p.* - g.s.points[i], g.s.normals[i]);
            p.* -= g.s.normals[i] * splat(@max(high - cap.room, 0) * smooth(cap.edge - 0.030, cap.edge - 0.010, p.*[1] - g.eyes[1]));
        };
        // Fewer than there are, and wider by as much.
        const wide = std.math.lerp(0.00007, std.math.lerp(0.00011, 0.00013, kept), much);
        const edge = much < 0.45;
        if (edge) g.covers(points, wide, 0.4);
        try g.ribbon(if (edge) .edge else .head, points, wide, x.n, 0.4, null);
    }

    /// The down that skin has where it looks bare: seen against the light and along its edge.
    fn onSkin(g: Grower, x: surface.Place, _: f32) !void {
        const q = x.p - g.eyes;
        // Not on the lids' insides, nor where nobody comes near enough.
        if (skin.of(x.region, "eye_sockets") > 0.02 or q[2] < -0.11 or q[1] < -0.16) return;
        const own = V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) } * splat(0.25);
        // Away from the middle of the face, and down.
        const way = V{ std.math.copysign(smooth(0, 0.03, @abs(q[0])), q[0]), -0.7, -0.4 } + own;
        const flat = vec.unit(way - x.n * splat(vec.dot(way, x.n)));
        const long = 0.0010 + 0.0018 * g.luck.float(f32) * g.luck.float(f32) + 0.0010 * smooth(0.045, 0.065, @abs(q[0]));
        try g.ribbon(.down, &.{ x.p - x.n * splat(0.0001), x.p + (flat * splat(0.45) + x.n * splat(0.32)) * splat(long), x.p + (flat * splat(0.95) + x.n * splat(0.40)) * splat(long) }, 0.00003, x.n, 0.5, null);
    }

    fn stubble(g: Grower, x: surface.Place, much: f32) !void {
        const own = V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) };
        const way = vec.unit(x.n * splat(0.7) + V{ 0, -0.8, 0 } + own * splat(0.22));
        const long = (0.0005 + 0.0016 * g.luck.float(f32)) * (0.4 + 0.6 * much);
        try g.ribbon(.face, &.{ x.p - x.n * splat(0.0001), x.p + way * splat(long) }, 0.00011, x.n, 0.7, null);
    }

    fn onBrow(g: Grower, x: surface.Place, _: f32) !void {
        const side: f32 = if (x.uv[0] > 0.5) 1 else -1;
        const at = skin.inBrow(g.brows[if (side > 0) 0 else 1], .{ @abs(x.uv[0] - 0.5), x.uv[1] }) orelse return;
        // Up at the nose, then out along the brow, where those from its lower edge meet those from the upper.
        const t = smooth(0.02, 0.32, at.t);
        const off = std.math.clamp(at.off, -1, 1);
        var way = V{ side * std.math.lerp(0.35, 1.0, t), std.math.lerp(1.0, at.rise + 0.42 * off, t), -0.25 * t };
        way += V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) } * splat(0.16);
        way = vec.unit(way - x.n * splat(vec.dot(way, x.n)));
        const long = std.math.lerp(0.0056, 0.0080, t) * (0.6 + 0.5 * g.luck.float(f32)) * (1 - 0.40 * smooth(0.65, 1, at.t));
        var points: [4]V = undefined;
        points[0] = x.p - x.n * splat(0.0002);
        for (points[1..], 1..) |*p, i| {
            const s = @as(f32, @floatFromInt(i)) / 3;
            p.* = g.near.outside(x.p + (way + x.n * splat(0.45 * (1 - 0.75 * s))) * splat(long * s) - V{ 0, 0.0012 * s * s, 0 }, 0.0002);
        }
        const wide = 0.000085 * (0.75 + 0.5 * g.luck.float(f32));
        try g.ribbon(.brow, &points, wide, x.n, 0.1, null);
    }

    /// On the forearms: from the elbow out and round to the little finger's side, more on the back. Wet, they lie on the skin, drawn
    /// together. `hands` is as they stand.
    pub fn arms(g: Grower, limbs: wear.Limbs, hands: [2][21]V) !void {
        const seed: u32 = @truncate(g.look.seed +% 950);
        const wet = g.look.skin.wet;
        for (g.s.quads, 0..) |q, i| {
            const middle = g.place(i, 0.5, 0.5);
            const side: usize = if (middle.p[0] > 0) 0 else 1;
            const j = &hands[side];
            const far = vec.length(limbs.wrists[side] - limbs.elbows[side]);
            const along = (limbs.wrists[side] - limbs.elbows[side]) / splat(far);
            const from = middle.p - limbs.elbows[side];
            const down = vec.dot(from, along);
            if (down < -0.05 or down > far or vec.length(from - along * splat(down)) > 0.09) continue;
            const across = vec.unit(j[17] - j[5]);
            const back = -pose.palm(j.*, across, vec.unit(j[9] - j[0]));
            const much = smooth(-0.5, 0.4, vec.dot(middle.n, vec.unit(back + across * splat(0.5)))) * smooth(-0.05, 0.04, down) * smooth(far, far - 0.04, down);
            const area = 0.5 * vec.length(vec.cross(g.s.points[q[2]] - g.s.points[q[0]], g.s.points[q[3]] - g.s.points[q[1]]));
            const want = area * 75_000 * g.look.hair.arms * much;
            var n: usize = @intFromFloat(want);
            if (g.luck.float(f32) < want - @floor(want)) n += 1;
            for (0..n) |_| {
                const x = g.place(i, g.luck.float(f32), g.luck.float(f32));
                const own = V{ g.luck.floatNorm(f32), g.luck.floatNorm(f32), g.luck.floatNorm(f32) } * splat(0.16);
                const sway = V{ vec.noise(x.p * splat(45), seed), vec.noise(x.p * splat(45), seed + 1), vec.noise(x.p * splat(45), seed + 2) } * splat(0.45);
                const way = along + across * splat(0.55) + sway + own;
                const clump = vec.cells(x.p * splat(1.0 / 0.007), seed + 3).at * splat(0.007) + way * splat(0.012) - x.p;
                const long = (0.009 + 0.013 * g.luck.float(f32)) * (0.6 + 0.4 * much);
                const stands = (0.18 + 0.30 * g.luck.float(f32)) * (1 - wet);
                var points: [8]V = undefined;
                points[0] = x.p - x.n * splat(0.0002);
                var up = x.n;
                for (points[1..], points[0 .. points.len - 1], 1..) |*p, before, k| {
                    const t = @as(f32, @floatFromInt(k)) / (points.len - 1);
                    const to = vec.unit(vec.mix(vec.unit(way), vec.unit(clump), 0.75 * wet * t));
                    const flat = vec.unit(to - up * splat(vec.dot(to, up)));
                    p.* = g.near.outside(before + (flat + up * splat(stands * (1 - 1.3 * t))) * splat(long / (points.len - 1)), 0.00006);
                    if (g.near.vertex(p.*)) |v| up = g.s.normals[v];
                }
                const first = g.mesh.positions.items.len;
                try g.ribbon(.edge, &points, 0.00007, x.n, 0.3, null);
                if (g.s.moves.len > 0) if (g.near.vertex(x.p)) |v| for (g.mesh.positions.items[first..], g.mesh.normals.items[first..]) |*p, *t| {
                    p.* = pose.moved(g.s.moves[v], p.*);
                    t.* = pose.turned(g.s.moves[v], t.*);
                };
            }
        }
    }

    /// Along the lids' rims, `rim` being one eye's points of the skin in order round it.
    pub fn lashes(g: Grower, e: model.Eye, rim: []const u32) !void {
        var left: V = g.s.points[rim[0]];
        var right: V = left;
        for (rim) |i| {
            const p = g.s.points[i];
            if (p[0] < left[0]) left = p;
            if (p[0] > right[0]) right = p;
        }
        const outer: f32 = if (e.middle[0] > 0) 1 else -1;
        // An upper lid has 90 to 160 of 8 to 12 mm, a lower one 75 to 80 of 6 to 8, and as many young ones among them.
        for ([_]struct { n: usize, long: f32, up: f32, groups: f32 }{ .{ .n = 420, .long = 0.0100, .up = 1, .groups = 34 }, .{ .n = 190, .long = 0.0062, .up = -1, .groups = 24 } }) |row| {
            for (0..row.n) |_| {
                const f = g.luck.float(f32) * @as(f32, @floatFromInt(rim.len));
                const i: usize = @min(@as(usize, @intFromFloat(f)), rim.len - 1);
                const root = vec.mix(g.s.points[rim[i]], g.s.points[rim[(i + 1) % rim.len]], f - @floor(f));
                const along = (root[0] - left[0]) / (right[0] - left[0]);
                const middle = std.math.lerp(left[1], right[1], along);
                const outward = if (outer > 0) along else 1 - along;
                if ((root[1] - middle) * row.up < 0.0006 or outward < 0.10) continue;
                // Three to five lean together until their tips meet; a third of the groups stay loose.
                const cell = along * row.groups;
                const spot = cell + 0.28 * @sin(2.2 * cell + row.up + outer);
                const own = @mod(@sin(@floor(spot) * 12.99 + row.up * 4.1 + outer) * 437.58, 1);
                const loose = @mod(own * 17.3, 1) < 0.33;
                const pulled: f32 = if (loose) 0 else (@floor(spot) + 0.3 + 0.4 * own - spot) / row.groups * (right[0] - left[0]);
                // Longest three quarters of the way out.
                const young: f32 = if (g.luck.float(f32) < 0.5) 0.35 + 0.4 * g.luck.float(f32) else 1;
                const long = young * row.long * std.math.lerp(1, 0.87, g.look.sex) * (0.82 + 0.26 * own + 0.08 * g.luck.floatNorm(f32)) * std.math.lerp(0.62, 1.08, smooth(0.05, 0.72, outward)) * smooth(1.12, 0.92, outward);
                // Fanned about the eye. Each leaves the lid forwards and a little down, and bends up along an arc; the lower ones the other way.
                const fan = outer * (std.math.lerp(-0.47, 0.68, outward) + 0.48 * smooth(0.70, 1, outward) + 0.035 * g.luck.floatNorm(f32) + 0.26 * (own - 0.5));
                const back = g.luck.float(f32);
                var points: [9]V = undefined;
                // The lower row grows below the wet margin.
                const margin: f32 = if (row.up > 0) 0.0001 else 0.00045;
                points[0] = root + V{ 0, row.up * (margin + 0.0005 * back), 0.0004 + 0.0008 * back };
                const curl: f32 = if (row.up > 0) 1.35 else 0.75;
                const bend = (curl + 0.38 * g.look.eyes.lined) * (0.9 + 0.2 * own) + 0.10 * g.luck.floatNorm(f32);
                const initial: f32 = if (row.up > 0) -0.25 else -0.13;
                for (points[1..], points[0 .. points.len - 1], 0..) |*p, before, k| {
                    const t = (@as(f32, @floatFromInt(k)) + 0.5) / (points.len - 1);
                    const rise = initial + bend * t;
                    p.* = before + V{ @sin(fan) * @cos(rise), row.up * @sin(rise), @cos(fan) * @cos(rise) } * splat(long / (points.len - 1)) + V{ 0.9 * pulled / (points.len - 1), 0, 0 };
                }
                g.onLid(root, rim);
                // Coated upper lashes keep more of their thickness towards the tips.
                const lined = g.look.eyes.lined;
                const coat: f32 = if (row.up > 0) 1.1 else 0.6;
                const tip = if (row.up > 0) 0.12 + 0.14 * lined else 0.16;
                // A fixed forward axis can align with a curled tip and flip the ribbon. Use the normal halfway along the arc.
                const angle = initial + 0.5 * bend;
                const normal: V = if (row.up > 0) .{ -@sin(fan) * @sin(angle), @cos(angle), -@cos(fan) * @sin(angle) } else .{ 0, -1, 0.4 };
                try g.ribbon(.lash, &points, 0.00016 * (1 + coat * lined) * @as(f32, if (young < 1) 0.7 else 1), normal, tip, null);
            }
        }
    }
};

/// The points of `s` along the rims of the lids of the eye `e`: where the skin turns into its socket, in order round it.
pub fn lids(gpa: std.mem.Allocator, s: surface.Surface, e: model.Eye) ![]u32 {
    const socket = comptime for (model.regions, 0..) |n, i| {
        if (std.mem.eql(u8, n, "eye_sockets")) break i;
    } else unreachable;
    var out: std.ArrayList(u32) = .empty;
    for (s.points, s.regions, 0..) |p, r, i| if (r[socket] == 0.5 and vec.length(p - e.middle) < 0.03) try out.append(gpa, @intCast(i));
    if (out.items.len < 8) return error.NoLids;
    var middle: V = @splat(0);
    for (out.items) |i| middle += s.points[i] / splat(@floatFromInt(out.items.len));
    std.mem.sort(u32, out.items, .{ s.points, middle }, struct {
        fn f(c: struct { []const V, V }, a: u32, b: u32) bool {
            return round(c[0][a] - c[1]) < round(c[0][b] - c[1]);
        }
        fn round(d: V) f32 {
            // Wide and low as an eye is, the corners would crowd together.
            return std.math.atan2(d[1] * 2.5, d[0]);
        }
    }.f);
    return out.items;
}

/// How far the lids whose rims are `rim` stand open before the middle of the eye `e`, metres.
pub fn opening(e: model.Eye, rim: []const V) f32 {
    var low: f32 = 9;
    var high: f32 = -9;
    for (rim) |p| if (@abs(p[0] - e.middle[0]) < 0.002) {
        low = @min(low, p[1]);
        high = @max(high, p[1]);
    };
    return high - low;
}

test "lined lashes taper without twisting and the lower row clears the wet margin" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var mesh: @import("material").Mesh = .{ .gpa = arena.allocator() };
    var random: std.Random.DefaultPrng = .init(3);
    var rim = [_]V{ .{ 0.015, 0, 0 }, .{ 0.030, 0.005, 0 }, .{ 0.045, 0, 0 }, .{ 0.030, -0.005, 0 } };
    var regions: [4]model.Region = @splat(@splat(0));
    const g = try Grower.init(&mesh, .{ .seed = 3, .eyes = .{ .lined = 1 } }, .{ .points = &rim, .regions = &regions, .quads = &.{}, .uvs = &.{} }, @splat(0), random.random(), null);
    try g.lashes(.{ .middle = .{ 0.03, 0, 0 }, .outside = @splat(0.012), .iris = 0.006 }, &.{ 0, 1, 2, 3 });
    const p = mesh.positions.items;
    try std.testing.expect(p.len > 18 * 100);
    for (0..p.len / 18) |i| {
        const start = i * 18;
        const y = (p[start][1] + p[start + 1][1]) * 0.5;
        if (y < 0) {
            try std.testing.expect(y < -0.00104);
        } else for (0..8) |k| {
            const j = start + 2 * k;
            const a = @as(V, p[j + 1]) - @as(V, p[j]);
            const b = @as(V, p[j + 3]) - @as(V, p[j + 2]);
            try std.testing.expect(vec.dot(a, b) > 0);
        }
        try std.testing.expect(vec.length(@as(V, p[start + 16]) - @as(V, p[start + 17])) < 0.00009);
    }
}

test "an eye is as open as its lids are apart before its middle" {
    const e: model.Eye = .{ .middle = .{ 0.03, 1.6, 0 }, .outside = @splat(0.012), .iris = 0.006 };
    try std.testing.expectApproxEqAbs(0.010, opening(e, &.{ .{ 0.030, 1.604, 0 }, .{ 0.031, 1.594, 0 }, .{ 0.018, 1.62, 0 }, .{ 0.042, 1.58, 0 } }), 1e-6);
}

fn grade(tones: [4]u8, distance: f32) f32 {
    const t = @min(distance / 0.060, 3);
    const i: usize = @min(@as(usize, @intFromFloat(t)), 2);
    return std.math.lerp(@as(f32, @floatFromInt(tones[i])), @as(f32, @floatFromInt(tones[i + 1])), t - @as(f32, @floatFromInt(i))) / 255;
}

test "strand tones interpolate by distance and keep the last colour" {
    const tones = [4]u8{ 0, 255, 0, 255 };
    try std.testing.expectApproxEqAbs(0.5, grade(tones, 0.03), 1e-6);
    try std.testing.expectEqual(1, grade(tones, 0.38));
}

fn pigment(distance: f32, length: f32) f32 {
    return @min(0.99, distance / @max(length, 0.001));
}

test "root colour is sampled in metres even for a short strand" {
    try std.testing.expectApproxEqAbs(0.032, pigment(0.032, 0.5) * 0.5, 1e-6);
    try std.testing.expect(pigment(0.005, 0.5) < 0.02 and pigment(0.51, 0.5) < 1);
}

/// Its images: each column is another hair, from the root down to the tip.
pub fn paint(gpa: std.mem.Allocator, look: Look, side: u32) !surface.Images {
    const extended = if (look.hair.groom) |bytes| try @import("groom.zig").Groom.version(bytes) == 3 else false;
    const out = try surface.blank(gpa, side);
    var random: std.Random.DefaultPrng = .init(look.seed +% 77);
    const luck = random.random();
    // Hairs lie eight texels wide, so that the smaller images still hold their colours apart.
    // Along the head's they go from dark to pale.
    var shade: Look.Hair = undefined;
    var grey: ?f32 = undefined;
    var sleek: f32 = undefined;
    for (0..side) |x| {
        if (x % 8 == 0) {
            const at = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(side));
            var h = look.hair;
            if (at < columns.get(.head)[0]) {
                h.roots = 0;
                h.dye = splat(1);
            }
            // No two are alike, and the sun has bleached some.
            const head = columns.get(.head);
            const position = (at - head[0]) / (head[1] - head[0]);
            const tone = if (extended) 2 * position - 0.5 else position;
            // Highlighted locks are lightened nearer to the scalp than their neighbours.
            if (at >= head[0] and h.groom != null) {
                h.roots *= @exp(1.8 * (0.38 - std.math.clamp(tone, 0, 1)));
            }
            // A pale blond's brows and lashes are brown.
            h.melanin = if (at < columns.get(.face)[1]) @max(3.2 * h.melanin, 0.45) * @exp(0.4 * luck.floatNorm(f32)) else if (at < columns.get(.down)[0]) @max(3 * h.melanin, 5) else if (at < columns.get(.down)[1]) (h.melanin * 0.25 + 0.2) * @exp(0.5 * luck.floatNorm(f32)) else h.melanin * @exp(2.0 * (0.5 - tone) + 0.12 * luck.floatNorm(f32));
            if (at < columns.get(.face)[1]) h.red = @max(h.red, 0.6);
            shade = h;
            // What is short and fine lies too many ways to glint.
            sleek = if (at < columns.get(.down)[1]) 0.8 else 0.24 + 0.14 * luck.float(f32);
            grey = if (luck.float(f32) < h.grey) 0.42 + 0.2 * luck.float(f32) else null;
        }
        // Extra pigment in unbleached roots absorbs the indirect light crossing neighbouring fibres.
        const cover = if (grey == null) smooth(2.8, 5.8, shade.melanin * shade.roots) else 0;
        for (0..side) |y| {
            const t = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(side));
            var h = shade;
            // It is the dark pigment that the sun has left there.
            const more = 1 + h.roots * @exp(-t * look.hair.length / look.hair.regrown);
            h.melanin *= more;
            h.red /= more;
            const color = (if (grey) |pale| splat(pale) else h.tint()) * splat(0.72 + 0.65 * t * t) * h.dye;
            const mask = surface.byte(cover * smooth(2 * h.regrown, 0, t * h.length));
            inline for (0..3) |c| {
                out.mask[(y * side + x) * 4 + c] = mask;
                out.color[(y * side + x) * 4 + c] = surface.byte(surface.srgb(color[c]));
                out.normal[(y * side + x) * 4 + c] = if (c == 2) 255 else 128;
                out.roughness[(y * side + x) * 4 + c] = surface.byte(sleek);
            }
        }
    }
    return out;
}

test "regrowth separates the tones of a groom near the scalp" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var look: Look = .{ .seed = 1, .hair = .{ .length = 0.50, .melanin = 0.03, .roots = 10, .regrown = 0.02 } };
    const plain = try paint(arena.allocator(), look, 64);
    var header: [16]u8 = @splat(0);
    header[0..4].* = "BHAR".*;
    header[4] = 2;
    header[12] = 2;
    look.hair.groom = &header;
    const locks = try paint(arena.allocator(), look, 64);
    try std.testing.expect(locks.color[16 * 4] < plain.color[16 * 4]);
    try std.testing.expect(locks.color[56 * 4] > plain.color[56 * 4]);
    try std.testing.expectEqualSlices(u8, plain.color[63 * 64 * 4 ..], locks.color[63 * 64 * 4 ..]);
    header[4] = 3;
    const extended = try paint(arena.allocator(), look, 64);
    try std.testing.expect(extended.color[16 * 4] < locks.color[16 * 4]);
    try std.testing.expect(extended.color[56 * 4] > locks.color[56 * 4]);
    try std.testing.expectEqualSlices(u8, locks.color[0 .. 8 * 4], extended.color[0 .. 8 * 4]);
    header[4] = 2;
    look.hair.dye = .{ 1, 0.5, 1 };
    const dyed = try paint(arena.allocator(), look, 64);
    try std.testing.expectEqualSlices(u8, locks.color[0 .. 8 * 4], dyed.color[0 .. 8 * 4]);
    try std.testing.expect(dyed.color[56 * 4 + 1] < locks.color[56 * 4 + 1]);
    look.hair.dye[1] = 1.1;
    try std.testing.expect(!look.valid());
}

test "only dark regrowth masks indirect shine, never lashes, bleached tips or grey hair" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var look: Look = .{ .seed = 1, .hair = .{ .length = 0.50, .melanin = 0.3, .roots = 20, .regrown = 0.02 } };
    const roots = (try paint(arena.allocator(), look, 64)).mask;
    try std.testing.expect(roots[16 * 4] > roots[56 * 4]);
    try std.testing.expectEqual(0, roots[0]);
    try std.testing.expectEqual(0, roots[(8 * 64 + 16) * 4]);
    look.hair.grey = 1;
    try std.testing.expectEqual(0, (try paint(arena.allocator(), look, 64)).mask[16 * 4]);
}

test "skin is painted with as much hair as grows over it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const across = 21;
    // A level net of a millimetre, a hair along each of its lines a tenth as wide as they are apart.
    var points: [across * across]V = undefined;
    var normals: [points.len]V = @splat(.{ 0, 1, 0 });
    var regions: [points.len]model.Region = @splat(@splat(0));
    for (&points, 0..) |*p, i| p.* = .{ 0.001 * @as(f32, @floatFromInt(i % across)), 0, 0.001 * @as(f32, @floatFromInt(i / across)) };
    var quads: [(across - 1) * (across - 1)][4]u32 = undefined;
    for (&quads, 0..) |*q, i| {
        const a: u32 = @intCast(i / (across - 1) * across + i % (across - 1));
        q.* = .{ a, a + across, a + across + 1, a + 1 };
    }
    var mesh: @import("material").Mesh = .{ .gpa = arena.allocator() };
    var random: std.Random.DefaultPrng = .init(1);
    const g: Grower = try .init(&mesh, .{ .seed = 1 }, .{ .points = &points, .normals = &normals, .regions = &regions, .quads = &quads, .uvs = &.{} }, @splat(0), random.random(), null);
    for (0..across) |z| {
        var hair: [across]V = undefined;
        for (&hair, 0..) |*p, x| p.* = .{ 0.001 * @as(f32, @floatFromInt(x)), 0.0002, 0.001 * @as(f32, @floatFromInt(z)) };
        g.covers(&hair, 0.0001, 1);
    }
    const over = try g.cover();
    try std.testing.expectApproxEqAbs(0.064, over[across * (across / 2) + across / 2], 0.02);
}

test "brow sampling leaves the next strand's random stream alone" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var mesh: @import("material").Mesh = .{ .gpa = arena.allocator() };
    var random: std.Random.DefaultPrng = .init(7);
    var control = random;
    var points = [_]V{ .{ 0, 0, 0 }, .{ 0.001, 0, 0 }, .{ 0.001, 0.001, 0 }, .{ 0, 0.001, 0 } };
    var normals: [4]V = @splat(.{ 0, 0, 1 });
    var regions: [4]model.Region = @splat(@splat(0));
    var quads = [_][4]u32{.{ 0, 1, 2, 3 }};
    const patch: surface.Surface = .{ .points = &points, .normals = &normals, .regions = &regions, .quads = &quads, .uvs = &.{@splat(.{ 0, 0 })} };
    const g = try Grower.init(&mesh, .{ .seed = 7, .hair = .{ .length = 0.5, .down = 0 } }, patch, @splat(0), random.random(), null);
    try g.head();
    try std.testing.expectEqual(control.random().int(u64), g.luck.int(u64));
}

test "a hair that would dip into the skin is pushed out of it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var points = [_]V{ .{ 0, 0, 0 }, .{ 0.004, 0, 0 } };
    var normals: [2]V = @splat(.{ 0, 1, 0 });
    var regions: [2]model.Region = @splat(@splat(0));
    const near: Near = try .init(arena.allocator(), .{ .points = &points, .normals = &normals, .regions = &regions, .quads = &.{}, .uvs = &.{} }, &.{ true, true }, 0.006);
    try std.testing.expectApproxEqAbs(0.001, near.outside(.{ 0.001, -0.002, 0 }, 0.001)[1], 1e-6);
    try std.testing.expectEqual(V{ 0.001, 0.003, 0 }, near.outside(.{ 0.001, 0.003, 0 }, 0.001));
}
