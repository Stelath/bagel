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
}

const size = 1024;

/// SHA-256 over every output of the 1024 m world for seed 1 (see world.Written). Both Debug and
/// ReleaseFast run this test, so a match here means every mode and thread count writes the same bytes.
/// It changes whenever the generator does: print the new one with `zig build world -Dworld-size=1024`.
const expected = "5e39dc2248284f01f76302d5baee0f8c1a09c3d832699e8adc57f5557a8dd6ac";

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
    var lines = (try format.readStream(try tmp.dir.readFileAlloc(io, "stream.bin", a, .unlimited))).lines();
    for (w.stream.lines) |line| try testing.expectEqual(line.len, lines.next().?.len);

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
