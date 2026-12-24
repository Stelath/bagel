//! `shapes <output folder>`: makes every mesh of the wood and writes it as glTF. The stout wood has its bark's own relief.

const std = @import("std");
const material = @import("material");
const bark = @import("bark");
const oak_leaf = @import("oak_leaf");
const fern_leaf = @import("fern_leaf");
const rotwood = @import("rotwood");
const layout = @import("layout");
const Mesh = material.Mesh;
const paws = @import("paws.zig");
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const smooth = layout.smooth;

/// Seen from both sides.
const sheets = [_][]const u8{ "spray", "fern", "blades", "sorrel", "fur" };

pub const Tool = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    random: std.Random,
    relief: Relief,

    pub fn mesh(t: Tool) Mesh {
        return .{ .gpa = t.gpa };
    }
    pub fn write(t: Tool, m: Mesh, name: []const u8) !void {
        try m.write(t.io, t.dir, name, &sheets);
    }
    /// -1 to 1.
    pub fn any(t: Tool) f32 {
        return 2 * t.random.float(f32) - 1;
    }
    pub fn between(t: Tool, a: f32, b: f32) f32 {
        return a + (b - a) * t.random.float(f32);
    }
    pub fn way(t: Tool) V {
        return unit(.{ t.random.floatNorm(f32), t.random.floatNorm(f32), t.random.floatNorm(f32) });
    }
};

/// A material's height, less its mean, at image coordinates.
const Relief = struct {
    height: []const f32,
    mean: f32,
    const side = 1024;

    /// `recipe`'s, without steps finer than `finest` metres.
    fn of(gpa: std.mem.Allocator, comptime recipe: type, finest: f32) !Relief {
        const m: material.Maker = .{ .gpa = gpa, .side = side, .size = recipe.size };
        const height = try m.blur((try recipe.make(m)).height, finest);
        var mean: f64 = 0;
        for (height) |h| mean += h / @as(f64, side * side);
        return .{ .height = height, .mean = @floatCast(mean) };
    }
    fn at(r: Relief, u: f32, v: f32) f32 {
        const x: usize = @intFromFloat(@mod(u, 1) * (side - 1));
        const y: usize = @intFromFloat(@mod(v, 1) * (side - 1));
        return r.height[y * side + x] - r.mean;
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer dir.close(init.io);
    var seed: std.Random.DefaultPrng = .init(5);
    const t: Tool = .{ .gpa = arena, .io = init.io, .dir = dir, .random = seed.random(), .relief = try .of(arena, bark, 0.008) };
    try home(t);
    try limbs(t);
    try floor(t);
    for ([_][]const u8{ "neighbour", "oak_a", "oak_b", "oak_c" }, layout.girths, [_]Crown{
        .{ .from = 7.6, .count = 20, .reach = 4.4, .clear = true },
        .{ .from = 5.6, .count = 25, .reach = 4.4 },
        .{ .from = 6.4, .count = 22, .reach = 3.6 },
        .{ .from = 4.6, .count = 24, .reach = 3.0 },
    }, 0..) |name, girth, c, i| {
        var tree = t.mesh();
        try trunk(t, &tree, if (i == 0) 128 else 48, if (i == 0) 0.03 else 0.12, girth, false);
        try crown(t, &tree, c, girth, if (i == 0) .{ layout.neighbour.x, 0, layout.neighbour.z } else @splat(0));
        try t.write(tree, name);
    }
    try saplings(t);
    try small(t);
    try paws.make(t);
}

/// The trunk of any oak, `girth` as stout as the home oak, `sides` round and a row every `step` metres, with the hole's opening if it has one.
fn trunk(t: Tool, m: *Mesh, sides: u32, step: f32, girth: f32, open: bool) !void {
    const rows: u32 = @intFromFloat((layout.top + 0.3) / step);
    const first: u32 = @intCast(m.positions.items.len);
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const y = -0.3 + step * @as(f32, @floatFromInt(j));
        const u = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(sides));
        // Clockwise from above, for the image to read from outside.
        const turn = -Mesh.around(i, sides);
        const n: V = .{ @cos(turn), 0, @sin(turn) };
        const uv = [2]f32{ 2 * u, -y / 2 };
        const r = girth * layout.radius(y, turn);
        const slope = girth * (layout.radius(y + 0.01, turn) - layout.radius(y - 0.01, turn)) / 0.02;
        const deep = if (step < 0.02) t.relief.at(uv[0], uv[1]) else 0;
        _ = try m.vertex(layout.axis(y) + n * splat(r + deep), n - V{ 0, slope, 0 }, uv);
    };
    for (0..rows) |j| for (0..sides) |i| {
        const p: V = m.positions.items[first + j * (sides + 1) + i];
        if (open and p[0] > 0 and std.math.hypot(p[1] - layout.hole.y, p[2] - layout.axis(layout.hole.y)[2]) < layout.hole.size + 0.022) continue;
        try m.cell("bark", first, sides, @intCast(i), @intCast(j));
    };
}

fn home(t: Tool) !void {
    var m = t.mesh();
    try trunk(t, &m, 256, 0.0075, 1, true);
    try crown(t, &m, .{ .from = 8.4, .count = 20, .reach = 4.6, .clear = true }, 1, @splat(0));
    try t.write(m, "home");
    // The lip the oak has grown round the hole, the door and the room, as turned round the x axis: metres out from the
    // trunk's skin, or for the room from its axis, and from the door's middle.
    var room = t.mesh();
    const hole = layout.hole;
    const middle = layout.axis(hole.y);
    const skin = layout.radius(hole.y, 0);
    const profile = [_][2]f32{ .{ skin - 0.012, 0.125 }, .{ skin + 0.008, 0.108 }, .{ skin + 0.020, 0.095 }, .{ skin + 0.020, 0.084 }, .{ skin + 0.008, 0.075 }, .{ skin - 0.02, hole.size }, .{ skin - 0.06, 0.073 }, .{ 0.17, 0.085 }, .{ 0.14, 0.12 }, .{ 0.10, 0.155 }, .{ 0.04, 0.185 }, .{ -0.03, 0.19 }, .{ -0.10, 0.165 }, .{ -0.16, 0.11 }, .{ -0.19, 0.05 }, .{ -0.20, 0.001 } };
    const sides = 384;
    const between = 20;
    const fibres: Relief = try .of(t.gpa, rotwood, 0.002);
    const rows = (profile.len - 1) * between;
    const wobble = try (material.Maker{ .gpa = t.gpa, .side = 256, .size = .{ 1, 1 } }).noise(.{ .size = .{ 0.12, 0.05 }, .seed = 3, .octaves = 5, .gain = 0.6 });
    const points = try t.gpa.alloc(V, (rows + 1) * (sides + 1));
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const at = @as(f32, @floatFromInt(j)) / between;
        const k: usize = @min(@as(usize, @intFromFloat(at)), profile.len - 2);
        const f = at - @as(f32, @floatFromInt(k));
        // Catmull and Rom's curve through the profile.
        const a = profile[k -| 1];
        const b = profile[k];
        const c = profile[k + 1];
        const d = profile[@min(k + 2, profile.len - 1)];
        var p: [2]f32 = undefined;
        for (&p, a, b, c, d) |*o, w, x, y, z| o.* = 0.5 * (2 * x + f * (y - w) + f * f * (2 * w - 5 * x + 4 * y - z) + f * f * f * (3 * x - w - 3 * y + z));
        const turn = Mesh.around(i, sides);
        const rough = wobble[@as(usize, @intFromFloat(at * 12)) % 256 * 256 + (i % sides) * 256 / sides];
        const out = @max(p[1], 0.0005);
        const y = out * @sin(turn);
        const z = out * @cos(turn);
        // The trunk is round, so its skin is nearer the axis away from the door's middle.
        const back = if (at < 6) skin - @sqrt(skin * skin - z * z) else 0;
        var q = V{ middle[0], hole.y, middle[2] } + V{ p[0] - back, y, z };
        // What is seen must be what is climbed; only its outer edge goes under the bark.
        const seen = smooth(0.5, 1.5, at);
        for (0..12) |_| q -= layout.normal(q) * splat(seen * layout.distance(q));
        // Worn smooth at the door, and its floor is covered. The furrows only go into the wood.
        const n = layout.normal(q);
        const uv = grain(q);
        const furrow = @min(1.4 * fibres.at(uv[0], uv[1]) - 0.004, 0.002) * smooth(3.5, 6, at) * smooth(0.8, 0.4, n[1]);
        points[j * (sides + 1) + i] = q + n * splat(seen * (0.0022 * rough + furrow));
    };
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const at = struct {
            fn at(ps: []const V, y: usize, x: usize) V {
                return ps[y * (sides + 1) + x];
            }
        }.at;
        const along = at(points, @min(j + 1, rows), i) - at(points, j -| 1, i);
        const round = at(points, j, (i + 1) % sides) - at(points, j, (i + sides - 1) % sides);
        _ = try room.vertex(points[j * (sides + 1) + i], if (j == rows) V{ 1, 0, 0 } else cross(round, along), grain(points[j * (sides + 1) + i]));
    };
    for (0..rows) |j| for (0..sides) |i| {
        const a: u32 = @intCast(j * (sides + 1) + i);
        // Moss has crept over the lip.
        const x = Mesh.around(i, sides);
        const name = if (@as(f32, @floatFromInt(j)) / between < 1.8 - 1.2 * @sin(x) + 0.5 * @sin(11 * x)) "moss" else "rotwood";
        try room.triangle(name, .{ a, a + sides + 2, a + 1 });
        try room.triangle(name, .{ a, a + sides + 1, a + sides + 2 });
    };
    try t.write(room, "room");
}

/// Where `p` in the hollow is on the image of its wood, whose fibres run up the trunk: three tiles round.
fn grain(p: V) [2]f32 {
    const from = p - layout.hole.room;
    return .{ 3 * std.math.atan2(from[2], from[0]) / std.math.tau, -p[1] / 0.4 };
}

/// A stout limb with bark all round and moss on top, `points` along it.
fn limbs(t: Tool) !void {
    inline for (.{ .{ "limb", layout.limb, layout.limbRadius, layout.limb_start, layout.limb_end }, .{ "landing", layout.landing, layout.landingRadius, 0.0, layout.landing_length } }) |l| {
        var m = t.mesh();
        const step = 0.006;
        const sides = 80;
        const rows: u32 = @intFromFloat((l[4] - l[3]) / step);
        for (0..rows + 1) |j| for (0..sides + 1) |i| {
            const s = l[3] + step * @as(f32, @floatFromInt(j));
            const u = @as(f32, @floatFromInt(i)) / sides;
            const p = l[1](s);
            const way = unit(l[1](s + 0.01) - l[1](s - 0.01));
            const side = unit(cross(way, .{ 0, 1, 0 }));
            // From below, so that the seam is out of sight.
            const turn = Mesh.around(i, sides);
            const n = side * splat(-@sin(turn)) - cross(side, way) * splat(@cos(turn));
            const r = l[2](s);
            const uv = [2]f32{ u, -s };
            try mossed(&m, p + n * splat(r), n, t.relief.at(uv[0], uv[1]) * @min(r / 0.12, 0.6), uv);
        };
        for (0..rows) |j| for (0..sides) |i| {
            try m.cell(cover(m, j * (sides + 1) + i), 0, sides, @intCast(i), @intCast(j));
        };
        // Its tip runs out into a twig.
        const at_tip = if (l[3] == 0) @as(f32, 0) else l[4];
        const out = unit(l[1](at_tip) - l[1](at_tip + @as(f32, if (l[3] == 0) 0.05 else -0.05)));
        try twig(t, &m, l[1](at_tip), out, 0.35, l[2](at_tip));
        try t.write(m, l[0]);
    }
}

/// A vertex of wood at `p`, `deep` by its bark or as high as its moss has grown.
fn mossed(m: *Mesh, p: V, n: V, deep: f32, uv: [2]f32) !void {
    const thick = layout.moss(p, n);
    _ = try m.vertex(p + n * splat(if (thick > 0) @max(deep, thick) else deep), n, uv);
}

fn cover(m: Mesh, vertex: usize) []const u8 {
    return if (layout.moss(m.positions.items[vertex], m.normals.items[vertex]) > 0.001) "moss" else "bark";
}

/// The ground, finest where the squirrel runs: x and z are cubes, so that the rows spread out from the middle.
fn floor(t: Tool) !void {
    var m = t.mesh();
    const half = 420;
    const reach = 160;
    const n = 2 * half;
    const lie = struct {
        fn at(i: usize) f32 {
            const s = (@as(f32, @floatFromInt(i)) - half) / half;
            return reach * (0.05 * s + 0.95 * s * s * s);
        }
    }.at;
    for (0..n + 1) |j| for (0..n + 1) |i| {
        const x = lie(i) + 1.5;
        const z = lie(j);
        const e = 0.02;
        const normal: V = .{ layout.ground(x - e, z) - layout.ground(x + e, z), 2 * e, layout.ground(x, z - e) - layout.ground(x, z + e) };
        _ = try m.vertex(.{ x, layout.ground(x, z), z }, normal, .{ x / 1.2, z / 1.2 });
    };
    for (0..n) |j| for (0..n) |i| {
        const a: u32 = @intCast(j * (n + 1) + i);
        try m.triangle("litter", .{ a, a + n + 1, a + n + 2 });
        try m.triangle("litter", .{ a, a + n + 2, a + 1 });
    };
    try t.write(m, "floor");

    var fallen = t.mesh();
    const along = layout.log.to - layout.log.from;
    const rows = 260;
    const sides = 120;
    const way = unit(along);
    const side = unit(cross(way, .{ 0, 1, 0 }));
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const s = @as(f32, @floatFromInt(j)) / rows;
        const u = @as(f32, @floatFromInt(i)) / sides;
        const turn = Mesh.around(i, sides);
        const q = side * splat(-@sin(turn)) - cross(side, way) * splat(@cos(turn));
        const uv = [2]f32{ u, -s * 1.2 };
        // Broken ends: the outline draws in raggedly over the last hand's breadth.
        const end = @min(s, 1 - s) * layout.length(along);
        const r = layout.log.r * smooth(-0.02, 0.05 + 0.02 * @sin(17 * turn), end);
        try mossed(&fallen, layout.log.from + along * splat(s) + q * splat(r), q, 0.7 * t.relief.at(uv[0], uv[1]), uv);
    };
    for (0..rows) |j| for (0..sides) |i| {
        try fallen.cell(cover(fallen, j * (sides + 1) + i), 0, sides, @intCast(i), @intCast(j));
    };
    try t.write(fallen, "log");
}

/// Boughs from `from` metres up to the top, `reach` metres long at the widest.
const Crown = struct {
    from: f32,
    count: usize,
    reach: f32,
    /// Leaves out what would keep the sun off the limbs and the acorn.
    clear: bool = false,
};

/// Something woody that wanders from `at` along `way` as it grows, bent `lift` a metre upwards.
const Shoot = struct { at: V, way: V, long: f32, thick: f32, lift: f32 = 0.25, wander: f32 = 0.2 };

fn grow(t: Tool, s: Shoot, points: []V, radii: []f32) void {
    var way = s.way;
    var p = s.at;
    const step = s.long / @as(f32, @floatFromInt(points.len - 1));
    for (points, radii, 0..) |*q, *r, i| {
        q.* = p;
        r.* = s.thick * (1 - 0.85 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(points.len - 1)));
        way = unit(way + t.way() * splat(s.wander) + V{ 0, s.lift * step, 0 });
        p += way * splat(step);
    }
}

/// A bough with branches, and sprays of leaves on those. `stands` is where its tree does, null where it may shade anything.
fn bough(t: Tool, m: *Mesh, s: Shoot, spray: f32, stands: ?V) !void {
    var points: [10]V = undefined;
    var radii: [10]f32 = undefined;
    grow(t, s, &points, &radii);
    var turn = std.math.tau * t.random.float(f32);
    for (points[2..], radii[2..], 2..) |p, r, i| {
        const f = @as(f32, @floatFromInt(i)) / 9;
        const way = unit(points[i] - points[i - 1]);
        for (0..2) |_| {
            turn += 2.4 + 0.4 * t.any();
            if (t.random.float(f32) < 0.25) continue;
            const side = unit(cross(way, .{ 0.31, 0.9, 0.2 }));
            const out = side * splat(@cos(turn)) + cross(way, side) * splat(@sin(turn));
            const lean = t.between(0.55, 1.05);
            var twig_points: [5]V = undefined;
            var twig_radii: [5]f32 = undefined;
            // Flattened, as boughs spread their leaves to the light.
            grow(t, .{ .at = p, .way = unit((way * splat(@cos(lean)) + out * splat(@sin(lean))) * V{ 1, 0.55, 1 } + V{ 0, 0.08, 0 }), .long = s.long * t.between(0.2, 0.36) * (1.15 - 0.5 * f), .thick = 0.55 * r + 0.0015 }, &twig_points, &twig_radii);
            var leafy = false;
            for (twig_points[2..], 2..) |q, j| for (0..j / 2) |_| {
                const size = spray * t.between(0.75, 1.25);
                const off = unit(twig_points[j] - twig_points[j - 1] + t.way() * splat(0.75));
                if (stands) |home_| {
                    const away = layout.shade(home_ + q + off * splat(0.5 * size));
                    if (away < 0.5 * size + 0.1 or away < 0.95 and t.random.float(f32) < 0.6) continue;
                }
                leafy = true;
                try m.leaf("spray", q, off, unit(V{ 0, 1, 0 } + t.way() * splat(0.7)), .{ size, size }, t.between(0.05, 0.22), 0.1, .{ 0, 0, 1, 1 }, 2, 2);
            };
            if (leafy) try m.tube("bark", &twig_points, &twig_radii, 4, 1);
        }
    }
    try m.tube("bark", &points, &radii, if (s.thick > 0.04) 9 else 5, 1);
}

fn crown(t: Tool, m: *Mesh, c: Crown, girth: f32, stands: V) !void {
    var turn: f32 = 0;
    for (0..c.count) |i| {
        const f = (@as(f32, @floatFromInt(i)) + t.random.float(f32)) / @as(f32, @floatFromInt(c.count));
        const y = c.from + (layout.top - 0.3 - c.from) * f;
        turn += 2.4 + 0.35 * t.any();
        // Out and up more steeply towards the top; the lowest droop.
        const out = unit(V{ @cos(turn), 0.12 + 1.0 * f * f + 0.15 * t.any(), @sin(turn) });
        try bough(t, m, .{ .at = layout.axis(y), .way = out, .long = c.reach * t.between(0.75, 1.1) * (1 - 0.62 * std.math.pow(f32, f, 1.6)), .thick = 0.42 * girth * layout.radius(y, 0), .lift = 0.10 }, 0.55, if (c.clear) stands else null);
    }
}

/// What grows under the oaks: young trees, leafy nearly to the ground, and bushes that close the view.
fn saplings(t: Tool) !void {
    for ([_][]const u8{ "sapling_a", "sapling_b", "bush" }, [_]f32{ 6.5, 3.8, 1.9 }, [_]f32{ 0.045, 0.024, 0.016 }, [_]usize{ 1, 1, 7 }, [_]usize{ 18, 13, 5 }) |name, high, thick, stems, count| {
        var m = t.mesh();
        for (0..stems) |k| {
            const lean = if (stems == 1) @as(f32, 0.06) else 0.6;
            const a = std.math.tau * (@as(f32, @floatFromInt(k)) + 0.4 * t.any()) / @as(f32, @floatFromInt(stems));
            var points: [14]V = undefined;
            var radii: [14]f32 = undefined;
            grow(t, .{ .at = .{ 0.1 * lean * @cos(a), -0.05, 0.1 * lean * @sin(a) }, .way = unit(.{ lean * @cos(a), 1, lean * @sin(a) }), .long = high * t.between(0.85, 1.1), .thick = thick, .wander = 0.07 }, &points, &radii);
            try m.tube("bark", &points, &radii, 8, 1);
            var turn = a;
            for (0..count) |i| {
                const f = 0.16 + 0.84 * (@as(f32, @floatFromInt(i)) + t.random.float(f32)) / @as(f32, @floatFromInt(count));
                turn += 2.4;
                const at: usize = @intFromFloat(@min(13 * f, 12));
                try bough(t, &m, .{ .at = points[at], .way = unit(.{ @cos(turn), 0.25 + 0.5 * f, @sin(turn) }), .long = high * 0.24 * (1.25 - 0.75 * f), .thick = 0.45 * radii[at] + 0.002, .lift = 0.1 }, 0.30, null);
            }
        }
        try t.write(m, name);
    }
}

/// An oak leaf `long` metres, `colour` 0 to 3 along the leaves' image: green, yellowing, orange, brown; its underside is the
/// image's lower half.
fn oakLeaf(m: *Mesh, at: V, way: V, face: V, long: f32, droop: f32, fold: f32, colour: usize, rows: u32, columns: u32) !void {
    const first: u32 = @intCast(m.positions.items.len);
    const left = 0.25 * @as(f32, @floatFromInt(colour));
    try m.shaped("leaves", at, way, face, .{ long, long }, droop, fold, .{ left, 0, left + 0.25, 0.5 }, rows, columns, oakOutline);
    const under: u32 = @intCast(m.positions.items.len);
    for (first..under) |i| {
        const n: V = m.normals.items[i];
        const uv = m.uvs.items[i];
        _ = try m.vertex(@as(V, m.positions.items[i]) - n * splat(0.0002), -n, .{ uv[0], uv[1] + 0.5 });
    }
    for (0..rows) |y| for (0..columns) |x| {
        const a: u32 = @intCast(under + y * (columns + 1) + x);
        try m.triangle("leaves", .{ a, a + columns + 2, a + 1 });
        try m.triangle("leaves", .{ a, a + columns + 1, a + columns + 2 });
    };
}

/// A shoot with leaves of its own shape, for near the eye.
fn twig(t: Tool, m: *Mesh, at: V, way0: V, long: f32, thick: f32) !void {
    var points: [8]V = undefined;
    var radii: [8]f32 = undefined;
    var way = way0;
    var p = at;
    for (&points, &radii, 0..) |*q, *r, i| {
        q.* = p;
        r.* = @max(thick * (1 - 0.13 * @as(f32, @floatFromInt(i))), 0.0012);
        way = unit(way + t.way() * splat(0.12) + V{ 0, 0.04, 0 });
        p += way * splat(long / 7);
        // Oak leaves crowd towards the tip.
        const count: usize = if (i < 2) 0 else if (i < 6) 2 else 4;
        for (0..count) |_| {
            const out = unit(way * splat(0.7) + unit(cross(way, t.way())));
            const size = t.between(0.075, 0.12);
            try oakLeaf(m, q.*, out, unit(V{ 0, 1, 0 } + t.way() * splat(0.55)), size, t.between(0.05, 0.35), t.between(-0.05, 0.16), if (t.random.float(f32) < 0.75) 0 else 1, 30, 4);
        }
    }
    try m.tube("bark", &points, &radii, 6, 4);
}

/// Outlines for `Mesh.shaped`.
fn pointed(along: f32, _: f32) f32 {
    return 1 - along * along;
}
fn oakOutline(along: f32, side: f32) f32 {
    // Out from the rib to the first gap, just inside the image's own edge.
    var out: f32 = 0;
    while (out < 1 and oak_leaf.at(along, side * (out + 0.02)).edge > 0) out += 0.01;
    return out;
}

fn fernOutline(along: f32, side: f32) f32 {
    return @max(fern_leaf.edge(along, side), 0.02);
}
/// Notched at its tip.
fn heart(along: f32, side: f32) f32 {
    _ = side;
    return @sqrt(@max(1 - std.math.pow(f32, (along - 0.62) / 0.62, 2), 0)) * smooth(1.02, 0.93, along) + 0.03;
}

/// A ball of radii `size`, dented by up to `dent` of them in a pattern that `phase` picks.
pub fn ball(m: *Mesh, name: []const u8, at: V, size: V, phase: V, dent: f32) !void {
    const first: u32 = @intCast(m.positions.items.len);
    const sides = 8;
    for (0..6) |j| for (0..sides + 1) |i| {
        const up = std.math.pi * (@as(f32, @floatFromInt(j)) / 5 - 0.5);
        const a = -Mesh.around(i, sides);
        const n: V = .{ @cos(up) * @cos(a), @sin(up), @cos(up) * @sin(a) };
        const out = 1 + dent * (@sin(4 * n[0] + phase[0]) + @sin(6 * n[1] + phase[1]) + @sin(6 * n[2] + phase[2]));
        _ = try m.vertex(at + n * size * splat(out), n / size, .{ 20 * at[0] + 0.02 * @as(f32, @floatFromInt(i)), 20 * at[2] + 0.02 * @as(f32, @floatFromInt(j)) });
    };
    for (0..5) |j| for (0..sides) |i| try m.cell(name, first, sides, @intCast(i), @intCast(j));
}

fn small(t: Tool) !void {
    for ([_][]const u8{ "twig_a", "twig_b", "twig_c" }) |name| {
        var m = t.mesh();
        try twig(t, &m, @splat(0), .{ 0, 0, 1 }, 0.45, 0.005);
        try t.write(m, name);
    }
    // Fallen leaves lying on y = 0: some flat still, most curled as they dried.
    for ([_][]const u8{ "leaf_a", "leaf_b", "leaf_c", "leaf_d", "leaf_e", "leaf_f" }, [_]usize{ 0, 1, 2, 3, 2, 3 }, [_][2]f32{ .{ 0.08, 0.05 }, .{ -0.16, 0.12 }, .{ 0.22, 0.16 }, .{ -0.20, 0.20 }, .{ 0.42, 0.34 }, .{ -0.38, 0.42 } }) |name, colour, bend| {
        var m = t.mesh();
        try oakLeaf(&m, .{ 0, if (bend[0] > 0) 0.05 * bend[0] else 0.002, -0.05 }, .{ 0, 0.06 + 0.5 * bend[0], 1 }, .{ 0, 1, 0 }, 0.1, bend[0], bend[1], colour, 34, 6);
        try t.write(m, name);
    }
    for ([_][]const u8{ "tuft_a", "tuft_b" }, [_]f32{ 0.009, 0.015 }) |name, high| {
        var m = t.mesh();
        // Moss: shoots like small firs, their leaflets in a spiral, that lean out from the cushion's middle.
        for (0..72) |_| {
            const d = @sqrt(t.random.float(f32));
            const turn = std.math.tau * t.random.float(f32);
            const root: V = .{ 0.02 * d * @cos(turn), -0.002, 0.02 * d * @sin(turn) };
            const way = unit(V{ 0.7 * d * @cos(turn), 1.2, 0.7 * d * @sin(turn) } + t.way() * splat(0.35));
            const long = high * (1.1 - 0.4 * d) * t.between(0.5, 1.4);
            const side = unit(cross(way, .{ 0.3, 0.1, 0.9 }));
            for (0..20) |k| {
                const f = (@as(f32, @floatFromInt(k)) + 0.5) / 20;
                const a = 2.4 * @as(f32, @floatFromInt(k)) + turn;
                const out = side * splat(@cos(a)) + cross(way, side) * splat(@sin(a));
                const leaflet = 0.0030 * (1 - 0.5 * f) * t.between(0.8, 1.2);
                try m.shaped("blades", root + way * splat(long * f), unit(out + way * splat(0.55 + 1.2 * f)), way, .{ 0.38 * leaflet, leaflet }, -0.15, 0, .{ 0, 0.75 * (1 - f), 1, 0.75 * (1 - f) + 0.25 }, 2, 1, pointed);
            }
        }
        try t.write(m, name);
    }
    for ([_][]const u8{ "fern_a", "fern_b" }, [_]f32{ 0.9, 0.45 }) |name, spread| {
        var m = t.mesh();
        for (0..9) |i| {
            const turn = std.math.tau * (@as(f32, @floatFromInt(i)) + 0.5 * t.any()) / 9;
            const long = t.between(0.34, 0.52);
            var p: V = .{ 0.012 * @cos(turn), 0, 0.012 * @sin(turn) };
            var way = unit(V{ spread * @cos(turn), 1, spread * @sin(turn) });
            const rows = 26;
            var points: [rows]V = undefined;
            var radii: [rows]f32 = undefined;
            const bend = t.between(0.6, 1.3);
            for (&points, &radii, 0..) |*q, *r, j| {
                const f = @as(f32, @floatFromInt(j)) / (rows - 1);
                q.* = p;
                r.* = 0.0016 * (1 - 0.8 * f) + 0.0002;
                way = unit(way + V{ 0.05 * @cos(turn), -0.075 * bend, 0.05 * @sin(turn) } * splat(15.0 / @as(f32, rows)));
                p += way * splat(long / (rows - 1));
                if (f < 0.16) continue;
                const across = unit(cross(way, .{ 0, 1, 0 }));
                const size = 0.095 * std.math.pow(f32, @sin(std.math.pi * std.math.pow(f32, 1 - 0.97 * (f - 0.13), 1.5)), 0.8) + 0.004;
                for ([_]f32{ -1, 1 }) |s| try m.shaped("fern", q.*, unit(across * splat(s) + way * splat(0.30) + t.way() * splat(0.06)), cross(across, way), .{ 0.026, size }, t.between(0.08, 0.25), 0.05, .{ 0, 0, 1, 1 }, @intFromFloat(@max(size * 460, 6)), 2, fernOutline);
            }
            try m.tube("stalk", &points, &radii, 5, 1);
        }
        try t.write(m, name);
    }
    {
        // Wood sorrel: three folded hearts at the top of each stalk.
        var m = t.mesh();
        for (0..9) |_| {
            const at: V = .{ 0.055 * t.any(), -0.003, 0.055 * t.any() };
            var points: [6]V = undefined;
            var radii: [6]f32 = @splat(0.0006);
            grow(t, .{ .at = at, .way = unit(V{ 0, 1, 0 } + t.way() * splat(0.25)), .long = t.between(0.035, 0.075), .thick = 0.0009, .wander = 0.1 }, &points, &radii);
            try m.tube("stalk", &points, &radii, 5, 1);
            const turn = std.math.tau * t.random.float(f32);
            for (0..3) |k| {
                const a = turn + std.math.tau * @as(f32, @floatFromInt(k)) / 3;
                const size = t.between(0.013, 0.019);
                try m.shaped("sorrel", points[5], .{ @cos(a), -0.12, @sin(a) }, .{ 0, 1, 0 }, .{ 1.25 * size, size }, 0.25, 0.22, .{ 0, 0, 1, 1 }, 14, 6, heart);
            }
        }
        try t.write(m, "sorrel");
    }
    for ([_][]const u8{ "crumb_a", "crumb_b", "crumb_c" }, [_][]const u8{ "soil", "soil", "rotwood" }) |name, of| {
        // Crumbs of soil or of rotten wood, a handful of them 2 to 7 mm across.
        var m = t.mesh();
        for (0..40) |_| {
            const r = 0.001 + 0.0028 * std.math.pow(f32, t.random.float(f32), 2.5);
            try ball(&m, of, .{ 0.05 * t.any(), 0.4 * r, 0.05 * t.any() }, splat(r), t.way() * splat(3), 0.16);
        }
        try t.write(m, name);
    }
    {
        // An acorn 26 mm long on its side's axis: nut, then cup over its thick end with a stalk.
        var m = t.mesh();
        var nut: [22][2]f32 = undefined;
        for (&nut, 0..) |*p, i| {
            const f = @as(f32, @floatFromInt(i)) / 21;
            const tip = 0.0011 * smooth(0.93, 0.98, f);
            p.* = .{ @max(0.0098 * std.math.pow(f32, @max(@sin(std.math.pi * std.math.pow(f32, f, 0.85)), 0), 0.55) * (1 - 0.2 * f), if (f > 0.93) 0.0009 * (1 - f) / 0.07 else 0.00001), 0.026 * f + tip };
        }
        try m.lathe("nut", &nut, 40, .{ 1, 1 });
        const cup = [_][2]f32{ .{ 0.0001, -0.0140 }, .{ 0.0014, -0.0137 }, .{ 0.0011, -0.0045 }, .{ 0.0048, -0.0030 }, .{ 0.0090, -0.0010 }, .{ 0.0113, 0.0028 }, .{ 0.0120, 0.0070 }, .{ 0.0114, 0.0100 }, .{ 0.0096, 0.0096 } };
        try m.lathe("cup", &cup, 40, .{ 2, 1 });
        try t.write(m, "acorn");
    }
    {
        var m = t.mesh();
        const stem = [_][2]f32{ .{ 0.0065, -0.01 }, .{ 0.006, 0.004 }, .{ 0.0048, 0.015 }, .{ 0.0045, 0.03 }, .{ 0.0048, 0.041 } };
        try m.lathe("stem", &stem, 24, .{ 1, 1 });
        const cap = [_][2]f32{ .{ 0.0045, 0.040 }, .{ 0.012, 0.0385 }, .{ 0.021, 0.0365 }, .{ 0.0252, 0.0355 }, .{ 0.0262, 0.0372 }, .{ 0.0245, 0.0415 }, .{ 0.0205, 0.0465 }, .{ 0.0145, 0.0505 }, .{ 0.0075, 0.0528 }, .{ 0.0001, 0.0535 } };
        try m.lathe("cap", &cap, 48, .{ 2, 1 });
        try t.write(m, "mushroom");
    }
    {
        var m = t.mesh();
        for (0..34) |_| {
            const turn = std.math.tau * t.random.float(f32);
            const at: V = .{ 0.03 * t.any(), 0, 0.03 * t.any() };
            try m.shaped("blades", at, unit(V{ 0.45 * @cos(turn), 1, 0.45 * @sin(turn) }), .{ @cos(turn), 0.3, @sin(turn) }, .{ 0.0042, t.between(0.10, 0.24) }, t.between(0.15, 0.6), 0, .{ 0, 0, 1, 1 }, 7, 1, pointed);
        }
        try t.write(m, "grass");
    }
    {
        // A dead twig for the floor.
        var m = t.mesh();
        var points: [9]V = undefined;
        var radii: [9]f32 = undefined;
        var p: V = .{ -0.14, 0.004, 0 };
        var way: V = .{ 1, 0, 0 };
        for (&points, &radii, 0..) |*q, *r, i| {
            q.* = p;
            r.* = 0.0045 - 0.0003 * @as(f32, @floatFromInt(i));
            way = unit(way + t.way() * V{ 0.3, 0.12, 0.4 });
            p += way * splat(0.034);
        }
        try m.tube("bark", &points, &radii, 9, 3);
        var fork: [3]V = .{ points[4], points[4] + V{ 0.03, 0.006, 0.03 }, points[4] + V{ 0.07, 0.004, 0.05 } };
        try m.tube("bark", &fork, &.{ 0.003, 0.0024, 0.0014 }, 6, 3);
        try t.write(m, "stick");
    }
}
