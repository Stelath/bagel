//! Things let fall on a surface one after another, each a real shape: stones and crumbs of earth, and any mesh, as leaves
//! and twigs. Each looks for a low place, leans as the ground does there, comes to rest on what lies under it and hides that.
//! They are painted afterwards, from where on the thing each texel lies, so that the grain of a stone goes through it.

const std = @import("std");
const Maker = @import("maker.zig").Maker;
const Field = @import("maker.zig").Field;
const Mesh = @import("mesh.zig").Mesh;
const field = @import("field.zig");
const space = @import("space.zig");
const V = space.V;
const splat = space.splat;

/// A stone, a clod, a crumb: a body cut by planes all round, which water or frost then wore.
pub const Body = struct {
    /// Metres from its middle to its sides: along, across and up.
    half: V,
    /// 0 with the edges it broke with, 1 an egg.
    worn: f32 = 0.5,
    /// How far lumps and pits move its face, as a share of its shortest half, and metres from one lump to the next.
    lumps: f32 = 0.1,
    lump: f32 = 0.02,
    octaves: u32 = 3,
    /// The most it leans of itself, in radians.
    lean: f32 = 0.25,
    seed: u32,

    fn shift(b: Body) V {
        return splat(@as(f32, @floatFromInt(b.seed % 977)) * 1.37);
    }
};

/// A body whole, its underside too, for one that lies free: the pile's own surface has one height for each place.
pub const Solid = struct {
    body: Body,
    cut: Cut,

    pub fn init(b: Body) Solid {
        return .{ .body = b, .cut = .init(b, .{}) };
    }

    /// The point of its face that lies `way` from its middle, in metres along its own axes.
    pub fn at(s: Solid, way: V) V {
        const b = s.body;
        const on = way * splat(s.cut.out(way));
        if (b.lumps == 0) return on;
        return on + space.unit(way) * splat(b.lumps * b.half[2] * space.layers(on * splat(1 / b.lump) + b.shift(), 13, b.octaves));
    }

    /// Adds it to a mesh as it lies, moved by `by`, all of it unrolled on the square `cell` of the image: its left, its top and its
    /// side. `across` squares of triangles to a side, an even number.
    pub fn raise(s: Solid, mesh: *Mesh, part: []const u8, lie: Lie, by: V, cell: [3]f32, across: u32) !void {
        const first: u32 = @intCast(mesh.positions.items.len);
        const n: f32 = @floatFromInt(across);
        for (0..across + 1) |y| for (0..across + 1) |x| {
            const fx = (2 * @as(f32, @floatFromInt(x)) - n) / n;
            const fy = (2 * @as(f32, @floatFromInt(y)) - n) / n;
            const way = unrolled(fx, fy);
            const a = space.unit(space.cross(way, if (@abs(way[2]) < 0.7) V{ 0, 0, 1 } else V{ 1, 0, 0 }));
            const b = space.cross(way, a);
            const step = splat(1.5 / n);
            const normal = space.cross(s.at(space.unit(way + a * step)) - s.at(space.unit(way - a * step)), s.at(space.unit(way + b * step)) - s.at(space.unit(way - b * step)));
            _ = try mesh.vertex(upright(lie.turn.out(s.at(way)) + lie.at) + by, upright(lie.turn.out(normal)), .{ cell[0] + 0.5 * (fx + 1) * cell[2], cell[1] + 0.5 * (fy + 1) * cell[2] });
        };
        for (0..across) |y| for (0..across) |x| {
            const a = first + @as(u32, @intCast(y * (across + 1) + x));
            const b = a + across + 1;
            // Cut along the image's folds, never over them: that would leave a fin.
            const down = (2 * x < across) == (2 * y < across);
            try mesh.triangle(part, if (down) .{ a, b, a + 1 } else .{ a, b + 1, a + 1 });
            try mesh.triangle(part, if (down) .{ a + 1, b, b + 1 } else .{ a, b, b + 1 });
        };
    }
};

/// The tile's across, down and up as a mesh has them, whose y is up.
fn upright(p: V) V {
    return .{ p[0], p[2], p[1] };
}

/// The way from a body's middle that `x` and `y`, -1 to 1, of its image show: its top in the middle, its underside at the corners.
/// The two halves of each edge are one, to the bit.
pub fn unrolled(x: f32, y: f32) V {
    const z = 1 - @abs(x) - @abs(y);
    const fold = @max(-z, 0);
    return space.unit(.{ x + (if (x >= 0) -fold else fold) + 0.0, y + (if (y >= 0) -fold else fold) + 0.0, z });
}

/// Where a thing falls.
pub const Fall = struct {
    /// Metres across the tile and down.
    at: [2]f32,
    /// Radians round the vertical.
    turn: f32 = 0,
    /// Metres round `at` in which it looks for the lowest place, and how often.
    roam: f32 = 0,
    tries: u32 = 1,
    /// How deep it lies in what is under it: a body by this share of its shortest half, a mesh with this share of its points.
    sunk: f32 = 0.1,
    /// How far a mesh gives way to the ground under it: 0 a stick, 1 a wet leaf.
    drape: f32 = 0,
    /// The chance that a stone stays on top of a larger one, where it finds nothing else. Otherwise it is gone.
    perch: f32 = 1,
};

/// How a body came to rest: metres from its middle to its farthest side, 0 for a mesh; where its middle is, across the tile, down
/// and up; and how it is turned.
pub const Lie = struct { long: f32 = 0, at: V = splat(0), turn: Turn = .{} };

pub const Pile = struct {
    m: Maker,
    /// Metres; the surface's own, raised where something lies.
    height: Field,
    /// The number of the thing that is seen at each texel, counted from 0 as they fell, or `none`.
    piece: []u32,
    /// Where on it: on a body metres from its middle along its own axes, on a mesh its image's two numbers, and 1 on the front
    /// or -1 on the back.
    on: []V,
    lies: std.ArrayList(Lie) = .empty,

    pub const none = std.math.maxInt(u32);

    pub fn init(m: Maker, height: Field) !Pile {
        const p: Pile = .{ .m = m, .height = height, .piece = try m.gpa.alloc(u32, height.len), .on = try m.gpa.alloc(V, height.len) };
        @memset(p.piece, none);
        return p;
    }

    /// The height at a point of the tile, in metres across and down.
    fn under(p: Pile, x: f32, y: f32) f32 {
        return p.height[p.index(x, y)];
    }

    fn index(p: Pile, x: f32, y: f32) usize {
        const t = p.m.texel();
        return field.wrap(y / t[1], p.m.side) * p.m.side + field.wrap(x / t[0], p.m.side);
    }

    /// Lets a stone fall. Returns its number, or null where it did not stay.
    pub fn stone(p: *Pile, b: Body, f: Fall) !?u32 {
        const id: u32 = @intCast(p.lies.items.len);
        var random: std.Random.DefaultPrng = .init(b.seed);
        const r = random.random();
        const own = Turn.about(.{ 0, 0, 1 }, f.turn);
        // The lowest of the places it could roll to.
        var place = f.at;
        var rest: f32 = std.math.inf(f32);
        var perched = true;
        var slope: [2]f32 = .{ 0, 0 };
        for (0..f.tries) |t| {
            const far = if (t == 0) 0 else f.roam * @sqrt(r.float(f32));
            const way = std.math.tau * r.float(f32);
            const at = [2]f32{ f.at[0] + far * @cos(way), f.at[1] + far * @sin(way) };
            const on = p.piece[p.index(at[0], at[1])];
            const up = on != none and p.lies.items[on].long > 1.3 * b.half[0];
            if (up and !perched) continue;
            var high: [rings.len]f32 = undefined;
            var plane: V = splat(0);
            for (rings, &high) |ring, *h| {
                const d = own.out(.{ ring[0] * b.half[0], ring[1] * b.half[1], 0 });
                h.* = p.under(at[0] + d[0], at[1] + d[1]);
                plane += V{ d[0], d[1], 1 } * splat(h.*);
            }
            // The plane through them, as the places round it are even.
            var spread: V = splat(1e-12);
            for (rings) |ring| {
                const d = own.out(.{ ring[0] * b.half[0], ring[1] * b.half[1], 0 });
                spread += V{ d[0] * d[0], d[1] * d[1], 1 };
            }
            const fit = plane / spread;
            var lies: f32 = -std.math.inf(f32);
            for (rings, high) |ring, h| {
                const d = own.out(.{ ring[0] * b.half[0], ring[1] * b.half[1], 0 });
                lies = @max(lies, h - 0.7 * (d[0] * fit[0] + d[1] * fit[1]) + b.half[2] * @sqrt(@max(0, 1 - ring[0] * ring[0] - ring[1] * ring[1])));
            }
            if (lies < rest or perched and !up) {
                rest = lies;
                perched = up;
                place = at;
                slope = .{ fit[0], fit[1] };
            }
        }
        if (perched and r.float(f32) > f.perch) return null;
        rest -= f.sunk * b.half[2];
        const steep = @sqrt(slope[0] * slope[0] + slope[1] * slope[1]);
        const lean = Turn.about(space.unit(.{ slope[1] + 1e-9, -slope[0], 0 }), -std.math.atan(@min(0.7 * steep, 0.8)));
        const tip = std.math.tau * r.float(f32);
        const turn = lean.after(Turn.about(.{ @cos(tip), @sin(tip), 0 }, b.lean * (2 * r.float(f32) - 1))).after(own);
        try p.lies.append(p.m.gpa, .{ .long = b.half[0], .at = .{ place[0], place[1], rest }, .turn = turn });
        const cut: Cut = .init(b, turn);
        const texel = p.m.texel();
        const reach = 1.25 * @max(b.half[0], @max(b.half[1], b.half[2]));
        const first = [2]i64{ @intFromFloat(@floor((place[0] - reach) / texel[0])), @intFromFloat(@floor((place[1] - reach) / texel[1])) };
        const last = [2]i64{ @intFromFloat(@ceil((place[0] + reach) / texel[0])), @intFromFloat(@ceil((place[1] + reach) / texel[1])) };
        const shift = b.shift();
        const by = splat(1 / b.lump);
        const deep = b.lumps * b.half[2];
        var y = first[1];
        while (y <= last[1]) : (y += 1) {
            var guess = reach;
            var x = first[0];
            while (x <= last[0]) : (x += 1) {
                var d: V = .{ (@as(f32, @floatFromInt(x)) + 0.5) * texel[0] - place[0], (@as(f32, @floatFromInt(y)) + 0.5) * texel[1] - place[1], 0 };
                if (d[0] * d[0] + d[1] * d[1] > reach * reach) continue;
                // Its outline is no more even than its face.
                if (deep > 0) {
                    const q = d * by + shift;
                    d += V{ space.noise(q, 11), space.noise(q, 12), 0 } * splat(0.8 * deep);
                }
                const z = cut.top(d, guess) orelse continue;
                guess = z;
                const i = texelAt(p.m, x, y);
                if (rest + z + 2 * deep <= p.height[i]) continue;
                const on = turn.in(.{ d[0], d[1], z });
                const top = rest + z + if (deep > 0) deep * space.layers(on * by + shift, 13, b.octaves) else 0;
                if (top <= p.height[i]) continue;
                p.height[i] = top;
                p.piece[i] = id;
                p.on[i] = on;
            }
        }
        return id;
    }

    /// Lays a mesh, whose y is up, on what is there. `whole.has(on)` says whether there is anything at a point of it, for holes
    /// and torn edges. Returns its number.
    pub fn lay(p: *Pile, mesh: Mesh, f: Fall, whole: anytype) !u32 {
        const id: u32 = @intCast(p.lies.items.len);
        try p.lies.append(p.m.gpa, .{});
        const n = mesh.positions.items.len;
        const points = try p.m.gpa.alloc(V, n);
        defer p.m.gpa.free(points);
        const ground = try p.m.gpa.alloc(f32, n);
        defer p.m.gpa.free(ground);
        const own = Turn.about(.{ 0, 0, 1 }, f.turn);
        var random: std.Random.DefaultPrng = .init(id);
        const r = random.random();
        var best: V = splat(std.math.inf(f32));
        for (0..f.tries) |t| {
            const far = if (t == 0) 0 else f.roam * @sqrt(r.float(f32));
            const way = std.math.tau * r.float(f32);
            const at = [2]f32{ f.at[0] + far * @cos(way), f.at[1] + far * @sin(way) };
            var sum: f32 = 0;
            for (mesh.positions.items) |q| {
                const d = own.out(.{ q[0], q[2], 0 });
                sum += p.under(at[0] + d[0], at[1] + d[1]);
            }
            if (sum < best[2]) best = .{ at[0], at[1], sum };
        }
        // The plane that fits what is under it, by least squares.
        var a: [3][3]f64 = @splat(@splat(0));
        var c: [3]f64 = @splat(0);
        for (mesh.positions.items, points, ground) |q, *point, *g| {
            const d = own.out(.{ q[0], q[2], 0 });
            point.* = .{ d[0], d[1], q[1] };
            g.* = p.under(best[0] + d[0], best[1] + d[1]);
            const row = [3]f64{ d[0], d[1], 1 };
            for (0..3) |i| {
                for (0..3) |j| a[i][j] += row[i] * row[j];
                c[i] += row[i] * g.*;
            }
        }
        const fit = solve(a, c);
        const lean = [2]f32{ std.math.clamp(0.6 * fit[0], -0.6, 0.6), std.math.clamp(0.6 * fit[1], -0.6, 0.6) };
        for (points, ground) |*q, g| {
            const plane = fit[2] + lean[0] * q[0] + lean[1] * q[1];
            q[2] += plane + f.drape * std.math.clamp(g - plane, -0.02, 0.02);
        }
        // Up until no more of it lies in the ground than is asked for.
        const lifts = try p.m.gpa.alloc(f32, n);
        defer p.m.gpa.free(lifts);
        for (lifts, points, ground) |*l, q, g| l.* = g - q[2];
        std.mem.sort(f32, lifts, {}, std.sort.asc(f32));
        const up = lifts[@min(n - 1, @as(usize, @intFromFloat((1 - f.sunk) * @as(f32, @floatFromInt(n)))))];
        for (mesh.parts.items) |part| for (part.triangles.items) |t| {
            p.face(id, .{ points[t[0]], points[t[1]], points[t[2]] }, .{ mesh.uvs.items[t[0]], mesh.uvs.items[t[1]], mesh.uvs.items[t[2]] }, .{ best[0], best[1], up }, whole);
        };
        return id;
    }

    fn face(p: *Pile, id: u32, corner: [3]V, uv: [3][2]f32, by: V, whole: anytype) void {
        const texel = p.m.texel();
        var q: [3][2]f32 = undefined;
        for (&q, corner) |*o, k| o.* = .{ (k[0] + by[0]) / texel[0] - 0.5, (k[1] + by[1]) / texel[1] - 0.5 };
        const area = (q[1][0] - q[0][0]) * (q[2][1] - q[0][1]) - (q[1][1] - q[0][1]) * (q[2][0] - q[0][0]);
        if (@abs(area) < 1e-9) return;
        const x0: i64 = @intFromFloat(@ceil(@min(q[0][0], q[1][0], q[2][0])));
        const x1: i64 = @intFromFloat(@floor(@max(q[0][0], q[1][0], q[2][0])));
        const y0: i64 = @intFromFloat(@ceil(@min(q[0][1], q[1][1], q[2][1])));
        const y1: i64 = @intFromFloat(@floor(@max(q[0][1], q[1][1], q[2][1])));
        var y = y0;
        while (y <= y1) : (y += 1) {
            var x = x0;
            while (x <= x1) : (x += 1) {
                const at = [2]f32{ @floatFromInt(x), @floatFromInt(y) };
                var w: [3]f32 = undefined;
                for (&w, 0..) |*v, k| {
                    const e = q[(k + 1) % 3];
                    const g = q[(k + 2) % 3];
                    v.* = ((g[0] - e[0]) * (at[1] - e[1]) - (g[1] - e[1]) * (at[0] - e[0])) / area;
                }
                if (w[0] < 0 or w[1] < 0 or w[2] < 0) continue;
                const top = by[2] + w[0] * corner[0][2] + w[1] * corner[1][2] + w[2] * corner[2][2];
                const i = texelAt(p.m, x, y);
                if (top <= p.height[i]) continue;
                const on: V = .{ w[0] * uv[0][0] + w[1] * uv[1][0] + w[2] * uv[2][0], w[0] * uv[0][1] + w[1] * uv[1][1] + w[2] * uv[2][1], if (area < 0) 1 else -1 };
                if (!whole.has(on)) continue;
                p.height[i] = top;
                p.piece[i] = id;
                p.on[i] = on;
            }
        }
    }
};

/// Places under a body, in halves of it: its middle and two rings.
const rings = blk: {
    var out: [17][2]f32 = undefined;
    out[0] = .{ 0, 0 };
    for (0..8) |k| {
        const turn = std.math.tau * @as(f32, @floatFromInt(k)) / 8;
        out[1 + k] = .{ 0.5 * @cos(turn), 0.5 * @sin(turn) };
        out[9 + k] = .{ 0.9 * @cos(turn + 0.39), 0.9 * @sin(turn + 0.39) };
    }
    break :blk out;
};

/// A turn in space, by its three axes.
const Turn = struct {
    x: V = .{ 1, 0, 0 },
    y: V = .{ 0, 1, 0 },
    z: V = .{ 0, 0, 1 },

    fn about(axis: V, by: f32) Turn {
        const c = @cos(by);
        const s = @sin(by);
        var t: [3]V = undefined;
        for (&t, [_]V{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } }) |*o, e| {
            o.* = e * splat(c) + space.cross(axis, e) * splat(s) + axis * splat(space.dot(axis, e) * (1 - c));
        }
        return .{ .x = t[0], .y = t[1], .z = t[2] };
    }
    /// From the thing's own axes to the tile's.
    fn out(t: Turn, p: V) V {
        return t.x * splat(p[0]) + t.y * splat(p[1]) + t.z * splat(p[2]);
    }
    fn in(t: Turn, p: V) V {
        return .{ space.dot(t.x, p), space.dot(t.y, p), space.dot(t.z, p) };
    }
    fn after(t: Turn, first: Turn) Turn {
        return .{ .x = t.out(first.x), .y = t.out(first.y), .z = t.out(first.z) };
    }
};

/// A body's cutting planes, seen from above. How far out a point lies, 1 on its face, is a norm of the point's shares of the way
/// to every plane, mixed with the egg's: so it grows evenly outwards, and Newton's steps from above reach its top.
const Cut = struct {
    const planes = 16;
    /// Ways in which `init` looks for its farthest corners.
    const reaches = 160;
    const P = @Vector(planes, f32);
    x: P,
    y: P,
    z: P,
    egg: [3]V,
    worn: f32,

    fn init(b: Body, turn: Turn) Cut {
        var random: std.Random.DefaultPrng = .init(b.seed +% 1);
        const r = random.random();
        const egg = [3]V{ turn.in(.{ 1, 0, 0 }) / b.half, turn.in(.{ 0, 1, 0 }) / b.half, turn.in(.{ 0, 0, 1 }) / b.half };
        // Each plane by its way and one over how far it is, in halves of the body.
        var own: [planes]V = undefined;
        for (0..planes) |k| {
            // Six close it on every side; the others break it.
            const sides = [_]V{ .{ 1, 0, 0 }, .{ -1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, -1, 0 }, .{ 0, 0, 1 }, .{ 0, 0, -1 } };
            const loose: V = .{ r.floatNorm(f32), r.floatNorm(f32), r.floatNorm(f32) };
            const n = space.unit(if (k < 6) sides[k] + loose * splat(0.16) else loose * V{ 1, 1, 0.7 });
            const far = if (k < 6) 0.80 + 0.22 * r.float(f32) else 0.62 + 0.42 * r.float(f32);
            own[k] = n / splat(far);
        }
        // Its corners reach as far as its halves and no farther.
        var most: V = splat(0);
        for (0..reaches) |k| {
            const z = 1 - (2 * @as(f32, @floatFromInt(k)) + 1) / reaches;
            const round = 2.39996 * @as(f32, @floatFromInt(k));
            const way: V = .{ @sqrt(1 - z * z) * @cos(round), @sqrt(1 - z * z) * @sin(round), z };
            var near: f32 = 0;
            for (own) |o| near = @max(near, space.dot(o, way));
            most = @max(most, @abs(way) / splat(near));
        }
        var ways: [3][planes]f32 = undefined;
        for (&ways, egg) |*w, e| for (w, own) |*o, n| {
            o.* = space.dot(e, n * most);
        };
        return .{ .x = ways[0], .y = ways[1], .z = ways[2], .egg = egg, .worn = b.worn };
    }

    /// How many times `way` its face is from its middle.
    fn out(c: Cut, way: V) f32 {
        // From where the egg's face is: a metre is so many times a pebble that the powers below would not hold it.
        const egg = 1 / space.length(c.egg[0] * splat(way[0]) + c.egg[1] * splat(way[1]) + c.egg[2] * splat(way[2]));
        const p = way * splat(egg);
        const s = @max(c.x * @as(P, @splat(p[0])) + c.y * @as(P, @splat(p[1])) + c.z * @as(P, @splat(p[2])), @as(P, @splat(0)));
        const s2 = s * s;
        const s4 = s2 * s2;
        const s8 = s4 * s4;
        const cut = @sqrt(@sqrt(@sqrt(@sqrt(@reduce(.Add, s8 * s8)))));
        return egg / (cut + (1 - cut) * c.worn);
    }

    /// The highest point of the body over `d`, from a first guess.
    fn top(c: Cut, d: V, guess: f32) ?f32 {
        const flat = c.x * @as(P, @splat(d[0])) + c.y * @as(P, @splat(d[1]));
        const egg = c.egg[0] * splat(d[0]) + c.egg[1] * splat(d[1]);
        const high = 1.6 / space.length(c.egg[2]);
        var z = guess;
        for (0..32) |_| {
            const s = @max(flat + c.z * @as(P, @splat(z)), @as(P, @splat(0)));
            const s2 = s * s;
            const s4 = s2 * s2;
            const s8 = s4 * s4;
            const s15 = s8 * s4 * s2 * s;
            const sum = @reduce(.Add, s15 * s);
            const cut = @sqrt(@sqrt(@sqrt(@sqrt(@max(sum, 1e-30)))));
            const e = egg + c.egg[2] * splat(z);
            const round = @max(space.length(e), 1e-6);
            const far = cut + (round - cut) * c.worn;
            const slope = (1 - c.worn) * cut * @reduce(.Add, s15 * c.z) / @max(sum, 1e-30) + c.worn * space.dot(e, c.egg[2]) / round;
            // Under its widest part from inside it is above, from outside it goes by.
            if (slope <= 0) {
                if (far < 1) z += 0.3 * high else if (z == high) return null else z = high;
                continue;
            }
            const step = (far - 1) / slope;
            z = if (z - step < -high) high else @min(z - step, high);
            if (@abs(step) * space.length(c.egg[2]) < 1e-3) return z;
        }
        return null;
    }
};

fn solve(a0: [3][3]f64, c0: [3]f64) [3]f32 {
    var a = a0;
    var c = c0;
    for (0..3) |i| {
        a[i][i] += 1e-9;
        for (i + 1..3) |j| {
            const k = a[j][i] / a[i][i];
            for (i..3) |l| a[j][l] -= k * a[i][l];
            c[j] -= k * c[i];
        }
    }
    var out: [3]f64 = undefined;
    var i: usize = 3;
    while (i > 0) {
        i -= 1;
        out[i] = c[i];
        for (i + 1..3) |j| out[i] -= a[i][j] * out[j];
        out[i] /= a[i][i];
    }
    return .{ @floatCast(out[0]), @floatCast(out[1]), @floatCast(out[2]) };
}

fn texelAt(m: Maker, x: i64, y: i64) usize {
    const side: i64 = @intCast(m.side);
    return @intCast(@mod(y, side) * side + @mod(x, side));
}

test "a stone comes to rest on the ground, whole across the tile's edge, and nothing stands up from its face" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const m: Maker = .{ .gpa = arena.allocator(), .side = 64, .size = .{ 0.25, 0.25 } };
    var random: std.Random.DefaultPrng = .init(3);
    const r = random.random();
    for (0..3000) |k| {
        const p: Pile = try .init(m, try m.field());
        defer _ = arena.reset(.retain_capacity);
        var pile = p;
        const half: V = .{ 0.05, 0.05 * (0.4 + 0.6 * r.float(f32)), 0.05 * (0.2 + 0.6 * r.float(f32)) };
        try std.testing.expectEqual(0, (try pile.stone(.{ .half = half, .worn = r.float(f32), .lumps = 0, .seed = @intCast(k) }, .{ .at = .{ 0, 0.01 }, .turn = 6 * r.float(f32), .sunk = 0 })).?);
        var most: f32 = 0;
        var seen: usize = 0;
        for (p.height, p.piece, p.on) |h, id, on| {
            if (id == Pile.none) continue;
            seen += 1;
            most = @max(most, h);
            errdefer std.debug.print("{d}: {any} of {any}\n", .{ k, on, half });
            try std.testing.expect(@abs(on[0]) < 1.3 * half[0] and @abs(on[1]) < 1.3 * half[0] and @abs(on[2]) < 1.3 * half[0]);
        }
        const area = @as(f32, @floatFromInt(seen)) / (64 * 64) * 0.0625 / (std.math.pi * half[0] * half[1]);
        errdefer std.debug.print("{d} {d} {d} {any}\n", .{ k, most, area, half });
        try std.testing.expect(most > 1.2 * half[2] and most < 2.6 * half[0] and area > 0.5 and area < 1.5);
        // On both sides of the edge.
        try std.testing.expect(p.piece[2 * 64 + 1] == 0 and p.piece[2 * 64 + 62] == 0);
    }
}

test "a body whole has the face its fall has, looks outwards and closes on itself" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const m: Maker = .{ .gpa = arena.allocator(), .side = 128, .size = .{ 0.25, 0.25 } };
    const b: Body = .{ .half = .{ 0.05, 0.04, 0.03 }, .worn = 0.4, .lumps = 0, .seed = 5 };
    var pile: Pile = try .init(m, try m.field());
    _ = try pile.stone(b, .{ .at = .{ 0.12, 0.12 }, .turn = 1, .sunk = 0 });
    const solid: Solid = .init(b);
    for (pile.piece, pile.on) |id, on| if (id == 0) {
        try std.testing.expectApproxEqAbs(space.length(on), space.length(solid.at(on)), 0.0002);
    };
    const pebble: Solid = .init(.{ .half = .{ 0.002, 0.0015, 0.001 }, .worn = 0.1, .lumps = 0, .seed = 6 });
    const top = pebble.at(.{ 0, 0, 1 })[2];
    try std.testing.expect(top > 0.0004 and top < 0.0011);
    var mesh: Mesh = .{ .gpa = arena.allocator() };
    const n = 16;
    try solid.raise(&mesh, "stone", pile.lies.items[0], splat(0), .{ 0, 0, 1 }, n);
    const at = pile.lies.items[0].at;
    for (mesh.parts.items[0].triangles.items) |t| {
        const p = [3]V{ mesh.positions.items[t[0]], mesh.positions.items[t[1]], mesh.positions.items[t[2]] };
        const face = space.cross(p[1] - p[0], p[2] - p[0]);
        try std.testing.expect(space.dot(face, p[0] - upright(at)) > 0);
        try std.testing.expect(space.dot(mesh.normals.items[t[0]], p[0] - upright(at)) > 0);
    }
    for (0..n + 1) |k| for ([_][2]usize{ .{ k, n - k }, .{ n * (n + 1) + k, n * (n + 1) + n - k }, .{ k * (n + 1), (n - k) * (n + 1) } }) |two| {
        try std.testing.expectEqual(mesh.positions.items[two[0]], mesh.positions.items[two[1]]);
    };
}
