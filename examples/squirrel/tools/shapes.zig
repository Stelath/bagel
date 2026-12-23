//! `shapes <output folder>`: makes every mesh of the wood and writes it as glTF. The stout wood has its bark's own relief.

const std = @import("std");
const material = @import("material");
const bark = @import("bark");
const oak_leaf = @import("oak_leaf");
const layout = @import("layout");
const Mesh = @import("mesh.zig").Mesh;
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const smooth = layout.smooth;

/// Seen from both sides, with holes.
const sheets = [_][]const u8{ "leaves", "fallen", "spray", "fern" };

const Tool = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    random: std.Random,
    relief: Relief,

    fn mesh(t: Tool) Mesh {
        return .{ .gpa = t.gpa };
    }
    fn write(t: Tool, m: Mesh, name: []const u8) !void {
        try m.write(t.io, t.dir, name, &sheets);
    }
    /// -1 to 1.
    fn any(t: Tool) f32 {
        return 2 * t.random.float(f32) - 1;
    }
    fn between(t: Tool, a: f32, b: f32) f32 {
        return a + (b - a) * t.random.float(f32);
    }
    fn way(t: Tool) V {
        return unit(.{ t.random.floatNorm(f32), t.random.floatNorm(f32), t.random.floatNorm(f32) });
    }
};

/// The bark's height, less its mean, at image coordinates.
const Relief = struct {
    height: []const f32,
    mean: f32,
    const side = 1024;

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
    const m: material.Maker = .init(arena, Relief.side, bark.size);
    const height = try m.blur((try bark.make(m)).height, 0.008);
    var mean: f64 = 0;
    for (height) |h| mean += h / @as(f64, Relief.side * Relief.side);
    var seed: std.Random.DefaultPrng = .init(5);
    const t: Tool = .{ .gpa = arena, .io = init.io, .dir = dir, .random = seed.random(), .relief = .{ .height = height, .mean = @floatCast(mean) } };
    try home(t);
    try limbs(t);
    try floor(t);
    for ([_][]const u8{ "oak_a", "oak_b", "oak_c" }) |name| {
        var tree = t.mesh();
        try trunk(t, &tree, 48, 0.12, false);
        try crown(t, &tree, 7, 22);
        try t.write(tree, name);
    }
    try small(t);
}

/// The trunk of any oak, `sides` round and a row every `step` metres, with the hole's opening if it has one.
fn trunk(t: Tool, m: *Mesh, sides: u32, step: f32, open: bool) !void {
    const rows: u32 = @intFromFloat((layout.top + 0.3) / step);
    const first: u32 = @intCast(m.positions.items.len);
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const y = -0.3 + step * @as(f32, @floatFromInt(j));
        const u = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(sides));
        // Clockwise from above, for the image to read from outside.
        const turn = -std.math.tau * u;
        const n: V = .{ @cos(turn), 0, @sin(turn) };
        const uv = [2]f32{ 2 * u, -y / 2 };
        const r = layout.radius(y, turn);
        const slope = (layout.radius(y + 0.01, turn) - layout.radius(y - 0.01, turn)) / 0.02;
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
    try trunk(t, &m, 256, 0.0075, true);
    try crown(t, &m, 8.6, 18);
    try t.write(m, "home");
    // The lip the oak has grown round the hole, the door and the room, as turned round the x axis: metres out from the
    // trunk's skin, or for the room from its axis, and from the door's middle.
    var room = t.mesh();
    const hole = layout.hole;
    const middle = layout.axis(hole.y);
    const skin = layout.radius(hole.y, 0);
    const profile = [_][2]f32{ .{ skin - 0.012, 0.125 }, .{ skin + 0.008, 0.108 }, .{ skin + 0.020, 0.095 }, .{ skin + 0.020, 0.084 }, .{ skin + 0.008, 0.075 }, .{ skin - 0.02, hole.size }, .{ skin - 0.06, 0.073 }, .{ 0.17, 0.085 }, .{ 0.14, 0.12 }, .{ 0.10, 0.155 }, .{ 0.04, 0.185 }, .{ -0.03, 0.19 }, .{ -0.10, 0.165 }, .{ -0.16, 0.11 }, .{ -0.19, 0.05 }, .{ -0.20, 0.001 } };
    const sides = 96;
    const between = 6;
    const rows = (profile.len - 1) * between;
    const wobble = try (material.Maker.init(t.gpa, 256, .{ 1, 1 })).noise(.{ .size = .{ 0.12, 0.05 }, .seed = 3, .octaves = 5, .gain = 0.6 });
    const points = try t.gpa.alloc(V, (rows + 1) * (sides + 1));
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const at = @as(f32, @floatFromInt(j)) / between;
        const k = @min(@as(usize, @intFromFloat(at)), profile.len - 2);
        const f = at - @as(f32, @floatFromInt(k));
        // Catmull and Rom's curve through the profile.
        const a = profile[k -| 1];
        const b = profile[k];
        const c = profile[k + 1];
        const d = profile[@min(k + 2, profile.len - 1)];
        var p: [2]f32 = undefined;
        for (&p, a, b, c, d) |*o, w, x, y, z| o.* = 0.5 * (2 * x + f * (y - w) + f * f * (2 * w - 5 * x + 4 * y - z) + f * f * f * (3 * x - w - 3 * y + z));
        const turn = std.math.tau * @as(f32, @floatFromInt(i)) / sides;
        const rough = wobble[(j * 2) % 256 * 256 + (i % sides) * 256 / sides];
        const out = @max(p[1] + 0.0022 * rough, 0.0005);
        const y = out * @sin(turn);
        const z = out * @cos(turn);
        // The trunk is round, so its skin is nearer the axis away from the door's middle.
        const back = if (k < 6) skin - @sqrt(skin * skin - z * z) else 0;
        points[j * (sides + 1) + i] = V{ middle[0], hole.y, middle[2] } + V{ p[0] - back, y, z };
    };
    // What is seen must be what is climbed: standing out from it, the eye would pass through.
    for (points) |p| if (layout.distance(p) > 0.03) {
        std.log.err("the hollow is {d:.3} m from src/layout.zig's at {d:.3}", .{ layout.distance(p), p });
        return error.Astray;
    };
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const at = struct {
            fn at(ps: []const V, y: usize, x: usize) V {
                return ps[y * (sides + 1) + x];
            }
        }.at;
        const along = at(points, @min(j + 1, rows), i) - at(points, j -| 1, i);
        const round = at(points, j, (i + 1) % sides) - at(points, j, (i + sides - 1) % sides);
        _ = try room.vertex(points[j * (sides + 1) + i], if (j == rows) V{ 1, 0, 0 } else cross(round, along), .{ 2 * @as(f32, @floatFromInt(i)) / sides, @as(f32, @floatFromInt(j)) / rows * 1.5 });
    };
    for (0..rows) |j| for (0..sides) |i| {
        const a: u32 = @intCast(j * (sides + 1) + i);
        try room.triangle("rotwood", .{ a, a + sides + 2, a + 1 });
        try room.triangle("rotwood", .{ a, a + sides + 1, a + sides + 2 });
    };
    try t.write(room, "room");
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
            const n = side * splat(-@sin(std.math.tau * u)) - cross(side, way) * splat(@cos(std.math.tau * u));
            const r = l[2](s);
            const uv = [2]f32{ u, -s };
            // Moss fills the bark's furrows.
            const filled = smooth(0, 0.05, mossEdge(l[4], s) - @abs(u - 0.5));
            const deep = std.math.lerp(t.relief.at(uv[0], uv[1]) * @min(r / 0.12, 0.6), 0.002, filled);
            _ = try m.vertex(p + n * splat(r + deep), n, uv);
        };
        for (0..rows) |j| for (0..sides) |i| {
            const x = @as(f32, @floatFromInt(i)) / sides;
            const s = l[3] + step * @as(f32, @floatFromInt(j));
            try m.cell(if (@abs(x - 0.5) < mossEdge(l[4], s)) "moss" else "bark", 0, sides, @intCast(i), @intCast(j));
        };
        // Its tip runs out into a twig.
        const at_tip = if (l[3] == 0) @as(f32, 0) else l[4];
        const out = unit(l[1](at_tip) - l[1](at_tip + @as(f32, if (l[3] == 0) 0.05 else -0.05)));
        try twig(t, &m, l[1](at_tip), out, 0.35, l[2](at_tip));
        try t.write(m, l[0]);
    }
}

/// How far from its top, in turns, a limb is mossy: to a ragged edge, and not at its thin end.
fn mossEdge(end: f32, s: f32) f32 {
    const thick = if (end == layout.limb_end) end - s else s;
    return (0.17 + 0.05 * @sin(7 * s + 1) + 0.04 * @sin(23 * s) + 0.02 * @sin(71 * s)) * smooth(0.2, 1, thick);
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
        const q = side * splat(-@sin(std.math.tau * u)) - cross(side, way) * splat(@cos(std.math.tau * u));
        const uv = [2]f32{ u, -s * 1.2 };
        // Broken ends: the outline draws in raggedly over the last hand's breadth.
        const end = @min(s, 1 - s) * layout.length(along);
        const r = layout.log.r * smooth(-0.02, 0.05 + 0.02 * @sin(17 * u * std.math.tau), end);
        _ = try fallen.vertex(layout.log.from + along * splat(s) + q * splat(r + 0.7 * t.relief.at(uv[0], uv[1])), q, uv);
    };
    for (0..rows) |j| for (0..sides) |i| {
        const x = @as(f32, @floatFromInt(i)) / sides;
        const s = 2.3 * @as(f32, @floatFromInt(j)) / rows;
        try fallen.cell(if (@abs(x - 0.5) < 0.2 + 0.06 * @sin(6 * s) + 0.03 * @sin(31 * s + 20 * x)) "moss" else "bark", 0, sides, @intCast(i), @intCast(j));
    };
    try t.write(fallen, "log");
}

/// A branch from `at` along `way` that wanders and lifts towards the light, with those that grow from it.
fn branch(t: Tool, m: *Mesh, at: V, way0: V, long: f32, thick: f32, order: u32) !void {
    const n: usize = if (order == 0) 9 else 5;
    var points: [9]V = undefined;
    var radii: [9]f32 = undefined;
    var way = way0;
    var p = at;
    const step = long / @as(f32, @floatFromInt(n - 1));
    for (points[0..n], radii[0..n], 0..) |*q, *r, i| {
        const f = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n - 1));
        q.* = p;
        r.* = thick * (1 - 0.85 * f);
        way = unit(way + t.way() * splat(0.22) + V{ 0, 0.10, 0 });
        p += way * splat(step);
        if (order == 0 and i >= 2) for (0..1 + i % 2) |_| {
            const out = unit(way + unit(cross(way, t.way())) * splat(1.1) + V{ 0, 0.15, 0 });
            try branch(t, m, q.*, out, long * t.between(0.25, 0.42) * (1.2 - 0.6 * f), r.* * 0.5, 1);
        };
        if (order == 1 and i >= 1) for (0..1 + i % 2) |_| {
            const out = unit(way + t.way() * splat(0.9));
            const size = t.between(0.5, 0.8);
            try m.leaf("spray", q.*, out, unit(V{ 0, 1, 0 } + t.way() * splat(0.8)), .{ size, size }, 0.12, 0.1, .{ 0, 0, 1, 1 }, 2, 2);
        };
    }
    try m.tube("bark", points[0..n], radii[0..n], if (order == 0) 7 else 4, 1);
}

fn crown(t: Tool, m: *Mesh, from: f32, count: usize) !void {
    for (0..count) |i| {
        const f = (@as(f32, @floatFromInt(i)) + t.random.float(f32)) / @as(f32, @floatFromInt(count));
        const y = from + (layout.top - 0.3 - from) * f;
        const turn = 2.399963 * @as(f32, @floatFromInt(i)) + 0.4 * t.any();
        const out = unit(V{ @cos(turn), 0.25 + 0.9 * f * f, @sin(turn) });
        try branch(t, m, layout.axis(y), out, 4.6 - 2.6 * f + 0.6 * t.any(), 0.085 - 0.05 * f, 0);
    }
}

/// A cell of the leaves' image, two by two: green, yellowing, orange, brown.
fn leafCell(k: usize) [4]f32 {
    const x: f32 = @floatFromInt(k % 2);
    const y: f32 = @floatFromInt(k / 2);
    return .{ 0.5 * x, 0.5 * y, 0.5 * x + 0.5, 0.5 * y + 0.5 };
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
            try m.leaf("leaves", q.*, out, unit(V{ 0, 1, 0 } + t.way() * splat(0.55)), .{ size, size }, t.between(0.05, 0.3), t.between(0.02, 0.12), leafCell(if (t.random.float(f32) < 0.7) 0 else 1), 6, 4);
        }
    }
    try m.tube("bark", &points, &radii, 6, 4);
}

/// Turns the blades' normals mostly up, for a tuft takes the light that falls on it as a whole, and gives each a back,
/// which would otherwise face down.
fn upright(m: *Mesh) !void {
    for (m.normals.items) |*n| n.* = unit(@as(V, n.*) * splat(0.35) + V{ 0, 1, 0 });
    const list = &m.parts.items[0].triangles;
    for (try m.gpa.dupe([3]u32, list.items)) |t| try list.append(m.gpa, .{ t[0], t[2], t[1] });
}

/// Outlines for `Mesh.shaped`.
fn pointed(along: f32, _: f32) f32 {
    return 1 - along * along;
}
fn outline(along: f32, side: f32) f32 {
    // Out from the rib to the first gap, just inside the image's own edge.
    var out: f32 = 0;
    while (out < 1 and oak_leaf.at(along, side * (out + 0.02)).edge > 0) out += 0.01;
    return out;
}

fn small(t: Tool) !void {
    for ([_][]const u8{ "twig_a", "twig_b", "twig_c" }) |name| {
        var m = t.mesh();
        try twig(t, &m, @splat(0), .{ 0, 0, 1 }, 0.45, 0.005);
        try t.write(m, name);
    }
    // Fallen leaves, lying on y = 0, more curled as they dry.
    for ([_][]const u8{ "leaf_a", "leaf_b", "leaf_c", "leaf_d" }, 0..) |name, k| {
        var m = t.mesh();
        const curl = 0.05 + 0.07 * @as(f32, @floatFromInt(k));
        try m.shaped("fallen", .{ 0, 0.002, -0.05 }, .{ 0, 0.06, 1 }, .{ 0, 1, 0 }, .{ 0.1, 0.1 }, if (k % 2 == 0) curl else -curl, curl, leafCell(k), 40, 4, outline);
        try t.write(m, name);
    }
    for ([_][]const u8{ "tuft_a", "tuft_b" }) |name| {
        var m = t.mesh();
        // Moss: a cushion of short shoots, higher in its middle.
        for (0..90) |_| {
            const d = @sqrt(t.random.float(f32));
            const turn = std.math.tau * t.random.float(f32);
            const at: V = .{ 0.02 * d * @cos(turn), -0.001, 0.02 * d * @sin(turn) };
            const long = (0.0125 - 0.006 * d) * t.between(0.7, 1.3);
            try m.shaped("blades", at, unit(V{ d * @cos(turn), 1.3, d * @sin(turn) } + t.way() * splat(0.5)), t.way(), .{ 0.0024, long }, 0.25, 0, .{ 0, 0, 1, 1 }, 3, 1, pointed);
        }
        try upright(&m);
        try t.write(m, name);
    }
    {
        var m = t.mesh();
        for (0..9) |i| {
            const turn = std.math.tau * (@as(f32, @floatFromInt(i)) + 0.5 * t.any()) / 9;
            const long = t.between(0.32, 0.5);
            var p: V = @splat(0);
            var way = unit(V{ 0.55 * @cos(turn), 1, 0.55 * @sin(turn) });
            var points: [16]V = undefined;
            var radii: [16]f32 = undefined;
            for (&points, &radii, 0..) |*q, *r, j| {
                const f = @as(f32, @floatFromInt(j)) / 15;
                q.* = p;
                r.* = 0.002 * (1 - 0.8 * f);
                way = unit(way + V{ 0.05 * @cos(turn), -0.085, 0.05 * @sin(turn) });
                p += way * splat(long / 15);
                if (j < 3) continue;
                const across = unit(cross(way, .{ 0, 1, 0 }));
                const size = 0.105 * @sin(std.math.pi * std.math.pow(f32, 1 - 0.93 * (f - 0.12), 1.6)) + 0.008;
                for ([_]f32{ -1, 1 }) |s| try m.leaf("fern", q.*, unit(across * splat(s) + way * splat(0.35)), cross(across, way), .{ long / 15 * 1.35, size }, 0.12, 0.03, .{ 0, 0, 1, 1 }, 3, 2);
            }
            try m.tube("stalk", &points, &radii, 5, 1);
        }
        try t.write(m, "fern");
    }
    {
        // An acorn 26 mm long on its side's axis: nut, then cup over its thick end with a stalk.
        var m = t.mesh();
        var nut: [22][2]f32 = undefined;
        for (&nut, 0..) |*p, i| {
            const f = @as(f32, @floatFromInt(i)) / 21;
            const tip = 0.0011 * smooth(0.93, 0.98, f);
            p.* = .{ @max(0.0088 * std.math.pow(f32, @max(@sin(std.math.pi * std.math.pow(f32, f, 0.85)), 0), 0.55) * (1 - 0.2 * f), if (f > 0.93) 0.0009 * (1 - f) / 0.07 else 0.00001), 0.026 * f + tip };
        }
        try m.lathe("nut", &nut, 40, .{ 1, 1 });
        const cup = [_][2]f32{ .{ 0.0001, -0.0075 }, .{ 0.0012, -0.0072 }, .{ 0.0013, -0.0035 }, .{ 0.004, -0.0028 }, .{ 0.0078, -0.0006 }, .{ 0.0097, 0.0028 }, .{ 0.0102, 0.0065 }, .{ 0.0098, 0.0088 }, .{ 0.0086, 0.0084 } };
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
        try upright(&m);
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
        // And a ball for the dew.
        var ball = t.mesh();
        var half: [13][2]f32 = undefined;
        for (&half, 0..) |*q, i| {
            const a = std.math.pi * @as(f32, @floatFromInt(i)) / 12;
            q.* = .{ @max(@sin(a), 0.0001), -@cos(a) };
        }
        try ball.lathe("dew", &half, 24, .{ 1, 1 });
        try t.write(ball, "drop");
    }
}
