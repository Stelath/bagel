//! Blue-noise points whose spacing may differ from point to point. Candidates fall as a Poisson
//! process; each gets a radius from the caller and a random priority, and is kept unless a kept
//! candidate of higher priority lies closer than their two radii added. That is dart throwing in a
//! random order (random sequential adsorption), so no grid or visiting order shows in the points: an
//! earlier version threw darts cell by cell in nine fixed phases (Wei 2008) and its first phase,
//! never in conflict, laid a jittered lattice that later darts filled around, which read as rows.
//! Candidates are decided in rounds, each once every higher-priority candidate it conflicts with is
//! decided; that gives the points one dart at a time would, on any number of threads (Blelloch,
//! Fineman and Shun 2012, "Greedy sequential maximal independent set and matching are parallel on
//! average"). Every random value is a hash of the seed and the candidate's cell.

const std = @import("std");
const noise = @import("noise.zig");
const pool = @import("pool.zig");

pub const empty = std.math.inf(f32);

pub const Layer = struct {
    origin: f32,
    cell: f32,
    cols: usize,
    /// Candidates of cell `c` (row by row) are `starts[c]..starts[c + 1]`.
    starts: []u32,
    /// World coordinates; x = `empty` when the candidate was not kept.
    points: [][2]f32,
    radius: []f32,
    /// Each candidate's own random value, for the caller's other choices about it.
    hash: []u32,

    pub fn deinit(l: Layer, gpa: std.mem.Allocator) void {
        gpa.free(l.starts);
        gpa.free(l.points);
        gpa.free(l.radius);
        gpa.free(l.hash);
    }

    /// True when no kept point of this layer lies closer than `distance` to (x, z).
    pub fn clear(l: Layer, x: f32, z: f32, distance: f32) bool {
        const reach: i32 = @intFromFloat(@ceil(distance / l.cell));
        const cx: i32 = @intFromFloat((x - l.origin) / l.cell);
        const cz: i32 = @intFromFloat((z - l.origin) / l.cell);
        const cols: i32 = @intCast(l.cols);
        var j = @max(cz - reach, 0);
        while (j <= @min(cz + reach, cols - 1)) : (j += 1) {
            var i = @max(cx - reach, 0);
            while (i <= @min(cx + reach, cols - 1)) : (i += 1) {
                const c: usize = @intCast(j * cols + i);
                for (l.points[l.starts[c]..l.starts[c + 1]]) |p| {
                    if (p[0] == empty) continue;
                    const dx = p[0] - x;
                    const dz = p[1] - z;
                    if (dx * dx + dz * dz < distance * distance) return false;
                }
            }
        }
        return true;
    }
};

const undecided = 0;
const kept = 1;
const dropped = 2;

/// Fills the square from `origin` to `origin + size` on both axes with `density` candidates a square
/// metre. `radius(context, hash, x, z)` is a candidate's radius, or 0 where none may stand; two kept
/// points lie at least their radii added apart, and no radius may exceed half of `cell`.
pub fn sample(gpa: std.mem.Allocator, origin: f32, size: f32, cell: f32, density: f32, seed: u32, context: anytype, comptime radius: fn (@TypeOf(context), u32, f32, f32) f32) !Layer {
    const cols: usize = @intFromFloat(@ceil(size / cell));
    const starts = try gpa.alloc(u32, cols * cols + 1);
    errdefer gpa.free(starts);
    // P(no candidate in a cell), by a series of +, * and / so it is the same everywhere.
    const mean: f64 = density * cell * cell;
    var e: f64 = 1;
    var term: f64 = 1;
    for (1..80) |n| {
        term *= mean / @as(f64, @floatFromInt(n));
        e += term;
    }
    const C = @TypeOf(context);
    const Fill = struct {
        cols: usize,
        cell: f32,
        size: f32,
        origin: f32,
        seed: u32,
        mean: f64,
        p0: f64,
        user: C,
        starts: []u32,
        layer: ?Layer = null,

        /// Visits the candidates of cell (cx, cz) that may stand, in a fixed order.
        fn each(f: @This(), cx: usize, cz: usize, out: anytype) void {
            const c = cz * f.cols + cx;
            // A Poisson count by inversion; capped far beyond any real draw.
            const u: f64 = noise.unit(noise.hash3(@intCast(c), 0x9E37, f.seed));
            var n: u32 = 0;
            var p = f.p0;
            var sum = p;
            while (u > sum and @as(f64, @floatFromInt(n)) < 4 * f.mean + 32) {
                n += 1;
                p *= f.mean / @as(f64, @floatFromInt(n));
                sum += p;
            }
            for (0..n) |k| {
                const h = noise.hash3(@intCast(c), @intCast(k + 1), f.seed);
                const fx = (@as(f32, @floatFromInt(cx)) + noise.unit(noise.mix(h ^ 0x68E31DA4))) * f.cell;
                const fz = (@as(f32, @floatFromInt(cz)) + noise.unit(noise.mix(h ^ 0xB5297A4D))) * f.cell;
                if (fx >= f.size or fz >= f.size) continue;
                const x = fx + f.origin;
                const z = fz + f.origin;
                const r = radius(f.user, h, x, z);
                if (r <= 0) continue;
                std.debug.assert(r <= f.cell / 2);
                out.add(h, x, z, r);
            }
        }

        fn count(f: @This(), cz: usize) void {
            for (0..f.cols) |cx| {
                var n: struct {
                    n: u32 = 0,
                    fn add(s: *@This(), _: u32, _: f32, _: f32, _: f32) void {
                        s.n += 1;
                    }
                } = .{};
                f.each(cx, cz, &n);
                f.starts[cz * f.cols + cx + 1] = n.n;
            }
        }

        fn fill(f: @This(), cz: usize) void {
            for (0..f.cols) |cx| {
                var at: struct {
                    l: Layer,
                    i: u32,
                    fn add(s: *@This(), h: u32, x: f32, z: f32, r: f32) void {
                        s.l.points[s.i] = .{ x, z };
                        s.l.radius[s.i] = r;
                        s.l.hash[s.i] = h;
                        s.i += 1;
                    }
                } = .{ .l = f.layer.?, .i = f.starts[cz * f.cols + cx] };
                f.each(cx, cz, &at);
            }
        }
    };
    var f: Fill = .{ .cols = cols, .cell = cell, .size = size, .origin = origin, .seed = seed, .mean = mean, .p0 = 1 / e, .user = context, .starts = starts };
    starts[0] = 0;
    pool.forRows(cols, f, Fill.count);
    for (1..starts.len) |i| starts[i] += starts[i - 1];
    const total = starts[cols * cols];
    const points = try gpa.alloc([2]f32, total);
    errdefer gpa.free(points);
    const radii = try gpa.alloc(f32, total);
    errdefer gpa.free(radii);
    const hashes = try gpa.alloc(u32, total);
    errdefer gpa.free(hashes);
    const layer: Layer = .{ .origin = origin, .cell = cell, .cols = cols, .starts = starts, .points = points, .radius = radii, .hash = hashes };
    f.layer = layer;
    pool.forRows(cols, f, Fill.fill);

    // Rounds read one state array and write the next, so a round's result does not depend on order.
    var state = try gpa.alloc(u8, total);
    defer gpa.free(state);
    var next = try gpa.alloc(u8, total);
    defer gpa.free(next);
    @memset(state, undecided);
    const Round = struct {
        l: Layer,
        seed: u32,
        state: []const u8,
        next: []u8,

        fn priority(r: @This(), i: usize) u64 {
            return @as(u64, noise.hash3(r.l.hash[i], 0x51ED, r.seed)) << 32 | i;
        }

        fn row(r: @This(), cz: usize) void {
            const l = r.l;
            for (0..l.cols) |cx| for (l.starts[cz * l.cols + cx]..l.starts[cz * l.cols + cx + 1]) |i| {
                r.next[i] = r.state[i];
                if (r.state[i] != undecided) continue;
                const p = l.points[i];
                var wait = false;
                const mine = r.priority(i);
                search: for (cz -| 1..@min(l.cols, cz + 2)) |jz| for (cx -| 1..@min(l.cols, cx + 2)) |jx| {
                    for (l.starts[jz * l.cols + jx]..l.starts[jz * l.cols + jx + 1]) |j| {
                        if (j == i or r.state[j] == dropped) continue;
                        const q = l.points[j];
                        const reach = l.radius[i] + l.radius[j];
                        if ((q[0] - p[0]) * (q[0] - p[0]) + (q[1] - p[1]) * (q[1] - p[1]) >= reach * reach) continue;
                        // A kept neighbour in reach always came first, so this one is out.
                        if (r.state[j] == kept) {
                            r.next[i] = dropped;
                            wait = true;
                            break :search;
                        }
                        if (r.priority(j) > mine) wait = true;
                    }
                };
                if (!wait) r.next[i] = kept;
            };
        }
    };
    while (std.mem.indexOfScalar(u8, state, undecided) != null) {
        pool.forRows(cols, Round{ .l = layer, .seed = seed, .state = state, .next = next }, Round.row);
        std.mem.swap([]u8, &state, &next);
    }
    for (layer.points, state) |*p, s| if (s != kept) {
        p.* = .{ empty, empty };
    };
    return layer;
}

test sample {
    const gpa = std.testing.allocator;
    const l = try sample(gpa, -50, 100, 4, 2, 1, {}, struct {
        fn f(_: void, h: u32, _: f32, _: f32) f32 {
            return 1 + noise.unit(h);
        }
    }.f);
    defer l.deinit(gpa);
    var cover: f32 = 0;
    for (l.points, 0..) |p, i| if (p[0] != empty) {
        cover += std.math.pi * l.radius[i] * l.radius[i] / 10000;
        try std.testing.expect(!l.clear(p[0], p[1], 0.01));
        for (l.points[i + 1 ..], l.radius[i + 1 ..]) |q, r| if (q[0] != empty) {
            const d = (p[0] - q[0]) * (p[0] - q[0]) + (p[1] - q[1]) * (p[1] - q[1]);
            try std.testing.expect(d >= (l.radius[i] + r) * (l.radius[i] + r));
        };
    };
    // Radii of 1 to 2 m and 15 darts a disc: near jamming, which covers a little over half the ground.
    try std.testing.expect(cover > 0.45 and cover < 0.56);
}
