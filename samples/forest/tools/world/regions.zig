//! One file per square region of the world, holding the instances that stand in it.
//!
//! `regions/r<z>_<x>.bin`, where x counts regions from west to east and z from north to south, both from
//! 0 and written in decimal with at least two digits (`r03_17.bin`). The region grid's side and the
//! regions' size are in the index file (index.zig); region (x, z) covers world x from
//! -size / 2 + x * region_size up to, not including, one region_size more, and the same for z.
//! Every region has a file, empty or not. Little-endian:
//!
//! | Bytes | Field |
//! |---|---|
//! | 4 | "BGRN" |
//! | 4 | version u32, 2 |
//! | 8 | region x, region z, u32 each |
//! | 4 | kind count u32, the length of the index file's kind list |
//! | 4 | instance count u32 |
//! | 24 | bounds min and max, [3]f32 each: x and z are the region's square, y the lowest and highest ground in it |
//! | 4 * k | instances of each kind, u32 each, in the index file's kind order; k is the kind count rounded up to a multiple of 4, the extra entries 0 |
//! | 32 * count | the instances, all of kind 0 first, then kind 1, and so on |
//!
//! So the header is 48 bytes and the instances start 16-byte aligned. An instance is eight f32:
//! position x, y, z (world metres, y up, the base of the object on the ground), uniform scale (1 is
//! the mesh's own size), then a rotation quaternion x, y, z, w. Today every rotation turns about y only.

const std = @import("std");
const placement = @import("placement.zig");
const Instance = placement.Instance;
const Ground = @import("ground.zig").Ground;

pub const magic = "BGRN";
pub const version = 2;
pub const header_size = 48;
pub const instance_size = 32;

comptime {
    std.debug.assert(@sizeOf(Instance) == instance_size);
}

pub const Region = struct {
    x: u32,
    z: u32,
    min: [3]f32,
    max: [3]f32,
    /// Instances of each kind; `instances` holds them grouped in this order.
    counts: []const u32,
    instances: []const Instance,
};

fn tableLen(kinds: usize) usize {
    return (kinds + 3) / 4 * 4;
}

pub fn encode(gpa: std.mem.Allocator, r: Region) ![]u8 {
    const bytes = try gpa.alloc(u8, header_size + 4 * tableLen(r.counts.len) + r.instances.len * instance_size);
    var w: std.Io.Writer = .fixed(bytes);
    try w.writeAll(magic);
    for ([_]u32{ version, r.x, r.z, @intCast(r.counts.len), @intCast(r.instances.len) }) |v| try w.writeInt(u32, v, .little);
    for (r.min ++ r.max) |v| try w.writeInt(u32, @bitCast(v), .little);
    for (0..tableLen(r.counts.len)) |k| try w.writeInt(u32, if (k < r.counts.len) r.counts[k] else 0, .little);
    for (r.instances) |inst| {
        for (inst.pos ++ [1]f32{inst.scale} ++ inst.rot) |v| try w.writeInt(u32, @bitCast(v), .little);
    }
    return bytes;
}

/// Checks every size and count against the file's length. The caller frees `counts` and `instances`.
pub fn decode(gpa: std.mem.Allocator, bytes: []const u8) !Region {
    if (bytes.len < header_size or !std.mem.eql(u8, bytes[0..4], magic)) return error.BadRegion;
    var r: std.Io.Reader = .fixed(bytes[4..]);
    if (try r.takeInt(u32, .little) != version) return error.BadRegion;
    var out: Region = undefined;
    out.x = try r.takeInt(u32, .little);
    out.z = try r.takeInt(u32, .little);
    const kinds = try r.takeInt(u32, .little);
    const total = try r.takeInt(u32, .little);
    for (&out.min) |*v| v.* = @bitCast(try r.takeInt(u32, .little));
    for (&out.max) |*v| v.* = @bitCast(try r.takeInt(u32, .little));
    if (kinds > 4096 or bytes.len != header_size + 4 * tableLen(kinds) + @as(u64, total) * instance_size) return error.BadRegion;
    const counts = try gpa.alloc(u32, kinds);
    errdefer gpa.free(counts);
    var sum: u64 = 0;
    for (0..tableLen(kinds)) |k| {
        const c = try r.takeInt(u32, .little);
        if (k < kinds) counts[k] = c else if (c != 0) return error.BadRegion;
        sum += c;
    }
    if (sum != total) return error.BadRegion;
    const instances = try gpa.alloc(Instance, total);
    for (instances) |*inst| {
        var f: [8]f32 = undefined;
        for (&f) |*v| v.* = @bitCast(try r.takeInt(u32, .little));
        inst.* = .{ .pos = f[0..3].*, .scale = f[3], .rot = f[4..8].* };
    }
    out.counts = counts;
    out.instances = instances;
    return out;
}

pub fn fileName(buffer: []u8, x: usize, z: usize) ![]u8 {
    return std.fmt.bufPrint(buffer, "r{d:0>2}_{d:0>2}.bin", .{ z, x });
}

const kind_count = placement.kind_count;

pub const Grid = struct {
    side: usize,
    size: f32,
    /// Instances sorted by region, then kind, keeping placement order inside each group.
    sorted: []Instance,
    /// Start of each region's instances in `sorted`, per kind; one extra entry at the end.
    starts: []u32,

    pub fn deinit(g: Grid, gpa: std.mem.Allocator) void {
        gpa.free(g.sorted);
        gpa.free(g.starts);
    }

    /// `counts` must hold `kind_count` entries and outlive the result.
    pub fn region(g: Grid, ground: Ground, index: usize, counts: *[kind_count]u32) Region {
        const rx = index % g.side;
        const rz = index / g.side;
        const half = g.size / 2;
        const extent = g.size / @as(f32, @floatFromInt(g.side));
        const x0 = @as(f32, @floatFromInt(rx)) * extent;
        const z0 = @as(f32, @floatFromInt(rz)) * extent;
        // Height bounds from the ground samples on and inside the region's edges.
        var lo = std.math.inf(f32);
        var hi = -std.math.inf(f32);
        const s0: usize = @intFromFloat(@floor(z0 / ground.spacing));
        const s1: usize = @min(ground.n - 1, @as(usize, @intFromFloat(@ceil((z0 + extent) / ground.spacing))));
        const t0: usize = @intFromFloat(@floor(x0 / ground.spacing));
        const t1: usize = @min(ground.n - 1, @as(usize, @intFromFloat(@ceil((x0 + extent) / ground.spacing))));
        for (s0..s1 + 1) |sz| for (t0..t1 + 1) |sx| {
            lo = @min(lo, ground.h[sz * ground.n + sx]);
            hi = @max(hi, ground.h[sz * ground.n + sx]);
        };
        for (counts, 0..) |*c, k| c.* = g.starts[index * kind_count + k + 1] - g.starts[index * kind_count + k];
        return .{
            .x = @intCast(rx),
            .z = @intCast(rz),
            .min = .{ x0 - half, lo, z0 - half },
            .max = .{ x0 + extent - half, hi, z0 + extent - half },
            .counts = counts,
            .instances = g.sorted[g.starts[index * kind_count]..g.starts[(index + 1) * kind_count]],
        };
    }
};

/// Groups instances by region and kind with a stable counting sort.
pub fn group(gpa: std.mem.Allocator, p: placement.Placed, size: f32, side: usize) !Grid {
    const buckets = side * side * kind_count;
    const starts = try gpa.alloc(u32, buckets + 1);
    errdefer gpa.free(starts);
    @memset(starts, 0);
    const which = try gpa.alloc(u32, p.instances.len);
    defer gpa.free(which);
    const extent = size / @as(f32, @floatFromInt(side));
    const half = size / 2;
    for (p.instances, p.kinds, which) |inst, kind, *b| {
        const rx: usize = @min(side - 1, @as(usize, @intFromFloat((inst.pos[0] + half) / extent)));
        const rz: usize = @min(side - 1, @as(usize, @intFromFloat((inst.pos[2] + half) / extent)));
        b.* = @intCast((rz * side + rx) * kind_count + @backingInt(kind));
        starts[b.* + 1] += 1;
    }
    for (1..starts.len) |i| starts[i] += starts[i - 1];
    const sorted = try gpa.alloc(Instance, p.instances.len);
    const cursor = try gpa.dupe(u32, starts[0..buckets]);
    defer gpa.free(cursor);
    for (p.instances, which) |inst, b| {
        sorted[cursor[b]] = inst;
        cursor[b] += 1;
    }
    return .{ .side = side, .size = size, .sorted = sorted, .starts = starts };
}

test "region round trip" {
    const gpa = std.testing.allocator;
    const insts = [_]Instance{
        .{ .pos = .{ 1, 2, 3 }, .scale = 1.5, .rot = .{ 0, 0.6, 0, 0.8 } },
        .{ .pos = .{ -4, 5, -6 }, .scale = 0.5, .rot = .{ 0, -1, 0, 0 } },
    };
    const counts = [_]u32{ 1, 0, 1, 0, 0 };
    const r: Region = .{ .x = 3, .z = 17, .min = .{ -1, 0, -1 }, .max = .{ 1, 9, 1 }, .counts = &counts, .instances = &insts };
    const bytes = try encode(gpa, r);
    defer gpa.free(bytes);
    try std.testing.expectEqual(header_size + 32 + 64, bytes.len);
    const back = try decode(gpa, bytes);
    defer gpa.free(back.instances);
    defer gpa.free(back.counts);
    try std.testing.expectEqual(r.x, back.x);
    try std.testing.expectEqual(r.z, back.z);
    try std.testing.expectEqualDeep(r.min, back.min);
    try std.testing.expectEqualDeep(r.max, back.max);
    try std.testing.expectEqualSlices(u32, &counts, back.counts);
    try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(&insts), std.mem.sliceAsBytes(back.instances));
    // A file cut short or with counts that disagree is refused.
    try std.testing.expectError(error.BadRegion, decode(gpa, bytes[0 .. bytes.len - 1]));
    var bad = try gpa.dupe(u8, bytes);
    defer gpa.free(bad);
    bad[48] = 2;
    try std.testing.expectError(error.BadRegion, decode(gpa, bad));
}
