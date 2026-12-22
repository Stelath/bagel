//! Water routing over a square height grid: depression filling, steepest-descent receivers and
//! drainage area (single and multiple flow direction). Cell index is z * n + x.

const std = @import("std");
const pool = @import("pool.zig");
const noise = @import("noise.zig");

pub const offsets = [8][2]i32{ .{ -1, -1 }, .{ 0, -1 }, .{ 1, -1 }, .{ -1, 0 }, .{ 1, 0 }, .{ -1, 1 }, .{ 0, 1 }, .{ 1, 1 } };
pub const lengths = [8]f32{ std.math.sqrt2, 1, std.math.sqrt2, 1, 1, std.math.sqrt2, 1, std.math.sqrt2 };

fn key(height: f32, index: u32) u64 {
    const bits: u32 = @bitCast(height);
    const ordered = if (bits >> 31 != 0) ~bits else bits | 0x8000_0000;
    return @as(u64, ordered) << 32 | index;
}

/// Raises every depression to its spill level plus small steps, so every cell has a strictly lower
/// neighbour and drains to the border (Barnes et al. 2014, Priority-Flood + epsilon). The steps vary
/// by a hash of the cell: with equal steps, water crosses a filled flat in dead straight lines.
/// `order` gets the cells as they were taken from the queue: by rising filled height, so every cell
/// comes after all of its strictly lower neighbours. Ties are broken by index, so the order is fixed.
pub fn fill(gpa: std.mem.Allocator, h: []const f32, n: usize, filled: []f32, order: []u32) !void {
    const closed = try gpa.alloc(bool, h.len);
    defer gpa.free(closed);
    @memset(closed, false);
    var heap: std.ArrayList(u64) = .empty;
    defer heap.deinit(gpa);
    for (0..n) |i| for ([4]usize{ i, (n - 1) * n + i, i * n, i * n + n - 1 }) |c| if (!closed[c]) {
        closed[c] = true;
        filled[c] = h[c];
        try push(gpa, &heap, key(h[c], @intCast(c)));
    };
    var count: usize = 0;
    while (heap.items.len > 0) {
        const c: u32 = @truncate(pop(&heap));
        order[count] = c;
        count += 1;
        const cx: i32 = @intCast(c % n);
        const cz: i32 = @intCast(c / n);
        for (offsets) |o| {
            const x = cx + o[0];
            const z = cz + o[1];
            if (x < 0 or z < 0 or x >= n or z >= n) continue;
            const j: usize = @intCast(z * @as(i32, @intCast(n)) + x);
            if (closed[j]) continue;
            closed[j] = true;
            const raised = filled[c] + 1e-4 * (1 + 2 * noise.unit(noise.mix(@intCast(j))));
            filled[j] = if (h[j] <= filled[c]) @max(raised, std.math.nextAfter(f32, filled[c], std.math.inf(f32))) else h[j];
            try push(gpa, &heap, key(filled[j], @intCast(j)));
        }
    }
    std.debug.assert(count == h.len);
}

fn push(gpa: std.mem.Allocator, heap: *std.ArrayList(u64), v: u64) !void {
    try heap.append(gpa, v);
    const items = heap.items;
    var i = items.len - 1;
    while (i > 0) {
        const parent = (i - 1) / 2;
        if (items[parent] <= v) break;
        items[i] = items[parent];
        i = parent;
    }
    items[i] = v;
}

fn pop(heap: *std.ArrayList(u64)) u64 {
    const items = heap.items;
    const top = items[0];
    const last = heap.pop().?;
    const len = heap.items.len;
    if (len == 0) return top;
    var i: usize = 0;
    while (true) {
        var child = 2 * i + 1;
        if (child >= len) break;
        if (child + 1 < len and items[child + 1] < items[child]) child += 1;
        if (items[child] >= last) break;
        items[i] = items[child];
        i = child;
    }
    items[i] = last;
    return top;
}

/// Steepest-descent neighbour of each cell over a filled surface. Border cells are outlets and drain
/// to themselves, as does any cell with no lower neighbour. With `jitter` above zero each slope is
/// scaled by a fixed random factor in [1 - jitter, 1 + jitter], which breaks up the straight parallel
/// channels steepest descent cuts into an even slope on a square grid.
pub fn receivers(filled: []const f32, n: usize, jitter: f32, rcv: []u32) void {
    const Ctx = struct { f: []const f32, n: usize, jitter: f32, rcv: []u32 };
    pool.forRows(n, Ctx{ .f = filled, .n = n, .jitter = jitter, .rcv = rcv }, struct {
        fn row(c: Ctx, z: usize) void {
            for (0..c.n) |x| {
                const i = z * c.n + x;
                var best: u32 = @intCast(i);
                var best_slope: f32 = 0;
                if (x == 0 or z == 0 or x == c.n - 1 or z == c.n - 1) {
                    c.rcv[i] = best;
                    continue;
                }
                for (offsets, lengths, 0..) |o, len, d| {
                    const nx = @as(i32, @intCast(x)) + o[0];
                    const nz = @as(i32, @intCast(z)) + o[1];
                    const j: usize = @as(usize, @intCast(nz)) * c.n + @as(usize, @intCast(nx));
                    const scale = 1 + c.jitter * (2 * noise.unit(noise.hash3(@intCast(i), @intCast(d), 0x5EED)) - 1);
                    const slope = (c.f[i] - c.f[j]) / len * scale;
                    if (slope > best_slope) {
                        best_slope = slope;
                        best = @intCast(j);
                    }
                }
                c.rcv[i] = best;
            }
        }
    }.row);
}

/// Drainage area along single receivers, in cells.
pub fn accumulate(order: []const u32, rcv: []const u32, area: []f32) void {
    @memset(area, 1);
    var k = order.len;
    while (k > 0) {
        k -= 1;
        const i = order[k];
        if (rcv[i] != i) area[rcv[i]] += area[i];
    }
}

/// Drainage area in cells with flow split over all lower neighbours by the square of the slope
/// (multiple flow direction), which spreads water over hollows instead of lines.
pub fn accumulateSpread(order: []const u32, filled: []const f32, n: usize, area: []f32) void {
    @memset(area, 1);
    var k = order.len;
    while (k > 0) {
        k -= 1;
        const i = order[k];
        const x: i32 = @intCast(i % n);
        const z: i32 = @intCast(i / n);
        var weights: [8]f32 = @splat(0);
        var total: f32 = 0;
        for (offsets, lengths, 0..) |o, len, d| {
            const nx = x + o[0];
            const nz = z + o[1];
            if (nx < 0 or nz < 0 or nx >= n or nz >= n) continue;
            const j: usize = @intCast(nz * @as(i32, @intCast(n)) + nx);
            const slope = (filled[i] - filled[j]) / len;
            if (slope > 0) {
                weights[d] = slope * slope;
                total += weights[d];
            }
        }
        if (total == 0) continue;
        for (offsets, weights) |o, w| if (w > 0) {
            const j: usize = @intCast((z + o[1]) * @as(i32, @intCast(n)) + x + o[0]);
            area[j] += area[i] * (w / total);
        };
    }
}

test fill {
    // A bowl drains over its lowest rim cell; every cell ends with a lower neighbour or on the border.
    const n = 5;
    var h: [n * n]f32 = @splat(10);
    h[12] = 1;
    h[2] = 5;
    var f: [n * n]f32 = undefined;
    var order: [n * n]u32 = undefined;
    try fill(std.testing.allocator, &h, n, &f, &order);
    try std.testing.expect(f[12] > 10 and f[12] < 10.01);
    var rcv: [n * n]u32 = undefined;
    receivers(&f, n, 0, &rcv);
    var area: [n * n]f32 = undefined;
    accumulate(&order, &rcv, &area);
    try std.testing.expect(rcv[12] != 12);
}
