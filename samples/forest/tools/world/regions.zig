//! The placed instances grouped into the world's square regions, one file each. The file layout and
//! its reader and writer are the engine's (`Region` in src/world/format.zig).

const std = @import("std");
const format = @import("world_format");
const placement = @import("placement.zig");
const Instance = placement.Instance;
const Ground = @import("ground.zig").Ground;
const Region = format.Region;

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
        const rx: usize = @min(side - 1, @as(usize, @intFromFloat((inst.position[0] + half) / extent)));
        const rz: usize = @min(side - 1, @as(usize, @intFromFloat((inst.position[2] + half) / extent)));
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
