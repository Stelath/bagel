//! Parts of machines for `Mesh`: bodies turned on a lathe with rounded corners, plates that lie on them or on a plane,
//! and bolts. Metres throughout, and images at their own size on whatever they are on.

const std = @import("std");
const space = @import("space.zig");
const Mesh = @import("mesh.zig").Mesh;
const V = space.V;
const splat = space.splat;
const cross = space.cross;
const unit = space.unit;

/// Where a part stands and how it is turned: `x`, `y` and `z` are unit and square to each other, x across y being z.
pub const Place = struct {
    at: V = .{ 0, 0, 0 },
    x: V = .{ 1, 0, 0 },
    y: V = .{ 0, 1, 0 },
    z: V = .{ 0, 0, 1 },

    /// At `at` with its x along `way`, and its y as near `up` as that allows.
    pub fn along(at: V, way: V, up: V) Place {
        const x = unit(way);
        const side = cross(x, up);
        const z = unit(if (space.length(side) > 1e-3) side else cross(x, if (@abs(x[1]) < 0.9) V{ 0, 1, 0 } else V{ 1, 0, 0 }));
        return .{ .at = at, .x = x, .y = cross(z, x), .z = z };
    }

    pub fn turn(p: Place, v: V) V {
        return p.x * splat(v[0]) + p.y * splat(v[1]) + p.z * splat(v[2]);
    }

    pub fn point(p: Place, v: V) V {
        return p.at + p.turn(v);
    }
};

/// A corner of a turned body's outline, metres along its axis and out from it, and the radius that rounds it off.
pub const Corner = struct { x: f32, r: f32, round: f32 = 0 };

pub const Turned = struct {
    sides: u32 = 48,
    /// Metres one tile of the image covers, round and along. Round it, whole tiles are laid.
    tile: [2]f32 = .{ 1, 1 },
    /// The image is laid flat over it from the front instead, as on the end of a drum or a shallow dome.
    face: bool = false,
    /// Flat sides, as a nut has.
    flats: bool = false,
    /// How far a point is raised off the smooth shape, by where it lies in the place's own axes; and the most metres
    /// between two such points along the outline.
    relief: ?*const fn (V) f32 = null,
    cell: f32 = std.math.inf(f32),
};

const Station = struct { x: f32, r: f32, n: [2]f32, along: f32 };

/// Turned about x of `place`. The outside is on the left of the way along `outline`.
pub fn turned(m: *Mesh, material: []const u8, place: Place, outline: []const Corner, how: Turned) !void {
    var line: std.ArrayList(Station) = .empty;
    defer line.deinit(m.gpa);
    var along: f32 = 0;
    var from: [2]f32 = .{ outline[0].x, outline[0].r };
    for (outline[1..], 1..) |c, i| {
        const way = [2]f32{ c.x - outline[i - 1].x, c.r - outline[i - 1].r };
        const long = std.math.hypot(way[0], way[1]);
        const d = [2]f32{ way[0] / long, way[1] / long };
        // How much of both edges the rounding takes, and by how much the way turns there.
        var cut: f32 = 0;
        var bend: f32 = 0;
        if (i + 1 < outline.len and c.round > 0) {
            const on = [2]f32{ outline[i + 1].x - c.x, outline[i + 1].r - c.r };
            bend = std.math.atan2(d[0] * on[1] - d[1] * on[0], d[0] * on[0] + d[1] * on[1]);
            cut = c.round * @tan(0.5 * @abs(bend));
        }
        const to = [2]f32{ c.x - d[0] * cut, c.r - d[1] * cut };
        const straight = std.math.hypot(to[0] - from[0], to[1] - from[1]);
        const steps: usize = @intFromFloat(@max(1, @ceil(straight / how.cell)));
        for (0..steps + 1) |k| {
            const t = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps));
            try line.append(m.gpa, .{ .x = std.math.lerp(from[0], to[0], t), .r = std.math.lerp(from[1], to[1], t), .n = .{ -d[1], d[0] }, .along = along + straight * t });
        }
        along += straight;
        from = to;
        if (cut == 0) continue;
        // Round the middle of the arc, which lies on the side it bends to.
        const side = std.math.sign(bend);
        const middle = [2]f32{ to[0] - d[1] * side * c.round, to[1] + d[0] * side * c.round };
        // No more than a fifth of a millimetre off the arc.
        const arcs: usize = @intFromFloat(@ceil(@abs(bend) / @min(0.4, @sqrt(1.6e-3 / c.round))));
        const next = [2]f32{ outline[i + 1].x - c.x, outline[i + 1].r - c.r };
        const far = std.math.hypot(next[0], next[1]);
        for (1..arcs + 1) |k| {
            const a = bend * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(arcs));
            // The last to the bit as the next edge has it, or relief would tear them apart.
            const n = if (k == arcs) [2]f32{ -next[1] / far, next[0] / far } else [2]f32{ -d[1] * @cos(a) - d[0] * @sin(a), d[0] * @cos(a) - d[1] * @sin(a) };
            from = .{ middle[0] - n[0] * side * c.round, middle[1] - n[1] * side * c.round };
            along += c.round * @abs(bend) / @as(f32, @floatFromInt(arcs));
            try line.append(m.gpa, .{ .x = from[0], .r = from[1], .n = n, .along = along });
        }
    }
    var widest: f32 = 0;
    for (line.items) |s| widest = @max(widest, s.r);
    const tiles = @max(1, @round(std.math.tau * widest / how.tile[0]));
    const across: u32 = if (how.flats) 2 * how.sides - 1 else how.sides;
    const first: u32 = @intCast(m.positions.items.len);
    for (line.items) |s| for (0..across + 1) |k| {
        // Clockwise from the axis' end, so that the triangles face out.
        const corner = if (how.flats) (k + 1) / 2 else k;
        const a = -Mesh.around(corner, how.sides);
        const facing = if (how.flats) -std.math.tau * (@as(f32, @floatFromInt(k / 2)) + 0.5) / @as(f32, @floatFromInt(how.sides)) else a;
        const smooth = V{ s.x, s.r * @sin(a), s.r * @cos(a) };
        const n = V{ s.n[0], s.n[1] * @sin(facing), s.n[1] * @cos(facing) };
        var p = smooth;
        var normal = n;
        if (how.relief) |f| {
            p += n * splat(f(smooth));
            normal = raised(f, smooth, n);
        }
        const uv = if (how.face) [2]f32{ smooth[2] / how.tile[0], smooth[1] / how.tile[1] } else [2]f32{ @as(f32, @floatFromInt(corner)) / @as(f32, @floatFromInt(how.sides)) * tiles, s.along / how.tile[1] };
        _ = try m.vertex(place.point(p), place.turn(normal), uv);
    };
    for (line.items[0 .. line.items.len - 1], line.items[1..], 0..) |a, b, y| {
        if (a.along == b.along) continue;
        for (0..across) |x| {
            const p = first + @as(u32, @intCast(y)) * (across + 1) + @as(u32, @intCast(x));
            const q = p + across + 1;
            if (a.r > 0) try m.triangle(material, .{ p, p + 1, if (b.r > 0) q + 1 else q });
            if (b.r > 0) try m.triangle(material, .{ p, q + 1, q });
        }
    }
}

/// The normal `n` at `p` once `f` has raised what is about it.
fn raised(f: *const fn (V) f32, p: V, n: V) V {
    const side = unit(cross(n, if (@abs(n[0]) < 0.9) V{ 1, 0, 0 } else V{ 0, 1, 0 }));
    const up = cross(n, side);
    const h = 1e-3;
    const a = (f(p + side * splat(h)) - f(p - side * splat(h))) / (2 * h);
    const b = (f(p + up * splat(h)) - f(p - up * splat(h))) / (2 * h);
    return unit(n - side * splat(a) - up * splat(b));
}

/// What parts lie on.
pub const Skin = union(enum) {
    /// The plane of a place's x and y, seen from its z.
    flat: Place,
    /// The straight part of a turned body from one corner of its outline to the next.
    round: struct { place: Place = .{}, from: Corner, to: Corner },

    pub const On = struct { p: V, n: V };

    /// At `centre`, and `off` metres along and across from there, `high` over it. On a plane both are metres along x and y;
    /// on a turned body `centre` is metres along from its first corner and radians round, from z towards y.
    pub fn at(s: Skin, centre: [2]f32, off: [2]f32, high: f32) On {
        switch (s) {
            .flat => |p| return .{ .p = p.point(.{ centre[0] + off[0], centre[1] + off[1], high }), .n = p.z },
            .round => |b| {
                const way = [2]f32{ b.to.x - b.from.x, b.to.r - b.from.r };
                const long = std.math.hypot(way[0], way[1]);
                const d = [2]f32{ way[0] / long, way[1] / long };
                const along = centre[0] + off[0];
                const a = centre[1] + off[1] / (b.from.r + d[1] * centre[0]);
                const n = V{ -d[1], d[0] * @sin(a), d[0] * @cos(a) };
                const r = b.from.r + d[1] * along;
                return .{ .p = b.place.point(V{ b.from.x + d[0] * along, r * @sin(a), r * @cos(a) } + n * splat(high)), .n = b.place.turn(n) };
            },
        }
    }

    /// The place of something that stands on it, its x straight out and its y along.
    pub fn stand(s: Skin, centre: [2]f32, high: f32) Place {
        const on = s.at(centre, .{ 0, 0 }, high);
        return .along(on.p, on.n, s.at(centre, .{ 0.01, 0 }, high).p - on.p);
    }
};

pub const Plate = struct {
    /// Along and across.
    size: [2]f32,
    thick: f32,
    /// The radii of its four corners and of the edge round its top.
    corner: f32 = 0.003,
    bevel: f32 = 0.001,
    /// Radians it is turned about its middle.
    turn: f32 = 0,
    /// The most metres between two points of it: it has to follow what it lies on.
    cell: f32 = 0.1,
    /// How far its top is raised at so many metres along and across from its middle, none at its edge: padding, dents.
    relief: ?*const fn ([2]f32) f32 = null,
    tile: [2]f32 = .{ 1, 1 },
};

/// A plate on `on`, its middle at `centre` there, open below.
pub fn plate(m: *Mesh, material: []const u8, on: Skin, centre: [2]f32, how: Plate) !void {
    const half = [2]f32{ 0.5 * how.size[0], 0.5 * how.size[1] };
    const least = @min(half[0], half[1]);
    const bevel = @min(how.bevel, how.thick);
    const corner = std.math.clamp(how.corner, bevel, least);
    const Edge = struct { p: [2]f32, n: [2]f32 };
    var edge: std.ArrayList(Edge) = .empty;
    defer edge.deinit(m.gpa);
    // Counter-clockwise from the corner at the end of both axes.
    for ([4][2]f32{ .{ 1, 1 }, .{ -1, 1 }, .{ -1, -1 }, .{ 1, -1 } }, 0..) |sign, i| {
        const middle = [2]f32{ sign[0] * (half[0] - corner), sign[1] * (half[1] - corner) };
        for (0..5) |k| {
            const a = 0.5 * std.math.pi * (@as(f32, @floatFromInt(i)) + @as(f32, @floatFromInt(k)) / 4);
            const n = [2]f32{ @cos(a), @sin(a) };
            try edge.append(m.gpa, .{ .p = .{ middle[0] + n[0] * corner, middle[1] + n[1] * corner }, .n = n });
        }
        const last = edge.items[edge.items.len - 1];
        const long = 2 * (half[if (i % 2 == 0) 0 else 1] - corner);
        const steps: usize = @intFromFloat(@max(1, @ceil(long / how.cell)));
        for (1..steps) |k| {
            const t = long * @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps));
            try edge.append(m.gpa, .{ .p = .{ last.p[0] - last.n[1] * t, last.p[1] + last.n[0] * t }, .n = last.n });
        }
    }
    const count: u32 = @intCast(edge.items.len);
    const inner: usize = @intFromFloat(@max(1, @ceil((least - bevel) / how.cell)));
    const first: u32 = @intCast(m.positions.items.len);
    // Up the side, over the edge, then in to the line its middle shrinks to.
    const over = 3;
    const rows = 2 + over + inner;
    for (0..rows) |row| for (0..count + 1) |k| {
        const e = edge.items[k % count];
        var in: f32 = 0;
        var high: f32 = 0;
        var tilt: f32 = 0;
        var p = e.p;
        if (row > 0) {
            tilt = 0.5 * std.math.pi * @min(1, @as(f32, @floatFromInt(row - 1)) / over);
            in = bevel * (1 - @cos(tilt));
            high = how.thick - bevel * (1 - @sin(tilt));
            p = .{ e.p[0] - e.n[0] * in, e.p[1] - e.n[1] * in };
        }
        if (row > 1 + over) {
            const t = @as(f32, @floatFromInt(row - 1 - over)) / @as(f32, @floatFromInt(inner));
            const spine = [2]f32{ std.math.clamp(p[0], least - half[0], half[0] - least), std.math.clamp(p[1], least - half[1], half[1] - least) };
            in += (least - bevel) * t;
            p = .{ std.math.lerp(p[0], spine[0], t), std.math.lerp(p[1], spine[1], t) };
        }
        var n = V{ e.n[0] * @cos(tilt), e.n[1] * @cos(tilt), @sin(tilt) };
        if (how.relief) |f| if (row >= 1 + over) {
            const h = 1e-3;
            const fade = space.smooth(0, 4 * how.cell, in - bevel);
            high += f(p) * fade;
            n = unit(.{ (f(.{ p[0] - h, p[1] }) - f(.{ p[0] + h, p[1] })) * fade / (2 * h), (f(.{ p[0], p[1] - h }) - f(.{ p[0], p[1] + h })) * fade / (2 * h), 1 });
        };
        const c = @cos(how.turn);
        const s = @sin(how.turn);
        const off = [2]f32{ c * p[0] - s * p[1], s * p[0] + c * p[1] };
        const here = on.at(centre, off, high);
        const x = unit(on.at(centre, .{ off[0] + 1e-2, off[1] }, high).p - on.at(centre, .{ off[0] - 1e-2, off[1] }, high).p);
        const y = cross(here.n, x);
        _ = try m.vertex(here.p, x * splat(c * n[0] - s * n[1]) + y * splat(s * n[0] + c * n[1]) + here.n * splat(n[2]), .{ p[0] / how.tile[0], p[1] / how.tile[1] });
    };
    for (0..rows - 1) |y| for (0..count) |x| try m.cell(material, first, count, @intCast(x), @intCast(y));
}

pub const Lever = struct {
    /// Half its width and half its thickness at its root and at its tip.
    root: [2]f32,
    tip: [2]f32,
    /// The radius of the ball at its end, 0 for none.
    ball: f32 = 0,
    /// Its section: 2 an ellipse, above it a bar with ever harder corners.
    square: f32 = 3,
    sides: u32 = 20,
    /// Rings along it.
    rows: u32 = 48,
    tile: [2]f32 = .{ 1, 1 },

    const Section = struct { half: [2]f32, square: f32 };

    /// Its section `along` metres of `long`: the ends are rounded off over their own thickness, and the ball swells out of the blade.
    fn section(how: Lever, along: f32, long: f32) Section {
        const from_end = @min(along, long - along) / @min(how.root[0], how.root[1]);
        const closed = @sqrt(@max(1 - std.math.pow(f32, 1 - std.math.clamp(from_end, 0, 1), 2), 0.05));
        const off = @abs(long - how.ball - along);
        const ball = if (off < how.ball) @sqrt(how.ball * how.ball - off * off) else 0;
        var half: [2]f32 = undefined;
        for (&half, how.root, how.tip) |*h, root, tip| h.* = @max(closed * std.math.lerp(root, tip, along / long), ball);
        return .{ .half = half, .square = if (ball > 0) std.math.lerp(how.square, 2, @min(ball / @max(how.tip[0], 1e-6), 1)) else how.square };
    }
};

/// A blade along a smooth curve through `points`, its flat side towards `up`, closed at both ends: a brake's or a clutch's
/// lever, a pedal, a crank. What it turns on is a `bolt`.
pub fn lever(m: *Mesh, material: []const u8, points: []const V, up: V, how: Lever) !void {
    const line = try m.gpa.alloc(V, how.rows);
    defer m.gpa.free(line);
    curve(points, line);
    var long: f32 = 0;
    for (line[0 .. line.len - 1], line[1..]) |a, b| long += space.length(b - a);
    const first: u32 = @intCast(m.positions.items.len);
    var along: f32 = 0;
    // A ring at each point, and before the first and after the last one that closes it.
    for (0..how.rows + 2) |row| {
        const i = std.math.clamp(row, 1, how.rows) - 1;
        if (row > 1 and row <= how.rows) along += space.length(line[i] - line[i - 1]);
        const way = unit(line[@min(i + 1, line.len - 1)] - line[i -| 1]);
        const side = unit(cross(way, up));
        const high = cross(side, way);
        const closes = row == 0 or row > how.rows;
        const here = how.section(along, long);
        const p = here.square;
        const half = if (closes) @as([2]f32, @splat(0)) else here.half;
        // How it widens along its way, which its faces lean by.
        const before = @max(along - 0.01 * long, 0);
        const after = @min(along + 0.01 * long, long);
        const thin = how.section(before, long).half;
        const wide = how.section(after, long).half;
        for (0..how.sides + 1) |k| {
            const a = Mesh.around(k, how.sides);
            const c = [2]f32{ @cos(a), @sin(a) };
            const at = [2]f32{ std.math.sign(c[0]) * std.math.pow(f32, @abs(c[0]), 2 / p), std.math.sign(c[1]) * std.math.pow(f32, @abs(c[1]), 2 / p) };
            var out: V = @splat(0);
            for ([2]V{ side, high }, c, at, here.half, thin, wide) |axis, turn, u, h, h0, h1| {
                const steep = std.math.pow(f32, @abs(u), p - 1) / @max(h, 1e-6);
                out += axis * splat(std.math.sign(turn) * steep) - way * splat(@abs(u) * steep * (h1 - h0) / (after - before));
            }
            const n = if (row == 0) -way else if (closes) way else unit(out);
            _ = try m.vertex(line[i] + side * splat(half[0] * at[0]) + high * splat(half[1] * at[1]), n, .{ (half[0] * at[0]) / how.tile[0], along / how.tile[1] });
        }
    }
    for (0..how.rows + 1) |y| for (0..how.sides) |x| {
        const a = first + @as(u32, @intCast(y * (how.sides + 1) + x));
        const b = a + how.sides + 1;
        if (y > 0) try m.triangle(material, .{ a, b + 1, a + 1 });
        if (y < how.rows) try m.triangle(material, .{ a, b, b + 1 });
    };
}

/// Fills `out` with places along a smooth curve through all of `points` (Catmull and Rom): for hoses, cables and levers.
pub fn curve(points: []const V, out: []V) void {
    for (out, 0..) |*o, k| {
        const s = @as(f32, @floatFromInt(k * (points.len - 1))) / @as(f32, @floatFromInt(out.len - 1));
        const i = @min(@as(usize, @intFromFloat(s)), points.len - 2);
        const t = s - @as(f32, @floatFromInt(i));
        const b = points[i];
        const c = points[i + 1];
        const a = if (i > 0) points[i - 1] else b + b - c;
        const d = if (i + 2 < points.len) points[i + 2] else c + c - b;
        o.* = b + splat(0.5 * t) * (c - a + splat(t) * (splat(2) * a - splat(5) * b + splat(4) * c - d + splat(t) * (splat(3) * (b - c) + d - a)));
    }
}

pub const Bolt = struct {
    radius: f32,
    high: f32,
    kind: enum { round, hex } = .round,
    sides: u32 = 16,
};

/// The head of a bolt or a rivet on `on`.
pub fn bolt(m: *Mesh, material: []const u8, on: Skin, at: [2]f32, b: Bolt) !void {
    const soft = if (b.kind == .round) 0.8 * @min(b.high, b.radius) else 0.2 * b.high;
    try turned(m, material, on.stand(at, 0), &.{ .{ .x = 0, .r = b.radius }, .{ .x = b.high, .r = b.radius, .round = soft }, .{ .x = b.high, .r = 0 } }, .{
        .sides = if (b.kind == .round) b.sides else 6,
        .flats = b.kind == .hex,
        .tile = .{ 0.1, 0.1 },
    });
}

/// `count` of them in a line, the first and the last at its ends.
pub fn bolts(m: *Mesh, material: []const u8, on: Skin, from: [2]f32, to: [2]f32, count: u32, b: Bolt) !void {
    for (0..count) |i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(@max(count, 2) - 1));
        try bolt(m, material, on, .{ std.math.lerp(from[0], to[0], t), std.math.lerp(from[1], to[1], t) }, b);
    }
}

test "what is turned or laid on it faces out, closed where it should be" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const place: Place = .along(.{ 1, 2, 3 }, .{ 0.3, 0.5, -0.2 }, .{ 0, 1, 0 });
    const outline = [_]Corner{ .{ .x = 0, .r = 0 }, .{ .x = 0, .r = 1, .round = 0.1 }, .{ .x = 2, .r = 1.5, .round = 0.2 }, .{ .x = 2.5, .r = 0 } };
    for ([_]Turned{ .{}, .{ .sides = 6, .flats = true }, .{ .cell = 0.05, .relief = struct {
        fn at(p: V) f32 {
            return 0.02 * @sin(9 * p[0]) * p[2];
        }
    }.at } }) |how| {
        var m: Mesh = .{ .gpa = arena.allocator() };
        try turned(&m, "a", place, &outline, how);
        try facesOut(m);
        try std.testing.expectApproxEqAbs(0, try openEdge(arena.allocator(), m), 1e-4);
    }
    const cone: Skin = .{ .round = .{ .place = place, .from = outline[1], .to = outline[2] } };
    for ([_]Skin{ .{ .flat = place }, cone }) |skin| {
        var m: Mesh = .{ .gpa = arena.allocator() };
        try plate(&m, "a", skin, .{ 0.9, 0.4 }, .{ .size = .{ 0.6, 0.3 }, .thick = 0.02, .corner = 0.05, .bevel = 0.004, .turn = 0.3 });
        try facesOut(m);
        // Open below: all round it, and nowhere else.
        try std.testing.expectApproxEqAbs(2 * (0.5 + 0.2) + std.math.tau * 0.05, try openEdge(arena.allocator(), m), 0.02);
        try bolts(&m, "b", skin, .{ 0.7, 0 }, .{ 1.1, 0 }, 3, .{ .radius = 0.01, .high = 0.01, .kind = .hex });
        try facesOut(m);
        const on = skin.at(.{ 0.9, 0.4 }, .{ 0, 0 }, 0.02);
        var near: f32 = 1;
        for (m.positions.items) |p| near = @min(near, space.length(@as(V, p) - on.p));
        try std.testing.expect(near < 0.06);
    }
}

fn facesOut(m: Mesh) !void {
    for (m.parts.items) |part| for (part.triangles.items) |t| {
        const a: V = m.positions.items[t[0]];
        const face = cross(@as(V, m.positions.items[t[1]]) - a, @as(V, m.positions.items[t[2]]) - a);
        if (space.length(face) < 1e-9) continue;
        for (t) |i| try std.testing.expect(space.dot(unit(face), m.normals.items[i]) > 0.2);
    };
}

/// Metres of edges that only one triangle has.
fn openEdge(gpa: std.mem.Allocator, m: Mesh) !f32 {
    const Key = [2][3]i32;
    var edges: std.AutoHashMapUnmanaged(Key, i32) = .empty;
    for (m.parts.items) |part| for (part.triangles.items) |t| for (0..3) |k| {
        var ends: Key = undefined;
        for (&ends, [2]u32{ t[k], t[(k + 1) % 3] }) |*e, i| for (e, m.positions.items[i]) |*c, v| {
            c.* = @intFromFloat(@round(v * 1e5));
        };
        const swap = std.mem.order(i32, &ends[0], &ends[1]) == .gt;
        const known = try edges.getOrPutValue(gpa, if (swap) .{ ends[1], ends[0] } else ends, 0);
        known.value_ptr.* += if (swap) -1 else 1;
    };
    var sum: f32 = 0;
    var all = edges.iterator();
    while (all.next()) |e| if (e.value_ptr.* != 0) {
        const a, const b = e.key_ptr.*;
        const d = V{ @floatFromInt(a[0] - b[0]), @floatFromInt(a[1] - b[1]), @floatFromInt(a[2] - b[2]) };
        sum += space.length(d) * 1e-5;
    };
    return sum;
}

test "a lever is closed, faces out, and runs through its points as wide as asked" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const points = [_]V{ .{ 0, 0, 0 }, .{ 0.05, 0, 0.02 }, .{ 0.12, 0.004, 0.025 }, .{ 0.17, 0, 0.015 } };
    for ([_]f32{ 0, 0.009 }) |ball| {
        var m: Mesh = .{ .gpa = arena.allocator() };
        try lever(&m, "a", &points, .{ 0, 1, 0 }, .{ .root = .{ 0.009, 0.005 }, .tip = .{ 0.006, 0.004 }, .ball = ball });
        try facesOut(m);
        try std.testing.expectApproxEqAbs(0, try openEdge(arena.allocator(), m), 1e-4);
        for (points) |p| {
            var near: f32 = 1;
            for (m.positions.items) |q| near = @min(near, space.length(@as(V, q) - p));
            try std.testing.expect(near < 0.012);
        }
        var high: f32 = 0;
        for (m.positions.items) |q| high = @max(high, @abs(q[1]));
        try std.testing.expect(high < @max(ball, 0.005) + 0.005);
    }
}
