//! Tests of whole generated worlds, at 1024 m a side so Debug stays quick, plus every module's own tests.

const std = @import("std");
const testing = std.testing;
const world = @import("world.zig");
const check = @import("check.zig");
const pool = @import("pool.zig");
const regions = @import("regions.zig");
const format = @import("world_format");
const placement = @import("placement.zig");
const ground = @import("ground.zig");
const cover = @import("cover.zig");

test {
    _ = pool;
    _ = @import("noise.zig");
    _ = @import("flow.zig");
    _ = @import("valleys.zig");
    _ = ground;
    _ = @import("poisson.zig");
    _ = regions;
    _ = @import("density.zig");
    _ = @import("cover.zig");
    _ = @import("reserve.zig");
    _ = @import("canopy.zig");
}

const size = 1024;

/// SHA-256 over every output of the 1024 m world for seed 1 (see world.Written). Both Debug and
/// ReleaseFast run this test, so a match here means every mode and thread count writes the same bytes.
/// It changes whenever the generator does: print the new one with `zig build world -Dworld-size=1024`.
const expected = "8ab30e3933dfe0ca13619c528e248c0ba45a03966ad539f072bd9534e93ae01c";

test "same seed, same bytes, for 1, 3 and 10 threads" {
    const gpa = testing.allocator;
    defer pool.threads = 0;
    for ([_]usize{ 1, 3, 10 }) |threads| {
        pool.threads = threads;
        const w = try world.generate(gpa, testing.io, .{ .seed = 1, .size = size });
        defer w.deinit(gpa);
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        const written = try world.write(gpa, testing.io, w, tmp.dir);
        var hex: [64]u8 = undefined;
        _ = try std.fmt.bufPrint(&hex, "{x}", .{written.digest});
        testing.expectEqualStrings(expected, &hex) catch |err| {
            std.debug.print("{d} threads\n", .{threads});
            return err;
        };
    }
}

test "trees stand apart by their size, in no rows, at many sizes" {
    const gpa = testing.allocator;
    const w = try world.generate(gpa, testing.io, .{ .seed = 1, .size = size });
    defer w.deinit(gpa);
    const maps = w.densityMaps();
    const cell = 8;
    const cols = size / cell;
    const Tree = struct { x: f32, z: f32, scale: f32, dense: bool };
    var trees: std.ArrayList(Tree) = .empty;
    defer trees.deinit(gpa);
    for (w.placed.instances, w.placed.kinds) |inst, k| if (k.isTree()) {
        const x = inst.position[0];
        const z = inst.position[2];
        try trees.append(gpa, .{ .x = x, .z = z, .scale = inst.scale, .dense = maps.at(.broadleaf, x, z) + maps.at(.conifer, x, z) >= 0.75 });
    };
    // Trees by 8 m cell, for neighbour searches.
    const starts = try gpa.alloc(u32, cols * cols + 1);
    defer gpa.free(starts);
    @memset(starts, 0);
    const cellOf = struct {
        fn f(t: Tree) usize {
            const cx: usize = @min(cols - 1, @as(usize, @intFromFloat((t.x + size / 2) / cell)));
            const cz: usize = @min(cols - 1, @as(usize, @intFromFloat((t.z + size / 2) / cell)));
            return cz * cols + cx;
        }
    }.f;
    for (trees.items) |t| starts[cellOf(t) + 1] += 1;
    for (1..starts.len) |i| starts[i] += starts[i - 1];
    const sorted = try gpa.alloc(Tree, trees.items.len);
    defer gpa.free(sorted);
    const cursor = try gpa.dupe(u32, starts[0 .. cols * cols]);
    defer gpa.free(cursor);
    for (trees.items) |t| {
        sorted[cursor[cellOf(t)]] = t;
        cursor[cellOf(t)] += 1;
    }

    // Every pair of trunks at least the two trees' spacings apart. Among the dense forest's pairs under
    // 8 m, the directions within 5 degrees of the axes or diagonals, where a grid's rows lie, are their
    // isotropic share, 5 / 22.5; and the nearest neighbour's direction is flat over 15 degree bins.
    var closest: f32 = std.math.inf(f32);
    var pairs: usize = 0;
    var on_grid: usize = 0;
    var nearest: [12]usize = @splat(0);
    var scales: std.ArrayList(f32) = .empty;
    defer scales.deinit(gpa);
    for (0..cols) |cz| for (0..cols) |cx| for (sorted[starts[cz * cols + cx]..starts[cz * cols + cx + 1]]) |p| {
        var best: f32 = std.math.inf(f32);
        var bx: f32 = 0;
        var bz: f32 = 0;
        for (cz -| 1..@min(cols, cz + 2)) |jz| for (cx -| 1..@min(cols, cx + 2)) |jx| for (sorted[starts[jz * cols + jx]..starts[jz * cols + jx + 1]]) |q| {
            const dx = q.x - p.x;
            const dz = q.z - p.z;
            const d = @sqrt(dx * dx + dz * dz);
            if (d == 0) continue;
            closest = @min(closest, d / (placement.rules.get(.broadleaf).radius / 2 * (p.scale + q.scale)));
            if (d < best) {
                best = d;
                bx = dx;
                bz = dz;
            }
            if (!p.dense or d >= 8) continue;
            const angle = std.math.radiansToDegrees(std.math.atan2(dz, dx)) + 180;
            pairs += 1;
            on_grid += @intFromBool(@abs(angle - 45 * @round(angle / 45)) < 5);
        };
        // Only trees whose whole neighbourhood lies inside the world.
        if (!p.dense or cx == 0 or cz == 0 or cx == cols - 1 or cz == cols - 1) continue;
        try scales.append(gpa, p.scale);
        const angle = std.math.radiansToDegrees(std.math.atan2(bz, bx)) + 180;
        nearest[@as(usize, @intFromFloat(@mod(angle, 180) / 15)) % 12] += 1;
    };
    const grid_share = @as(f32, @floatFromInt(on_grid)) / @as(f32, @floatFromInt(pairs)) / (5.0 / 22.5);
    const flat = @as(f32, @floatFromInt(std.mem.max(usize, &nearest))) / @as(f32, @floatFromInt(std.mem.min(usize, &nearest)));
    std.mem.sortUnstable(f32, scales.items, {}, std.sort.asc(f32));
    const s = scales.items;
    const spread = s[s.len * 9 / 10] / s[s.len / 10];
    testing.expect(closest > 1 - 1e-5 and grid_share > 0.95 and grid_share < 1.05 and flat < 1.25 and spread > 1.4) catch |err| {
        std.debug.print("closest pair / spacing {d:.3}; {d} dense pairs, along grid lines {d:.3} of isotropic; nearest neighbour direction max/min {d:.3} over {any}; scale 10th to 90th percentile {d:.3}\n", .{ closest, pairs, grid_share, flat, nearest, spread });
        return err;
    };
}

test "a world's instances, height map, region and index files" {
    const gpa = testing.allocator;
    const io = testing.io;
    const w = try world.generate(gpa, io, .{ .seed = 2, .size = size });
    defer w.deinit(gpa);
    // The exact tree count, every instance on the CPU height query, within its kind's slope limit
    // and out of the stream.
    try check.verify(w);
    try testing.expectEqual(placement.treeCount(size), 15625);

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    _ = try world.write(gpa, io, w, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    // The index describes the files beside it.
    const x = try format.readIndex(try tmp.dir.readFileAlloc(io, "index.bin", a, .unlimited));
    try testing.expectEqual(@as(f32, size), x.size);
    try testing.expectEqual(@as(u32, @intCast(w.n)), x.samples);
    try testing.expectEqual(@as(u32, size / 256), x.region_side);
    try testing.expectEqualStrings("broadleaf", x.kinds.get(0));
    var total: usize = 0;
    for (x.kind_totals) |t| total += t;
    try testing.expectEqual(w.placed.instances.len, total);
    for (0..x.maps.count) |i| {
        _ = try format.readMap(x, try tmp.dir.readFileAlloc(io, try std.fmt.allocPrint(a, "{s}.r8", .{x.maps.get(i)}), a, .unlimited));
    }
    // The ground layers' weights add up to 255 at every texel, and each layer covers some of the world.
    const first = world.map_names.len - cover.layers.len;
    var covered: [cover.layers.len]usize = @splat(0);
    for (0..w.m * w.m) |i| {
        var sum: u32 = 0;
        for (w.maps[first..], &covered) |map, *c| {
            sum += map[i];
            if (map[i] > 127) c.* += 1;
        }
        try testing.expectEqual(@as(u32, 255), sum);
    }
    for (covered) |c| try testing.expect(c > 0);
    const s = try format.readStream(try tmp.dir.readFileAlloc(io, "stream.bin", a, .unlimited));
    var lines = s.lines();
    for (w.stream.lines) |line| try testing.expectEqual(line.len, lines.next().?.points.len);
    // The stream's water, as `zig build test` checks the game's worlds.
    var report: std.Io.Writer.Allocating = .init(a);
    if (!try @import("watercheck.zig").check(a, &report.writer, w.ground, x.size, s)) {
        std.debug.print("{s}", .{report.written()});
        return error.TestUnexpectedResult;
    }

    // The height query matches the stored map: exact on samples, bilinear between them; and the
    // engine reads the same heights back from the file.
    const bytes = try tmp.dir.readFileAlloc(io, "height.r16", a, .unlimited);
    const read = try ground.Ground.read(a, x, bytes);
    try testing.expectEqualSlices(f32, w.ground.h, read.h);
    const origin = -x.size / 2;
    var k: usize = 0;
    while (k < x.samples) : (k += 37) {
        var i: usize = 0;
        while (i < x.samples) : (i += 41) {
            const stored = x.offset + x.scale * @as(f32, @floatFromInt(std.mem.readInt(u16, bytes[(k * x.samples + i) * 2 ..][0..2], .little)));
            const px = origin + @as(f32, @floatFromInt(i)) * x.spacing;
            const pz = origin + @as(f32, @floatFromInt(k)) * x.spacing;
            try testing.expectEqual(stored, w.ground.height(px, pz));
            if (i + 1 < x.samples and k + 1 < x.samples) {
                const right = w.ground.height(px + x.spacing, pz);
                const down = w.ground.height(px, pz + x.spacing);
                const corner = w.ground.height(px + x.spacing, pz + x.spacing);
                const mid = (stored + right + down + corner) / 4;
                try testing.expectApproxEqAbs(mid, w.ground.height(px + x.spacing / 2, pz + x.spacing / 2), 1e-4);
            }
            try testing.expect(stored >= x.low and stored <= x.high);
        }
    }

    // Every region file reads back to what was grouped, and the regions hold every instance.
    var seen: usize = 0;
    var densest: usize = 0;
    for (0..x.region_side) |rz| for (0..x.region_side) |rx| {
        var name: [32]u8 = undefined;
        const path = try std.fmt.allocPrint(a, "regions/{s}", .{try format.regionFileName(&name, rx, rz)});
        const r = try format.readRegion(try tmp.dir.readFileAlloc(io, path, a, .unlimited));
        var counts: [placement.kind_count]u32 = undefined;
        const expect = w.grid.region(w.ground, rz * x.region_side + rx, &counts);
        try testing.expectEqual(@as(u32, @intCast(rx)), r.x);
        try testing.expectEqual(@as(u32, @intCast(rz)), r.z);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(&counts), std.mem.sliceAsBytes(r.counts));
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(expect.instances), std.mem.sliceAsBytes(r.instances));
        for (r.instances) |inst| {
            try testing.expect(inst.position[0] >= r.min[0] and inst.position[0] < r.max[0] and inst.position[2] >= r.min[2] and inst.position[2] < r.max[2]);
            try testing.expect(inst.position[1] >= r.min[1] and inst.position[1] <= r.max[1]);
        }
        seen += r.instances.len;
        densest = @max(densest, r.instances.len);
    };
    try testing.expectEqual(w.placed.instances.len, seen);
    try testing.expectEqual(@as(usize, x.densest), densest);
}

test "a four-region world carves a stream and respects a custom tree count" {
    const w = try world.generate(testing.allocator, testing.io, .{ .size = 512, .trees = 5800 });
    defer w.deinit(testing.allocator);
    try testing.expectEqual(2, w.regionSide());
    try testing.expect(w.stream.lines[0].len >= 2);
    try check.verify(w);
    try testing.expectEqual(5800, w.requested_trees);
}

test "mixing broadleaf species and forms only changes the tree kind" {
    const a = testing.allocator;
    const w = try world.generate(a, testing.io, .{ .size = 512 });
    defer w.deinit(a);
    const mixed = try placement.place(a, .{ .size = w.size, .seed = w.seed, .ground = w.ground, .water = w.water, .maps = w.densityMaps(), .trees = w.requested_trees, .mixed = true, .tall = true });
    defer mixed.deinit(a);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(w.placed.instances), std.mem.sliceAsBytes(mixed.instances));
    var beeches: usize = 0;
    var tall: usize = 0;
    for (w.placed.kinds, mixed.kinds) |before, after| {
        if (after == .beech) {
            try testing.expectEqual(placement.Kind.broadleaf, before);
            beeches += 1;
        } else if (after == .tall_tree or after == .tall_tree_light or after == .tall_tree_dark) {
            try testing.expectEqual(placement.Kind.broadleaf, before);
            tall += 1;
        } else if (std.mem.findScalar(placement.Kind, &placement.Kind.open, after) != null) {
            try testing.expectEqual(placement.Kind.broadleaf, before);
        } else try testing.expectEqual(before, after);
    }
    // No open broadleaf has the shape of the one next to it.
    var alike: usize = 0;
    var open: usize = 0;
    for (mixed.kinds, mixed.instances, 0..) |k, p, i| if (std.mem.findScalar(placement.Kind, &placement.Kind.open, k) != null) {
        var nearest: f32 = 21 * 21;
        var same = false;
        for (mixed.kinds, mixed.instances, 0..) |other, q, j| if (i != j and std.mem.findScalar(placement.Kind, &placement.Kind.open, other) != null) {
            const d = [2]f32{ q.position[0] - p.position[0], q.position[2] - p.position[2] };
            const far = d[0] * d[0] + d[1] * d[1];
            if (far >= nearest) continue;
            nearest = far;
            same = other == k;
        };
        alike += @intFromBool(same);
        open += 1;
    };
    try testing.expect(open > 100 and alike == 0);
    try testing.expect(beeches > 0 and tall > 0 and beeches + tall < w.requested_trees);
}
