//! Fills the points of a light file (src/render/light.zig) with what `trace` finds there.

const std = @import("std");
const light = @import("light");
const baked = @import("baked");
const trace = @import("trace.zig");
const V = light.V;
const splat = trace.splat;
const dot = @import("math").dot;

pub const Options = struct {
    /// The box the game is played in, and metres between points there.
    centre: V,
    half: V,
    detail: f32,
    /// Rays a point sends at most, and at least; and the share of its light it may be off by, one standard error, to stop.
    rays: u32 = 256,
    least: u32 = 64,
    noise: f32 = 0.02,
    quiet: bool = false,
};

/// Rays between two looks at how noisy a point still is.
const batch = 32;

pub fn bake(gpa: std.mem.Allocator, io: std.Io, scene: light.Scene, meshes: []const baked.Mesh, o: Options) !light.Light {
    const inner: trace.Box = .{ .lo = o.centre - o.half, .hi = o.centre + o.half };
    // A tenth of a cell off is not seen in points that far apart.
    const world: trace.World = try .init(gpa, io, scene, meshes, inner, 0.1 * o.detail);
    if (!o.quiet) std.debug.print("light: {d} instances, {d} triangles\n", .{ world.placed.len, world.triangles });

    // The levels.
    var levels: std.ArrayList(light.Level) = .empty;
    var cells: std.ArrayList(u32) = .empty;
    for (0..light.max_levels) |i| {
        const wide = splat(std.math.ldexp(@as(f32, 1), @intCast(i)));
        const spacing = o.detail * if (i == 0) 1 else 2 * wide[0];
        var level: light.Level = .{ .origin = undefined, .spacing = spacing, .dims = undefined, .first = @intCast(cells.items.len) };
        const cell = level.cell();
        const half: [3]f32 = o.half * wide;
        const centre: [3]f32 = o.centre;
        for (&level.dims, &level.origin, half, centre) |*n, *from, h, c| {
            n.* = @intFromFloat(@max(1, @ceil(2 * h / cell)));
            from.* = c - 0.5 * cell * @as(f32, @floatFromInt(n.*));
            if (n.* > 1024) return error.TooFine;
        }
        try cells.appendNTimes(gpa, 0, @as(usize, level.dims[0]) * level.dims[1] * level.dims[2]);
        try levels.append(gpa, level);
        // Nothing is farther out.
        const end = @as(V, level.origin) + sizeOf(level);
        if (@reduce(.And, @as(V, level.origin) <= world.box.lo) and @reduce(.And, end >= world.box.hi)) break;
    }

    // The cells that surfaces pass through, or stand so near to that they ask for them.
    var next: std.atomic.Value(usize) = .init(0);
    try trace.each(gpa, io, struct {
        fn run(w: *const trace.World, all: []const light.Level, to: []u32, n: *std.atomic.Value(usize)) void {
            while (true) {
                const i = n.fetchAdd(1, .monotonic);
                if (i >= w.placed.len) return;
                w.triangles3(i, &Marker{ .levels = all, .cells = to });
            }
        }
    }.run, .{ &world, levels.items, cells.items, &next });
    // Inside the level before all that has not got finer ones; outside it only those with surfaces.
    for (levels.items[1..], levels.items[0 .. levels.items.len - 1], 2..) |l, finer, count| {
        const last = count == levels.items.len;
        const inside: trace.Box = .{ .lo = @as(V, finer.origin) + splat(finer.cell()), .hi = @as(V, finer.origin) + sizeOf(finer) - splat(finer.cell()) };
        for (0..l.dims[2]) |z| for (0..l.dims[1]) |y| for (0..l.dims[0]) |x| {
            const lo = @as(V, l.origin) + V{ @floatFromInt(x), @floatFromInt(y), @floatFromInt(z) } * splat(l.cell());
            const hi = lo + splat(l.cell());
            const to = &cells.items[l.first + (z * l.dims[1] + y) * l.dims[0] + x];
            const touches = @reduce(.And, hi > inside.lo) and @reduce(.And, lo < inside.hi);
            const within = @reduce(.And, lo >= inside.lo) and @reduce(.And, hi <= inside.hi);
            if (last or (touches and missing(finer, cells.items, lo, hi))) to.* = 1 else if (within) to.* = 0;
        };
    }

    // The bricks, and the points they share.
    var points: std.AutoArrayHashMapUnmanaged([4]u32, void) = .empty;
    var bricks: std.ArrayList(u32) = .empty;
    for (levels.items, 0..) |l, i| {
        const before = bricks.items.len / light.brick_points;
        for (0..l.dims[2]) |z| for (0..l.dims[1]) |y| for (0..l.dims[0]) |x| {
            const to = &cells.items[l.first + (z * l.dims[1] + y) * l.dims[0] + x];
            if (to.* == 0) continue;
            to.* = @intCast(bricks.items.len / light.brick_points + 1);
            for (0..light.side) |c| for (0..light.side) |b| for (0..light.side) |a| {
                const got = try points.getOrPut(gpa, .{ @intCast(i), @intCast(x * 4 + a), @intCast(y * 4 + b), @intCast(z * 4 + c) });
                try bricks.append(gpa, @intCast(got.index));
            };
        };
        if (!o.quiet) std.debug.print("light: level {d}, {d:.2} m apart, {d} of {d} cells\n", .{ i, l.spacing, bricks.items.len / light.brick_points - before, l.dims[0] * l.dims[1] * l.dims[2] });
    }

    const found = try gpa.alloc(light.Point, points.count());
    defer gpa.free(found);
    const out = try gpa.alloc(light.Point, bricks.items.len);
    const made: light.Light = .{ .lit = scene.lit, .levels = levels.items, .cells = cells.items, .points = out };
    // The first round follows few paths to their ends. The second takes what a ray meets as lit by the first, whose noise
    // evens out over the many things a point sees, where what is lit by a small patch of sun would else need thousands.
    for (0..2) |round| {
        next = .init(0);
        var rays: std.atomic.Value(u64) = .init(0);
        try trace.each(gpa, io, struct {
            fn run(w: *const trace.World, all: []const light.Level, keys: []const [4]u32, to: []light.Point, n: *std.atomic.Value(usize), sent: *std.atomic.Value(u64), x: *const Options, known: ?*const light.Light) void {
                const some = 64;
                while (true) {
                    const from = n.fetchAdd(some, .monotonic);
                    if (from >= keys.len) return;
                    for (keys[from..@min(from + some, keys.len)], to[from..@min(from + some, keys.len)]) |k, *p| {
                        const l = all[k[0]];
                        const at = @as(V, l.origin) + V{ @floatFromInt(k[1]), @floatFromInt(k[2]), @floatFromInt(k[3]) } * splat(l.spacing);
                        p.* = pointAt(w, at, @as(u64, k[0]) << 60 ^ @as(u64, k[1]) << 40 ^ @as(u64, k[2]) << 20 ^ k[3], x, sent, known);
                    }
                }
            }
        }.run, .{ &world, levels.items, points.keys(), found, &next, &rays, &o, if (round == 0) null else &made });
        if (!o.quiet) std.debug.print("light: {d} points, {d} rays each\n", .{ points.count(), rays.load(.monotonic) / @max(points.count(), 1) });
        for (out, bricks.items) |*p, i| p.* = found[i];
    }
    return made;
}

fn sizeOf(l: light.Level) V {
    return V{ @floatFromInt(l.dims[0]), @floatFromInt(l.dims[1]), @floatFromInt(l.dims[2]) } * splat(l.cell());
}

/// Whether `l` has a cell without a brick between `lo` and `hi`.
fn missing(l: light.Level, cells: []const u32, lo: V, hi: V) bool {
    const from, const to = l.range(lo + splat(1e-4), hi - splat(1e-4)) orelse return true;
    for (from[2]..to[2] + 1) |z| for (from[1]..to[1] + 1) |y| for (from[0]..to[0] + 1) |x| {
        if (cells[l.first + (z * l.dims[1] + y) * l.dims[0] + x] == 0) return true;
    };
    return false;
}

const Marker = struct {
    levels: []const light.Level,
    cells: []u32,

    pub fn triangle(m: *const Marker, a: V, b: V, c: V) void {
        const lo = @min(a, @min(b, c));
        const hi = @max(a, @max(b, c));
        for (m.levels) |l| {
            const off = splat(@min(light.lift * l.spacing, light.most_lift) + 1e-3);
            const from, const to = l.range(lo - off, hi + off) orelse continue;
            for (from[2]..to[2] + 1) |z| for (from[1]..to[1] + 1) |y| for (from[0]..to[0] + 1) |x|
                @atomicStore(u32, &m.cells[l.first + (z * l.dims[1] + y) * l.dims[0] + x], 1, .monotonic);
        }
    }
};

/// The ways a point looks, spread evenly however many; each point's are shifted by its own `by`, so that its noise and its
/// neighbours' go into each other.
fn wayOf(i: u32, by: [2]f32) V {
    // Roberts 2018, "The Unreasonable Effectiveness of Quasirandom Sequences".
    const x: f64 = @floatFromInt(i);
    const a: f32 = @floatCast(@mod(by[0] + x * 0.7548776662466927, 1));
    const b: f32 = @floatCast(@mod(by[1] + x * 0.5698402909980532, 1));
    const z = 1 - 2 * a;
    const r = @sqrt(@max(0, 1 - z * z));
    return .{ r * @cos(std.math.tau * b), z, r * @sin(std.math.tau * b) };
}

fn pointAt(w: *const trace.World, at: V, seed: u64, o: *const Options, sent: *std.atomic.Value(u64), known: ?*const light.Light) light.Point {
    var random: trace.Random = .init(seed);
    const by = [2]f32{ trace.number(&random), trace.number(&random) };
    var faces: [6]V = @splat(@splat(0));
    var inside: u32 = 0;
    var n: u32 = 0;
    var of_means: [2]f32 = .{ 0, 0 };
    while (n < if (known == null) o.least else o.rays) {
        var some: V = @splat(0);
        for (0..batch) |_| {
            const d = wayOf(n, by);
            const s = w.seen(at, d, &random, known);
            inside += @intFromBool(s.inside);
            some += s.light;
            inline for (0..3) |k| faces[2 * k + @intFromBool(d[k] < 0)] += s.light * splat(@abs(d[k]));
            n += 1;
        }
        // What sees the backs of things is in something solid, or under the ground.
        if (n == batch and inside * 4 > n) {
            _ = sent.fetchAdd(n, .monotonic);
            return .{};
        }
        const lum = dot(some, .{ 0.2126, 0.7152, 0.0722 }) / batch;
        of_means[0] += lum;
        of_means[1] += lum * lum;
        const k: f32 = @floatFromInt(n / batch);
        const m = of_means[0] / k;
        const off = @sqrt(@max(0, of_means[1] / k - m * m) / @max(k - 1, 1));
        if (n >= o.least and off <= o.noise * m) break;
    }
    _ = sent.fetchAdd(n, .monotonic);
    for (&faces) |*f| f.* *= splat(4 * std.math.pi / @as(f32, @floatFromInt(n)));
    return .of(faces);
}

test {
    _ = @import("test.zig");
}
