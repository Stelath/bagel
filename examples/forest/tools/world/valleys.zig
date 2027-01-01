const std = @import("std");
const flow = @import("flow.zig");
const noise = @import("noise.zig");
const pool = @import("pool.zig");

pub const none = std.math.maxInt(u32);

pub const Params = struct {
    channel_area: f32 = 0.5e6,
    width: [2]f32 = .{ 4, 9 },
    max_width: f32 = 60,
    blend: f32 = 20,
    blend_scale: f32 = 0.8,
    lift: f32 = 0.4,
    rise: f32 = 0.025,
};

pub fn channels(order: []const u32, rcv: []const u32, area: []const f32, n: usize, spacing: f32, p: Params, chan: []u32, dist: []f32) void {
    const min_cells = p.channel_area / (spacing * spacing);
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

pub fn flatten(h: []f32, base: []const f32, chan: []const u32, dist: []const f32, area: []const f32, n: usize, spacing: f32, p: Params) void {
    const Ctx = struct { h: []f32, base: []const f32, chan: []const u32, dist: []const f32, area: []const f32, n: usize, cell_area: f32, p: Params };
    pool.forRows(n, Ctx{ .h = h, .base = base, .chan = chan, .dist = dist, .area = area, .n = n, .cell_area = spacing * spacing, .p = p }, struct {
        fn row(c: Ctx, z: usize) void {
            for (z * c.n..(z + 1) * c.n) |i| {
                const ch = c.chan[i];
                if (ch == none) continue;
                const a = c.area[ch] * c.cell_area;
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
    try std.testing.expectEqual(@as(u32, 2 * n + 1), chan[2 * n + 2]);
    try std.testing.expectEqual(@as(f32, 1), dist[2 * n + 2]);
    try std.testing.expectEqual(@as(f32, 3), dist[2 * n + 4]);
    try std.testing.expectEqual(none, chan[2 * n + 5]);
}
