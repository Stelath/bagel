//! The stream: picked from drainage area, smoothed, given a falling bed, and carved into the terrain.
//!
//! `stream.bin`, little-endian: "BGST", version u32 (1), line count u32, then for each line its point
//! count u32 and its points, each four f32: x, z (world metres, the world's centre at 0), bed height
//! (metres, on the height map's scale) and half width (metres from the centre line to the water's
//! edge). Points are about half a metre apart. Each line runs from its source down to its mouth and its
//! bed never rises on the way; the first line is the main stream, which leaves the world, and every
//! other line is a tributary whose last point lies on the main stream. The height map is already
//! carved: inside the half width the ground lies between the bed and 0.25 m above it, and the
//! water's surface is left to the renderer.

const std = @import("std");
const flow = @import("flow.zig");
const noise = @import("noise.zig");

pub const Point = extern struct { x: f32, z: f32, bed: f32, half_width: f32 };

pub const Params = struct {
    /// Where a stream starts: drainage area in square metres.
    source_area: f32 = 0.35e6,
    /// Smallest tributary kept, in square metres where it joins.
    tributary_area: f32 = 1.2e6,
    max_tributaries: usize = 3,
    /// Half width at the source and at the largest drainage area seen.
    half_width: [2]f32 = .{ 0.5, 2.2 },
    depth: [2]f32 = .{ 0.4, 1.1 },
    /// Banks fall from the terrain to the bed over this many metres beyond the water's edge.
    bank: f32 = 3.5,
    /// Valley floor: half width at the source and the mouth, height above the bed at the water,
    /// rise per metre away from it, and the width over which it blends into the valley sides.
    floor_width: [2]f32 = .{ 10, 35 },
    floor_height: f32 = 0.6,
    floor_slope: f32 = 0.025,
    floor_blend: f32 = 45,
    /// Spacing of the stored points, in metres.
    step: f32 = 0.5,
};

pub const Stream = struct {
    /// Each line runs from source to mouth; the first is the main stream, the others end on it.
    lines: [][]Point,

    pub fn deinit(s: Stream, gpa: std.mem.Allocator) void {
        for (s.lines) |l| gpa.free(l);
        gpa.free(s.lines);
    }
};

/// Picks the largest drainage network and its biggest tributaries from single-direction flow.
pub fn extract(gpa: std.mem.Allocator, h: []const f32, n: usize, spacing: f32, rcv: []const u32, area: []const f32, p: Params) !Stream {
    const cell_area = spacing * spacing;
    var mouth: u32 = 0;
    for (rcv, 0..) |r, i| if (r == i and area[i] > area[mouth]) {
        mouth = @intCast(i);
    };
    var lines: std.ArrayList([]Point) = .empty;
    errdefer {
        for (lines.items) |l| gpa.free(l);
        lines.deinit(gpa);
    }
    const max_area = area[mouth] * cell_area;
    const main_cells = try traceUp(gpa, n, rcv, area, mouth, p.source_area / cell_area);
    defer gpa.free(main_cells);

    // Tributaries: side donors of the main stream with the largest areas.
    var joins: std.ArrayList(u64) = .empty;
    defer joins.deinit(gpa);
    for (main_cells, 0..) |c, k| {
        const next_up = if (k > 0) main_cells[k - 1] else c;
        for (flow.offsets) |o| {
            const j = neighbour(n, c, o) orelse continue;
            if (rcv[j] != c or j == next_up) continue;
            if (area[j] * cell_area < p.tributary_area) continue;
            // Largest first; ties by cell index.
            const a: u32 = @intFromFloat(area[j]);
            try joins.append(gpa, @as(u64, ~a) << 32 | j);
        }
    }
    std.mem.sortUnstable(u64, joins.items, {}, std.sort.asc(u64));

    try lines.append(gpa, try smoothLine(gpa, h, n, spacing, main_cells, area, max_area, null, p));
    for (joins.items[0..@min(joins.items.len, p.max_tributaries)]) |jk| {
        const start: u32 = @truncate(jk);
        const cells = try traceUp(gpa, n, rcv, area, start, p.source_area / cell_area);
        defer gpa.free(cells);
        // End on the main stream's centre line.
        const with_join = try gpa.alloc(u32, cells.len + 1);
        defer gpa.free(with_join);
        @memcpy(with_join[0..cells.len], cells);
        with_join[cells.len] = rcv[start];
        try lines.append(gpa, try smoothLine(gpa, h, n, spacing, with_join, area, max_area, lines.items[0], p));
    }
    return .{ .lines = try lines.toOwnedSlice(gpa) };
}

fn neighbour(n: usize, c: u32, o: [2]i32) ?u32 {
    const x = @as(i32, @intCast(c % n)) + o[0];
    const z = @as(i32, @intCast(c / n)) + o[1];
    if (x < 0 or z < 0 or x >= n or z >= n) return null;
    return @intCast(z * @as(i32, @intCast(n)) + x);
}

/// Cells from the source down to `start`, following the largest donor upstream.
fn traceUp(gpa: std.mem.Allocator, n: usize, rcv: []const u32, area: []const f32, start: u32, min_area: f32) ![]u32 {
    var cells: std.ArrayList(u32) = .empty;
    defer cells.deinit(gpa);
    var c = start;
    while (true) {
        try cells.append(gpa, c);
        var best: ?u32 = null;
        for (flow.offsets) |o| {
            const j = neighbour(n, c, o) orelse continue;
            if (rcv[j] == c and area[j] >= min_area and (best == null or area[j] > area[best.?])) best = j;
        }
        c = best orelse break;
    }
    std.mem.reverse(u32, cells.items);
    return cells.toOwnedSlice(gpa);
}

/// Smooths the cell path, resamples it at `p.step`, and gives each point a bed height that never rises
/// downstream. A tributary's bed stays above the main stream's where it joins.
fn smoothLine(gpa: std.mem.Allocator, h: []const f32, n: usize, spacing: f32, cells: []const u32, area: []const f32, max_area: f32, main: ?[]const Point, p: Params) ![]Point {
    const m = cells.len;
    const xs = try gpa.alloc([3]f32, m);
    defer gpa.free(xs);
    for (cells, xs) |c, *v| v.* = .{ @as(f32, @floatFromInt(c % n)) * spacing, @as(f32, @floatFromInt(c / n)) * spacing, area[c] * spacing * spacing };
    // Repeated averaging over neighbours takes out the 45-degree steps of single-direction flow; both
    // ends stay where they are.
    const tmp = try gpa.alloc([3]f32, m);
    defer gpa.free(tmp);
    for (0..12) |_| {
        @memcpy(tmp, xs);
        for (1..m -| 1) |k| for (0..2) |a| {
            xs[k][a] = 0.25 * tmp[k - 1][a] + 0.5 * tmp[k][a] + 0.25 * tmp[k + 1][a];
        };
    }
    var pts: std.ArrayList(Point) = .empty;
    errdefer pts.deinit(gpa);
    for (0..m -| 1) |k| {
        const dx = xs[k + 1][0] - xs[k][0];
        const dz = xs[k + 1][1] - xs[k][1];
        const len = @sqrt(dx * dx + dz * dz);
        const steps: usize = @max(1, @as(usize, @intFromFloat(@ceil(len / p.step))));
        for (0..steps) |s| {
            const t = @as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(steps));
            const a = xs[k][2] + (xs[k + 1][2] - xs[k][2]) * t;
            const w = @sqrt(@min(a / max_area, 1));
            const x = xs[k][0] + dx * t;
            const z = xs[k][1] + dz * t;
            const depth = p.depth[0] + (p.depth[1] - p.depth[0]) * w;
            try pts.append(gpa, .{ .x = x, .z = z, .bed = sample(h, n, spacing, x, z) - depth, .half_width = p.half_width[0] + (p.half_width[1] - p.half_width[0]) * w });
        }
    }
    const last = xs[m - 1];
    try pts.append(gpa, .{ .x = last[0], .z = last[1], .bed = sample(h, n, spacing, last[0], last[1]) - p.depth[1], .half_width = pts.items[pts.items.len - 1].half_width });
    var low = std.math.inf(f32);
    for (pts.items) |*q| {
        low = @min(low, q.bed);
        q.bed = low;
    }
    if (main) |line| {
        var floor_bed = line[0].bed;
        var best = std.math.inf(f32);
        for (line) |q| {
            const d = (q.x - last[0]) * (q.x - last[0]) + (q.z - last[1]) * (q.z - last[1]);
            if (d < best) {
                best = d;
                floor_bed = q.bed;
            }
        }
        for (pts.items) |*q| q.bed = @max(q.bed, floor_bed);
    }
    return pts.toOwnedSlice(gpa);
}

pub const magic = "BGST";
pub const version = 1;

/// The file's bytes; `origin` is the world position of the north-west corner.
pub fn encode(gpa: std.mem.Allocator, s: Stream, origin: f32) ![]u8 {
    var bytes: std.Io.Writer.Allocating = .init(gpa);
    errdefer bytes.deinit();
    const w = &bytes.writer;
    try w.writeAll(magic);
    try w.writeInt(u32, version, .little);
    try w.writeInt(u32, @intCast(s.lines.len), .little);
    for (s.lines) |line| {
        try w.writeInt(u32, @intCast(line.len), .little);
        for (line) |p| for ([4]f32{ p.x + origin, p.z + origin, p.bed, p.half_width }) |v| try w.writeInt(u32, @bitCast(v), .little);
    }
    return bytes.toOwnedSlice();
}

/// Bilinear height at a point in metres from the north-west corner.
pub fn sample(h: []const f32, n: usize, spacing: f32, x: f32, z: f32) f32 {
    const max: f32 = @floatFromInt(n - 1);
    const fx = std.math.clamp(x / spacing, 0, max);
    const fz = std.math.clamp(z / spacing, 0, max);
    const ix: usize = @min(@as(usize, @intFromFloat(fx)), n - 2);
    const iz: usize = @min(@as(usize, @intFromFloat(fz)), n - 2);
    const tx = fx - @as(f32, @floatFromInt(ix));
    const tz = fz - @as(f32, @floatFromInt(iz));
    const a = h[iz * n + ix] + (h[iz * n + ix + 1] - h[iz * n + ix]) * tx;
    const b = h[(iz + 1) * n + ix] + (h[(iz + 1) * n + ix + 1] - h[(iz + 1) * n + ix]) * tx;
    return a + (b - a) * tz;
}

/// Lowers the terrain into a channel and a valley floor along the stream. Every cell takes the
/// lowest value any point asks for, so the order of the points does not matter.
pub fn carve(h: []f32, original: []const f32, n: usize, spacing: f32, s: Stream, p: Params) void {
    for (s.lines) |line| for (line, 0..) |q, k| {
        stamp(h, original, n, spacing, q, q.half_width + p.bank, p, channel);
        // The floor changes slowly along the stream, so a stamp every few metres is enough.
        if (k % 8 == 0) stamp(h, original, n, spacing, q, floorWidth(q, p) + p.floor_blend, p, floor);
    };
}

fn floorWidth(q: Point, p: Params) f32 {
    const size = (q.half_width - p.half_width[0]) / (p.half_width[1] - p.half_width[0]);
    return p.floor_width[0] + (p.floor_width[1] - p.floor_width[0]) * size;
}

/// Water inside the half width, then banks rising to the terrain.
fn channel(q: Point, p: Params, d: f32, top: f32) f32 {
    const reach = q.half_width + p.bank;
    if (d < q.half_width) return @min(q.bed + 0.3 * (top - q.bed) * (d / q.half_width) * (d / q.half_width), q.bed + 0.25);
    return q.bed + (top - q.bed) * noise.smoothstep(q.half_width, reach, d);
}

/// A nearly flat floor a little above the water, blending back into the valley sides.
fn floor(q: Point, p: Params, d: f32, top: f32) f32 {
    const w = floorWidth(q, p);
    const level = q.bed + p.floor_height + p.floor_slope * d;
    return level + (top - level) * noise.smoothstep(w, w + p.floor_blend, d);
}

fn stamp(h: []f32, original: []const f32, n: usize, spacing: f32, q: Point, reach: f32, p: Params, comptime profile: fn (Point, Params, f32, f32) f32) void {
    const r: i32 = @intFromFloat(@ceil(reach / spacing));
    const cx: i32 = @intFromFloat(@round(q.x / spacing));
    const cz: i32 = @intFromFloat(@round(q.z / spacing));
    const last: i32 = @intCast(n - 1);
    var z = @max(cz - r, 0);
    while (z <= @min(cz + r, last)) : (z += 1) {
        var x = @max(cx - r, 0);
        while (x <= @min(cx + r, last)) : (x += 1) {
            const i: usize = @intCast(z * @as(i32, @intCast(n)) + x);
            const dx = @as(f32, @floatFromInt(x)) * spacing - q.x;
            const dz = @as(f32, @floatFromInt(z)) * spacing - q.z;
            const d = @sqrt(dx * dx + dz * dz);
            const top = original[i];
            if (d > reach or top <= q.bed) continue;
            h[i] = @min(h[i], profile(q, p, d, top));
        }
    }
}

/// For every cell within `reach` metres of the stream, the distance to the nearest water's edge
/// (negative in the water); other cells keep `far`.
pub fn edgeDistance(out: []f32, n: usize, spacing: f32, s: Stream, reach: f32, far: f32) void {
    @memset(out, far);
    for (s.lines) |line| for (line) |q| {
        const r: i32 = @intFromFloat(@ceil((reach + q.half_width) / spacing));
        const cx: i32 = @intFromFloat(@round(q.x / spacing));
        const cz: i32 = @intFromFloat(@round(q.z / spacing));
        var z = @max(cz - r, 0);
        while (z <= @min(cz + r, @as(i32, @intCast(n)) - 1)) : (z += 1) {
            var x = @max(cx - r, 0);
            while (x <= @min(cx + r, @as(i32, @intCast(n)) - 1)) : (x += 1) {
                const i: usize = @intCast(z * @as(i32, @intCast(n)) + x);
                const dx = @as(f32, @floatFromInt(x)) * spacing - q.x;
                const dz = @as(f32, @floatFromInt(z)) * spacing - q.z;
                out[i] = @min(out[i], @sqrt(dx * dx + dz * dz) - q.half_width);
            }
        }
    };
}

/// Stream points bucketed by 16 m cells, for the distance to the water's edge near a point.
pub const Index = struct {
    const cell = 16;
    /// World position of the north-west corner; queries take world coordinates.
    origin: f32,
    side: usize,
    heads: []u32,
    next: []u32,
    points: []Point,

    pub fn init(gpa: std.mem.Allocator, s: Stream, size: f32, origin: f32) !Index {
        var all: std.ArrayList(Point) = .empty;
        for (s.lines) |l| try all.appendSlice(gpa, l);
        const points = try all.toOwnedSlice(gpa);
        const side: usize = @intFromFloat(@ceil(size / cell));
        const heads = try gpa.alloc(u32, side * side);
        @memset(heads, std.math.maxInt(u32));
        const next = try gpa.alloc(u32, points.len);
        for (points, 0..) |p, i| {
            const b = @min(side - 1, @as(usize, @intFromFloat(p.z / cell))) * side + @min(side - 1, @as(usize, @intFromFloat(p.x / cell)));
            next[i] = heads[b];
            heads[b] = @intCast(i);
        }
        return .{ .origin = origin, .side = side, .heads = heads, .next = next, .points = points };
    }

    pub fn deinit(b: Index, gpa: std.mem.Allocator) void {
        gpa.free(b.heads);
        gpa.free(b.next);
        gpa.free(b.points);
    }

    /// Distance to the nearest water's edge, negative in the water, or 16 m when there is none that
    /// close. Points are half a metre apart, so this is at most 6 cm more than the distance to the line.
    pub fn edge(b: Index, wx: f32, wz: f32) f32 {
        const x = wx - b.origin;
        const z = wz - b.origin;
        var best: f32 = cell;
        const cx: i32 = @intFromFloat(x / cell);
        const cz: i32 = @intFromFloat(z / cell);
        var j = cz - 1;
        while (j <= cz + 1) : (j += 1) {
            var i = cx - 1;
            while (i <= cx + 1) : (i += 1) {
                if (i < 0 or j < 0 or i >= b.side or j >= b.side) continue;
                var t = b.heads[@intCast(j * @as(i32, @intCast(b.side)) + i)];
                while (t != std.math.maxInt(u32)) : (t = b.next[t]) {
                    const p = b.points[t];
                    best = @min(best, @sqrt((p.x - x) * (p.x - x) + (p.z - z) * (p.z - z)) - p.half_width);
                }
            }
        }
        return best;
    }
};
