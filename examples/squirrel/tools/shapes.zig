//! `shapes <output folder>`: makes every mesh of the wood and writes it as glTF. The stout wood has its bark's own relief.

const std = @import("std");
const material = @import("material");
const bark = @import("bark");
const humus = @import("humus");
const layout = @import("layout");
const hollow = @import("hollow");
const noise = hollow.noise;
const Mesh = material.Mesh;
const leaves = @import("leaves.zig");
const plants = @import("plants.zig");
const paws = @import("paws.zig");
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const smooth = layout.smooth;

/// Seen from both sides.
const sheets = leaves.ages ++ [_][]const u8{ "crown", "sprig", "fern", "sorrel", "grass", "fur" };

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
        return unit(t.gauss(1));
    }
    /// Any way at all, `spread` long or so.
    pub fn gauss(t: Tool, spread: f32) V {
        return V{ t.random.floatNorm(f32), t.random.floatNorm(f32), t.random.floatNorm(f32) } * splat(spread);
    }
    /// One of them, as often as its weight says.
    pub fn pick(t: Tool, weights: []const f32) usize {
        return t.random.weightedIndex(f32, weights);
    }
    pub fn numbered(t: Tool, comptime format: []const u8, i: usize) []const u8 {
        return std.fmt.allocPrint(t.gpa, format, .{i}) catch @panic("OOM");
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
    try trees(t);
    try leaves.fallen(t);
    try leaves.carpets(t);
    try plants.make(t);
    try paws.make(t);
}

/// An oak's own stem, as `trunk` draws it, for its crown to grow from.
const Oak = struct {
    girth: f32,

    pub fn at(_: Oak, y: f32) V {
        return layout.axis(y);
    }
    pub fn thick(o: Oak, y: f32) f32 {
        return o.girth * layout.radius(y, 0);
    }
};

fn trees(t: Tool) !void {
    for ([_][]const u8{ "neighbour", "oak_a", "oak_b", "oak_c" }, layout.girths, [_]leaves.Crown{
        .{ .from = 7.6, .top = layout.top, .boughs = 26, .bough = .{ 2.6, 4.6 }, .branches = 12, .ages = &.{ 0.38, 0.22, 0.28, 0.12 }, .clear = .{ layout.neighbour.x, 0, layout.neighbour.z } },
        .{ .from = 6.0, .top = layout.top, .boughs = 26, .bough = .{ 2.4, 4.4 }, .branches = 13, .ages = &.{ 0.5, 0.3, 0.15, 0.05 } },
        .{ .from = 7.0, .top = layout.top, .boughs = 28, .bough = .{ 2.6, 4.8 }, .branches = 13, .ages = &.{ 0.38, 0.22, 0.28, 0.12 } },
        .{ .from = 4.5, .top = layout.top, .boughs = 26, .bough = .{ 2.0, 3.6 }, .branches = 12, .ages = &.{ 0.36, 0.10, 0.34, 0.20 } },
    }, 0..) |name, girth, c, i| {
        var m = t.mesh();
        try trunk(t, &m, if (i == 0) 128 else 48, if (i == 0) 0.03 else 0.12, girth, false);
        try leaves.crown(t, &m, c, Oak{ .girth = girth });
        try t.write(m, name);
    }
    // What grows under them: hazels, leafy nearly to the ground, that close the view.
    for ([_][]const u8{ "sapling_a", "sapling_b" }, [_]f32{ 7.0, 4.2 }, [_]f32{ 0.055, 0.030 }, [_]leaves.Crown{
        .{ .from = 1.4, .top = 7.0, .boughs = 22, .bough = .{ 1.3, 2.3 }, .branches = 8, .branch = .{ 0.4, 0.9 }, .twigs = 5, .twig = .{ 0.15, 0.32 }, .leaves = 9, .leaf = 0.092, .rise = 0.05, .ages = &.{ 0.55, 0, 0.35, 0.10 } },
        .{ .from = 0.7, .top = 4.2, .boughs = 17, .bough = .{ 0.8, 1.5 }, .branches = 7, .branch = .{ 0.3, 0.6 }, .twigs = 4, .twig = .{ 0.12, 0.25 }, .leaves = 8, .leaf = 0.085, .rise = 0.05, .ages = &.{ 0.45, 0, 0.40, 0.15 } },
    }) |name, high, thick, c| {
        var m = t.mesh();
        try leaves.sapling(t, &m, high, thick, 0.035, c);
        try t.write(m, name);
    }
    // Branches and shoots for near the eye.
    for ([_][]const f32{ &.{ 0.55, 0.25, 0.17, 0.03 }, &.{ 0.40, 0.15, 0.33, 0.12 }, &.{ 0.62, 0.28, 0.10, 0 } }, 0..) |ages, i| {
        const k: f32 = @floatFromInt(i);
        var m = t.mesh();
        try leaves.sapling(t, &m, 1.9 + 0.35 * k, 0.017, 0.05, .{ .from = 0.22, .top = 1.9 + 0.35 * k, .boughs = 13 + 2 * i, .bough = .{ 0.45, 0.95 }, .branches = 5, .branch = .{ 0.18, 0.42 }, .twigs = 4, .twig = .{ 0.07, 0.16 }, .leaves = 7, .leaf = 0.108, .rise = 0.09, .ages = ages, .rows = 24, .near = true });
        try t.write(m, t.numbered("branch_{d}", i));
    }
    for (0..4) |i| {
        var m = t.mesh();
        try leaves.shoot(t, &m, @splat(0), .{ 1, 0, 0 }, 0.34 + 0.04 * @as(f32, @floatFromInt(i)), if (i < 3) &.{ 0.52, 0.18, 0.22, 0.08 } else &.{ 0.15, 0.10, 0.40, 0.35 });
        try t.write(m, t.numbered("shoot_{d}", i));
    }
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
    try leaves.crown(t, &m, .{ .from = 8.6, .top = layout.top, .boughs = 26, .bough = .{ 2.6, 4.8 }, .branches = 13, .ages = &.{ 0.38, 0.22, 0.28, 0.12 }, .clear = @as(V, @splat(0)) }, Oak{ .girth = 1 });
    try t.write(m, "home");
    // The lip the oak has grown round the hole, the door and the room.
    var room = t.mesh();
    const hole = layout.hole;
    comptime std.debug.assert(hollow.door == hole.size);
    const middle = layout.axis(hole.y);
    const skin = layout.radius(hole.y, 0);
    const sides = 384;
    const between = 20;
    const rows = (hollow.profile.len - 1) * between;
    const points = try t.gpa.alloc(V, (rows + 1) * (sides + 1));
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const at = @as(f32, @floatFromInt(j)) / between;
        const p = hollow.point(Mesh.around(i, sides), at);
        const z = p[2] / hole.narrow;
        // The trunk is round, so its skin is nearer the axis away from the door's middle.
        const back = if (at < 6) skin - @sqrt(skin * skin - z * z) else 0;
        var q = V{ middle[0] + skin - back, hole.y, middle[2] } + V{ p[0], p[1], z };
        // What is seen must be what is climbed; only its outer edge goes under the bark.
        const seen = smooth(0.5, 1.5, at);
        for (0..12) |_| q -= layout.normal(q) * splat(seen * layout.distance(q));
        // Worn round at the door; in the room fibres stand up the walls, and floor and ceiling crumble.
        const n = layout.normal(q);
        const lip = 0.0045 * noise(q, 38, 30) + 0.0024 * noise(q, 120, 90) + 0.0010 * noise(q, 300, 300);
        const wall = 0.0040 * noise(q, 32, 9) + 0.0055 * noise(q, 17, 13) + 0.0036 * noise(q, 90, 19) + 0.0020 * noise(q, 230, 40) - 0.0042 * smooth(0.25, 0.55, noise(q, 64, 12)) * smooth(-0.1, 0.4, noise(q, 14, 14));
        const crumb = 0.0050 * noise(q, 40, 40) + 0.0022 * noise(q, 120, 120) + 0.0009 * noise(q, 300, 300);
        points[j * (sides + 1) + i] = q + n * splat(seen * std.math.lerp(lip, std.math.lerp(wall, crumb, smooth(0.55, 0.9, @abs(n[1]))), smooth(5, 7, at)));
    };
    for (0..rows + 1) |j| for (0..sides + 1) |i| {
        const at = struct {
            fn at(ps: []const V, y: usize, x: usize) V {
                return ps[y * (sides + 1) + x];
            }
        }.at;
        const along = at(points, @min(j + 1, rows), i) - at(points, j -| 1, i);
        const round = at(points, j, (i + 1) % sides) - at(points, j, (i + sides - 1) % sides);
        _ = try room.vertex(points[j * (sides + 1) + i], if (j == rows) V{ 1, 0, 0 } else cross(along, round), .{ @as(f32, @floatFromInt(i)) / sides, 1 - @as(f32, @floatFromInt(j)) / rows });
    };
    for (0..rows) |j| for (0..sides) |i| {
        const a: u32 = @intCast(j * (sides + 1) + i);
        // Its edge is under the oak's bark.
        const name = if (j < between) "bark" else "hollow";
        try room.triangle(name, .{ a, a + sides + 2, a + 1 });
        try room.triangle(name, .{ a, a + sides + 1, a + sides + 2 });
    };
    try t.write(room, "room");
}

/// A stout limb with bark all round and moss on top, `points` along it.
fn limbs(t: Tool) !void {
    inline for (.{ .{ "limb", layout.limb, layout.limbRadius, layout.limb_start, layout.limb_end }, .{ "landing", layout.landing, layout.landingRadius, 0.0, layout.landing_length } }) |l| {
        var m = t.mesh();
        const step = 0.004;
        const sides = 160;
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
            // Its foot goes under the lip of the door.
            const r = l[2](s) - @as(f32, if (l[3] > 0) 0.012 * smooth(0.36, 0.29, s) else 0);
            const uv = [2]f32{ u, -s };
            try mossed(&m, p + n * splat(r), n, t.relief.at(uv[0], uv[1]) * @min(r / 0.12, 0.6), uv);
        };
        for (0..rows) |j| for (0..sides) |i| {
            try m.cell(cover(m, j * (sides + 1) + i), 0, sides, @intCast(i), @intCast(j));
        };
        // Its tip runs out into a twig.
        const at_tip = if (l[3] == 0) @as(f32, 0) else l[4];
        const out = unit(l[1](at_tip) - l[1](at_tip + @as(f32, if (l[3] == 0) 0.05 else -0.05)));
        try m.tube("bark", &.{ l[1](at_tip) - out * splat(0.02), l[1](at_tip), l[1](at_tip) + out * splat(0.10), l[1](at_tip) + out * splat(0.22) + V{ 0, 0.02, 0 } }, &.{ 0.8 * l[2](at_tip), 0.8 * l[2](at_tip), 0.0045, 0.002 }, 12, 4);
        try leaves.shoot(t, &m, l[1](at_tip) + out * splat(0.10), out, 0.30, &.{ 0.4, 0.2, 0.28, 0.12 });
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

/// The ground, finest where the squirrel runs, with the soil's own lumps there.
fn floor(t: Tool) !void {
    var m = t.mesh();
    const step = 0.003;
    const even = 400;
    const half = even + 214;
    const n = 2 * half;
    const lie = struct {
        /// Even steps for as far as the run goes either way, then each wider than the last, to the hills.
        fn at(i: usize) f32 {
            const s = @as(f32, @floatFromInt(i)) - half;
            const past = @max(@abs(s) - even, 0);
            return std.math.copysign(step * (@min(@abs(s), even) + (std.math.pow(f32, 1.035, past) - 1) * 1.035 / 0.035), s);
        }
    }.at;
    const middle = (layout.path_start + layout.acorn) * splat(0.5) + V{ 0.3, 0, -0.19 };
    const lumps: Relief = try .of(t.gpa, humus, 0.004);
    for (0..n + 1) |j| for (0..n + 1) |i| {
        const x = lie(i) + middle[0];
        const z = lie(j) + middle[2];
        const e = 0.02;
        const normal: V = .{ layout.ground(x - e, z) - layout.ground(x + e, z), 2 * e, layout.ground(x, z - e) - layout.ground(x, z + e) };
        const near = smooth(1.7, 1.25, @max(@abs(lie(i)), @abs(lie(j))));
        // Under the crumbs by the acorn it only just rises and falls.
        const dug = smooth(0.40, 0.28, @max(@abs(x - layout.acorn[0]), @abs(z - layout.acorn[2])));
        _ = try m.vertex(.{ x, layout.ground(x, z) + near * (1 - 0.8 * dug) * lumps.at(x, z) - 0.0015 * dug, z }, normal, .{ x, z });
    };
    for (0..n) |j| for (0..n) |i| {
        const a: u32 = @intCast(j * (n + 1) + i);
        const x = lie(i) - 0.4 * @sin(9 * lie(j));
        const name = if (std.math.hypot(x, lie(j)) < 5) "humus" else "litter";
        try m.triangle(name, .{ a, a + n + 1, a + n + 2 });
        try m.triangle(name, .{ a, a + n + 2, a + 1 });
    };
    try t.write(m, "floor");

    var fallen = t.mesh();
    const along = layout.log.to - layout.log.from;
    const rows = 420;
    const sides = 140;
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
