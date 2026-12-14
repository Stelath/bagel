//! Flat floors in every larger valley. Each cell follows its flow path down to the first channel
//! (drainage area above a threshold); the floor is a nearly level band around that channel, wider for
//! larger channels, that blends back into the valley sides. Distance is measured along the flow path, so
//! a floor follows the valley's own shape, and a small side gully only flattens where it meets the floor.

const std = @import("std");
const flow = @import("flow.zig");
const noise = @import("noise.zig");
const pool = @import("pool.zig");

pub const none = std.math.maxInt(u32);

pub const Params = struct {
    /// Drainage area in square metres where a channel, and its floor, begins.
    channel_area: f32 = 0.5e6,
    /// Floor half width is `width[0] + width[1] * sqrt(area in km^2)` metres, at most `max_width`.
    width: [2]f32 = .{ 4, 9 },
    max_width: f32 = 60,
    /// Blend into the valley sides over this many metres plus `blend_scale` times the half width.
    blend: f32 = 20,
    blend_scale: f32 = 0.8,
    /// The floor sits this far above its channel and rises this much per metre away from it.
    lift: f32 = 0.4,
    rise: f32 = 0.025,
};

/// For each cell: the channel cell its flow path reaches first (`none` if it reaches the border
/// first), and the distance along the path in metres. `order` and `rcv` are from flow.fill and
/// flow.receivers, `area` from flow.accumulate in cells.
pub fn channels(order: []const u32, rcv: []const u32, area: []const f32, n: usize, spacing: f32, p: Params, chan: []u32, dist: []f32) void {
    const min_cells = p.channel_area / (spacing * spacing);
    // Lowest first, so every receiver is done before the cells that drain into it.
    for (order) |i| {
        const r = rcv[i];
        if (area[i] >= min_cells) {
            chan[i] = i;
            dist[i] = 0;
        } else if (r == i) {
            chan[i] = none;
            dist[i] = 0;
        } else {
            chan[i] = chan[r];
            const diagonal = (i % n != r % n) and (i / n != r / n);
            dist[i] = dist[r] + if (diagonal) spacing * std.math.sqrt2 else spacing;
        }
    }
}

/// Lowers or raises `h` towards each channel's floor. `base` is the filled surface, whose value at
/// a channel cell is the floor's reference height.
pub fn flatten(h: []f32, base: []const f32, chan: []const u32, dist: []const f32, area: []const f32, n: usize, spacing: f32, p: Params) void {
    const Ctx = struct { h: []f32, base: []const f32, chan: []const u32, dist: []const f32, area: []const f32, n: usize, cell_area: f32, p: Params };
    pool.forRows(n, Ctx{ .h = h, .base = base, .chan = chan, .dist = dist, .area = area, .n = n, .cell_area = spacing * spacing, .p = p }, struct {
        fn row(c: Ctx, z: usize) void {
            for (z * c.n..(z + 1) * c.n) |i| {
                const ch = c.chan[i];
                if (ch == none) continue;
                const a = c.area[ch] * c.cell_area;
                // Floors begin narrow where a channel begins.
                const taper = noise.smoothstep(c.p.channel_area, 3 * c.p.channel_area, a);
                const w = @min(c.p.max_width, c.p.width[0] + c.p.width[1] * @sqrt(a * 1e-6)) * taper;
                const d = c.dist[i];
                const reach = w + c.p.blend + c.p.blend_scale * w;
                if (d >= reach) continue;
                const target = c.base[ch] + c.p.lift + c.p.rise * d;
                const keep = 1 - taper * (1 - noise.smoothstep(w, reach, d));
                c.h[i] = target + (c.h[i] - target) * keep;
            }
        }
    }.row);
}

test channels {
    // A slope falling to the west: every row drains to column 0, which is the border.
    const n = 6;
    var h: [n * n]f32 = undefined;
    for (0..n) |z| for (0..n) |x| {
        h[z * n + x] = @floatFromInt(x * 10 + z);
    };
    var filled: [n * n]f32 = undefined;
    var order: [n * n]u32 = undefined;
    try flow.fill(std.testing.allocator, &h, n, &filled, &order);
    var rcv: [n * n]u32 = undefined;
    flow.receivers(&filled, n, 0, &rcv);
    var area: [n * n]f32 = undefined;
    flow.accumulate(&order, &rcv, &area);
    var chan: [n * n]u32 = undefined;
    var dist: [n * n]f32 = undefined;
    channels(&order, &rcv, &area, n, 1, .{ .channel_area = 3.5 }, &chan, &dist);
    // Row 2 drains west: (1, 2) carries 4 cells of area, so it is a channel, and (2, 2) above it is not.
    try std.testing.expectEqual(@as(u32, 2 * n + 1), chan[2 * n + 2]);
    try std.testing.expectEqual(@as(f32, 1), dist[2 * n + 2]);
    try std.testing.expectEqual(@as(f32, 3), dist[2 * n + 4]);
    // The east border drains to itself and reaches no channel.
    try std.testing.expectEqual(none, chan[2 * n + 5]);
}
