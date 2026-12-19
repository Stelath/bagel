//! `watercheck <world folder>...`: milestone 13's check 2 (docs/plan.md) over each baked world's `stream.bin` and
//! carved heights, read as the engine reads them. Prints how deep, wide and steep the water is, and fails, naming
//! where, when a section is shallower than 0.25 m at its centre, a ribbon edge stands over ground more than 1 cm
//! under the water, the ground beyond a ribbon's end lies more than 1 cm under the water, or a level rises
//! downstream. `zig build test` runs it on the game's worlds.

const std = @import("std");
const format = @import("world_format");

const min_depth = 0.25;
const tolerance = 0.01;
/// How far past a ribbon's end the ground is looked at, in metres; the reach's cap.
const beyond = 9;

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) {
        std.debug.print("usage: watercheck <world folder>...\n", .{});
        return 2;
    }
    const io = init.io;
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const out = &stdout.interface;
    var ok = true;
    for (args[1..]) |path| {
        var arena: std.heap.ArenaAllocator = .init(init.gpa);
        defer arena.deinit();
        const a = arena.allocator();
        const dir = try std.Io.Dir.cwd().openDir(io, path, .{});
        defer dir.close(io);
        const index = try format.readIndex(try dir.readFileAlloc(io, "index.bin", a, .unlimited));
        const g = try format.Ground.read(a, index, try dir.readFileAlloc(io, "height.r16", a, .unlimited));
        const s = try format.readStream(try dir.readFileAlloc(io, "stream.bin", a, .unlimited));
        try out.print("{s}\n", .{path});
        ok = try check(a, out, g, index.size, s) and ok;
    }
    try out.flush();
    return @intFromBool(!ok);
}

const Fail = struct {
    what: []const u8,
    count: usize = 0,
    of: usize = 0,
    worst: f32 = 0,
    x: f32 = 0,
    z: f32 = 0,

    fn add(f: *Fail, by: f32, x: f32, z: f32) void {
        if (f.count == 0) {
            f.x = x;
            f.z = z;
        }
        f.count += 1;
        f.worst = @max(f.worst, by);
    }
};

/// Prints the distributions and each check's failures; true when none fails.
pub fn check(a: std.mem.Allocator, out: *std.Io.Writer, g: format.Ground, size: f32, s: format.Stream) !bool {
    var depth: std.ArrayList(f32) = .empty;
    var reach: std.ArrayList(f32) = .empty;
    var fall: std.ArrayList(f32) = .empty;
    var shallow: Fail = .{ .what = "sections shallower than 0.25 m at the centre" };
    var floating: Fail = .{ .what = "ribbon edges over ground more than 1 cm under the water" };
    var ends: Fail = .{ .what = "ribbon ends with ground beyond them more than 1 cm under the water" };
    var rising: Fail = .{ .what = "levels rising downstream, or a mouth off the level it joins" };
    // Not a check: a dry hollow behind a bank, beyond a ribbon's side but within the cap from the centre.
    var behind: Fail = .{ .what = "(not checked) sides with ground under the water behind the bank" };
    var lines = s.lines();
    const trunk = (lines.next() orelse return error.NoStream).points;
    lines = s.lines();
    while (lines.next()) |line| {
        const points = line.points;
        for (points, 0..) |p, k| {
            const c = format.across(points, k);
            const d = p.level - g.height(p.x, p.z);
            try depth.append(a, d);
            shallow.of += 1;
            if (d < min_depth) shallow.add(min_depth - d, p.x, p.z);
            for ([2]f32{ -p.left, p.right }) |u| {
                try reach.append(a, @abs(u));
                floating.of += 1;
                const under = p.level - g.height(p.x + u * c[0], p.z + u * c[1]);
                if (under > tolerance) floating.add(under, p.x, p.z);
                behind.of += 1;
                var lowest: f32 = 0;
                var t: f32 = 0;
                while (@abs(u) + t <= beyond) : (t += 0.05) {
                    const v = u + std.math.sign(u) * t;
                    lowest = @max(lowest, p.level - g.height(p.x + v * c[0], p.z + v * c[1]));
                }
                if (lowest > tolerance) behind.add(lowest, p.x, p.z);
            }
            if (k > 0) {
                const q = points[k - 1];
                if (p.level > q.level) rising.add(p.level - q.level, p.x, p.z);
                const run = @sqrt((p.x - q.x) * (p.x - q.x) + (p.z - q.z) * (p.z - q.z));
                if (run > 0) try fall.append(a, (q.level - p.level) / run);
            }
            rising.of += 1;
        }
        // Upstream of the source: across the first section's width, from the ribbon's end out to `beyond`.
        const first = points[0];
        const c = format.across(points, 0);
        const up: [2]f32 = .{ -c[1], c[0] };
        var worst: f32 = 0;
        var t: f32 = line.source_reach;
        while (t <= line.source_reach + beyond) : (t += 0.1) {
            var v = -first.left;
            while (v <= first.right) : (v += 0.1) worst = @max(worst, first.level - g.height(first.x + t * up[0] + v * c[0], first.z + t * up[1] + v * c[1]));
        }
        ends.of += 1;
        if (worst > tolerance) ends.add(worst, first.x, first.z);
        // The main stream's mouth on the world's edge; a tributary's at the level of the main stream beside it.
        const mouth = points[points.len - 1];
        ends.of += 1;
        if (points.ptr == trunk.ptr) {
            const edge = size / 2 - g.spacing;
            if (@abs(mouth.x) < edge and @abs(mouth.z) < edge) ends.add(std.math.inf(f32), mouth.x, mouth.z);
        } else {
            var best = trunk[0];
            for (trunk) |q| if (distance2(q, mouth) < distance2(best, mouth)) {
                best = q;
            };
            if (mouth.level != best.level) rising.add(@abs(mouth.level - best.level), mouth.x, mouth.z);
        }
    }
    try out.print("  depth at the centre, m: {f}\n", .{Spread.of(depth.items)});
    try out.print("  reach to each side, m: {f}\n", .{Spread.of(reach.items)});
    try out.print("  level's fall along the line, m a metre: {f}\n", .{Spread.of(fall.items)});
    var ok = true;
    for ([_]Fail{ shallow, floating, ends, rising, behind }, 0..) |f, i| {
        try out.print("  {s}: {d} of {d}", .{ f.what, f.count, f.of });
        if (f.count > 0) try out.print(", worst by {d:.3} m, first at x {d:.1} z {d:.1}", .{ f.worst, f.x, f.z });
        try out.print("\n", .{});
        if (i < 4) ok = ok and f.count == 0;
    }
    return ok;
}

fn distance2(a: format.StreamPoint, b: format.StreamPoint) f32 {
    return (a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z);
}

const Spread = struct {
    v: [6]f32,

    fn of(values: []f32) Spread {
        if (values.len == 0) return .{ .v = @splat(0) };
        std.mem.sortUnstable(f32, values, {}, std.sort.asc(f32));
        const n = values.len;
        return .{ .v = .{ values[0], values[n / 20], values[n / 2], values[n * 19 / 20], values[n * 99 / 100], values[n - 1] } };
    }

    pub fn format(sp: Spread, w: *std.Io.Writer) !void {
        try w.print("min {d:.3}, 5% {d:.3}, median {d:.3}, 95% {d:.3}, 99% {d:.3}, max {d:.3}", .{ sp.v[0], sp.v[1], sp.v[2], sp.v[3], sp.v[4], sp.v[5] });
    }
};
