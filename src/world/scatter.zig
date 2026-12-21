//! Deterministic surface detail. Each layer reuses a square ring of fixed-size
//! instance slots. Translating by one tile replaces only the entering strip.
const std = @import("std");
const Ground = @import("world_format").Ground;
const water = @import("../render/water.zig");
const Instance = @import("../render/shared.zig").Instance;

const side = 9;
const metres = 8;
pub const Rule = struct {
    /// Candidate groups per 8 m square at full density.
    groups: u16,
    copies: u8 = 1,
    radius: f32 = 0.75,
    scale: f32 = 1,
    sink: f32 = 0,
    max_slope: f32 = 0.55,
    align_normal: bool = false,
    seed: u32,

    pub fn capacity(rule: Rule) usize {
        return @as(usize, rule.groups) * rule.copies * side * side;
    }
};

const Tile = [2]i32;
pub const Layer = struct {
    rule: Rule,
    mask: []const u8,
    start: usize,
    center: ?Tile = null,

    pub fn update(layer: *Layer, ground: Ground, n: usize, eye: @Vector(3, f32), renderer: anytype) void {
        const center: Tile = .{ @intFromFloat(@floor(eye[0] / metres)), @intFromFloat(@floor(eye[2] / metres)) };
        if (layer.center) |old| if (std.meta.eql(old, center)) return;
        const count = @as(usize, layer.rule.groups) * layer.rule.copies;
        for (0..side) |row| for (0..side) |col| {
            const x = center[0] + @as(i32, @intCast(col)) - side / 2;
            const z = center[1] + @as(i32, @intCast(row)) - side / 2;
            if (layer.center) |old| {
                if (@abs(x - old[0]) <= side / 2 and @abs(z - old[1]) <= side / 2) continue;
            }
            const slot: usize = @intCast(@mod(z, side) * side + @mod(x, side));
            const first = layer.start + slot * count;
            const batch = renderer.baked_instances.items[first..][0..count];
            layer.fill(ground, n, .{ x, z }, batch, if (renderer.water) |*w| &w.levels else null);
            if (!renderer.stale) renderer.device.writeBuffer(renderer.stream.?.instances, first * @sizeOf(Instance), std.mem.sliceAsBytes(batch));
        };
        layer.center = center;
        renderer.cascades.invalidate();
        renderer.clipmap.invalidate();
    }

    fn fill(layer: Layer, ground: Ground, n: usize, tile: Tile, batch: []Instance, levels: ?*const water.Levels) void {
        const rule = layer.rule;
        var prng = std.Random.DefaultPrng.init(@as(u64, @bitCast(tile)) ^ (@as(u64, rule.seed) *% 0x9e3779b97f4a7c15));
        const rng = prng.random();
        @memset(batch, .{ .position = @splat(0), .scale = 0, .rotation = .{ 0, 0, 0, 1 } });
        const size = @as(f32, @floatFromInt(ground.n)) * ground.spacing;
        const inv = @as(f32, @floatFromInt(n)) / size;
        var used: usize = 0;
        for (0..rule.groups) |_| {
            const cx = (@as(f32, @floatFromInt(tile[0])) + rng.float(f32)) * metres;
            const cz = (@as(f32, @floatFromInt(tile[1])) + rng.float(f32)) * metres;
            const threshold = rng.float(f32) * 255;
            for (0..rule.copies) |_| {
                const x = cx + (2 * rng.float(f32) - 1) * rule.radius;
                const z = cz + (2 * rng.float(f32) - 1) * rule.radius;
                const u = (x - ground.origin) * inv;
                const v = (z - ground.origin) * inv;
                const end: f32 = @floatFromInt(n);
                if (u < 0 or v < 0 or u >= end or v >= end) continue;
                const i = @min(@as(usize, @intFromFloat(@round(u))), n - 1);
                const j = @min(@as(usize, @intFromFloat(@round(v))), n - 1);
                if (threshold >= @as(f32, @floatFromInt(layer.mask[j * n + i])) or ground.slope(x, z) > rule.max_slope) continue;
                const scale = rule.scale * (0.62 + rng.float(f32) * 0.83);
                batch[used] = placed(ground, x, z, scale, rng.float(f32) * std.math.tau, rule.sink * scale, rule.align_normal);
                // Test the final root against the ribbon after scattering. Use the
                // same conservative level as grass, including shallow side channels.
                if (levels) |map| {
                    const key = [2]i32{ @intFromFloat(@floor(x / water.level_side)), @intFromFloat(@floor(z / water.level_side)) };
                    if (map.get(key)) |level| if (batch[used].position[1] <= level) {
                        batch[used].scale = 0;
                        continue;
                    };
                }
                used += 1;
            }
        }
    }
};

pub fn placed(ground: Ground, x: f32, z: f32, scale: f32, angle: f32, sink: f32, align_normal: bool) Instance {
    const n = if (align_normal) ground.normal(x, z) else [3]f32{ 0, 1, 0 };
    const norm = @sqrt(2 * (1 + n[1]));
    const tx = n[2] / norm;
    const tz = -n[0] / norm;
    const c = @cos(angle / 2);
    const s = @sin(angle / 2);
    return .{ .position = .{ x, ground.triangleHeight(x, z) - sink, z }, .scale = scale, .rotation = .{ c * tx - s * tz, s * norm / 2, c * tz + s * tx, c * norm / 2 } };
}

test "scatter is repeatable at negative coordinates and clears excluded tiles" {
    var h: [16]f32 = @splat(2);
    const g: Ground = .{ .n = 4, .h = &h, .origin = -16, .spacing = 8 };
    var layer: Layer = .{ .start = 0, .rule = .{ .groups = 4, .copies = 2, .seed = 42, .align_normal = true }, .mask = &@as([4]u8, @splat(255)) };
    var a: [8]Instance = undefined;
    var b: [8]Instance = undefined;
    layer.fill(g, 2, .{ -1, -1 }, &a, null);
    layer.fill(g, 2, .{ -1, -1 }, &b, null);
    try std.testing.expectEqualSlices(Instance, &a, &b);
    for (a) |i| try std.testing.expect(i.scale > 0 and i.position[1] == 2);
    var levels: water.Levels = .empty;
    defer levels.deinit(std.testing.allocator);
    for (a) |i| {
        const p = i.position;
        try levels.put(std.testing.allocator, .{ @intFromFloat(@floor(p[0] / water.level_side)), @intFromFloat(@floor(p[2] / water.level_side)) }, 2);
    }
    layer.fill(g, 2, .{ -1, -1 }, &b, &levels);
    for (b) |i| try std.testing.expect(i.scale == 0);
    layer.mask = &@as([4]u8, @splat(0));
    layer.fill(g, 2, .{ -1, -1 }, &a, null);
    for (a) |i| try std.testing.expect(i.scale == 0);
}
