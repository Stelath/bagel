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
    return standing(.{ x, ground.triangleHeight(x, z) - sink, z }, if (align_normal) ground.normal(x, z) else .{ 0, 1, 0 }, scale, angle);
}

fn standing(at: [3]f32, n: [3]f32, scale: f32, angle: f32) Instance {
    const norm = @sqrt(2 * (1 + n[1]));
    const tx = n[2] / norm;
    const tz = -n[0] / norm;
    const c = @cos(angle / 2);
    const s = @sin(angle / 2);
    return .{ .position = at, .scale = scale, .rotation = .{ c * tx - s * tz, s * norm / 2, c * tz + s * tx, c * norm / 2 } };
}

/// A place, as something that might grow there finds it.
pub const Site = struct {
    x: f32,
    y: f32,
    z: f32,
    /// Rise over run.
    slope: f32,
    /// From -1 on a hump to 1 in a hollow, where leaves and water gather; 0 on any even slope.
    hollow: f32,
    /// The share of the sky's light that the kinds before leave it.
    light: f32,
    /// Metres to the foot of the nearest of the kinds before, `far` at the most.
    clear: f32,
    /// -1 to 1, much the same a little way off: things grow in clumps.
    patch: f32,

    pub const far = 4;
};

/// A kind of thing that grows or lies about, for `settle`.
pub const Settler = struct {
    /// Tries on each square metre, and how likely one is to grow at a place, 0 to 1.
    tries: f32 = 0,
    grows: *const fn (Site) f32 = anywhere,
    /// Those put there by hand, which grow whatever the place is like.
    by_hand: []const Instance = &.{},
    /// Metres from one to the next of its kind, at least.
    apart: f32 = 0,
    /// Metres round its middle that it fills, where none of the kinds after it grows.
    foot: f32 = 0,
    /// Metres round its middle that it shades, and how much of the light it takes in the midst of that.
    crown: f32 = 0,
    shade: f32 = 0,
    /// Metres across a clump.
    clump: f32 = 3,
    /// The smallest and the largest. Its foot and its crown grow with it.
    scale: [2]f32 = .{ 0.75, 1.25 },
    /// Metres it sinks into the ground at scale 1, and whether it leans as the ground does.
    sink: f32 = 0,
    lies: bool = false,

    fn anywhere(_: Site) f32 {
        return 1;
    }
};

/// Where each of `kinds` grows between the corners `low` and `high` (x and z) on ground of this `height`. They come in
/// turn: the large ones first, then those that live in their shade, at their feet or in the gaps, as `grows` says of a place.
/// The same seed puts them in the same places. All of its memory is `arena`'s.
pub fn settle(arena: std.mem.Allocator, low: [2]f32, high: [2]f32, context: anytype, comptime height: fn (@TypeOf(context), f32, f32) f32, kinds: []const Settler, seed: u64) ![]const []const Instance {
    const Stood = struct { x: f32, z: f32, foot: f32, crown: f32, kind: usize };
    const Near = struct {
        cells: std.AutoHashMapUnmanaged([2]i32, std.ArrayList(Stood)) = .empty,
        const wide = 2;

        fn home(x: f32, z: f32) [2]i32 {
            return .{ @intFromFloat(@floor(x / wide)), @intFromFloat(@floor(z / wide)) };
        }
        fn add(n: *@This(), a: std.mem.Allocator, k: Settler, kind: usize, i: Instance) !void {
            if (k.foot == 0 and k.crown == 0 and k.apart == 0) return;
            const at = try n.cells.getOrPutValue(a, home(i.position[0], i.position[2]), .empty);
            try at.value_ptr.append(a, .{ .x = i.position[0], .z = i.position[2], .foot = k.foot * i.scale, .crown = k.crown * i.scale, .kind = kind });
        }
    };
    var near: Near = .{};
    const out = try arena.alloc([]const Instance, kinds.len);
    // How far off anything can still matter.
    var reach: f32 = Site.far;
    for (kinds) |k| {
        var largest = k.scale[1];
        for (k.by_hand) |i| largest = @max(largest, i.scale);
        reach = @max(reach, k.apart, k.crown * largest, Site.far + k.foot * largest);
    }
    const cells: i32 = @intFromFloat(@ceil(reach / Near.wide));
    for (kinds, out, 0..) |k, *list, which| {
        var prng: std.Random.DefaultPrng = .init(seed +% @as(u64, which) *% 0x9e3779b97f4a7c15);
        const rng = prng.random();
        const phase = [2]f32{ 100 * rng.float(f32), 100 * rng.float(f32) };
        var found: std.ArrayList(Instance) = .empty;
        try found.appendSlice(arena, k.by_hand);
        for (k.by_hand) |i| try near.add(arena, k, which, i);
        const tries: usize = @intFromFloat(k.tries * (high[0] - low[0]) * (high[1] - low[1]));
        for (0..tries) |_| {
            const x = std.math.lerp(low[0], high[0], rng.float(f32));
            const z = std.math.lerp(low[1], high[1], rng.float(f32));
            const scale = std.math.lerp(k.scale[0], k.scale[1], rng.float(f32));
            const angle = std.math.tau * rng.float(f32);
            const chance = rng.float(f32);
            var light: f32 = 1;
            var clear: f32 = Site.far;
            const home = Near.home(x, z);
            const free = search: for (0..@intCast((2 * cells + 1) * (2 * cells + 1))) |n| {
                const at: i32 = @intCast(n);
                const there = near.cells.get(.{ home[0] + @mod(at, 2 * cells + 1) - cells, home[1] + @divFloor(at, 2 * cells + 1) - cells }) orelse continue;
                for (there.items) |s| {
                    const d = std.math.hypot(s.x - x, s.z - z);
                    if (s.kind == which) {
                        if (d < k.apart) break :search false;
                        continue;
                    }
                    if (s.foot > 0) clear = @min(clear, d - s.foot);
                    if (d < s.crown) light *= 1 - kinds[s.kind].shade * (1 - d * d / (s.crown * s.crown));
                }
            } else true;
            if (!free or clear < 0) continue;

            const y = height(context, x, z);
            const e = 0.75;
            const sides = [4]f32{ height(context, x - e, z), height(context, x + e, z), height(context, x, z - e), height(context, x, z + e) };
            const dx = (sides[1] - sides[0]) / (2 * e);
            const dz = (sides[3] - sides[2]) / (2 * e);
            const about = (sides[0] + sides[1] + sides[2] + sides[3]) / 4;
            const u = x * std.math.tau / (2 * k.clump) + phase[0];
            const v = z * std.math.tau / (2 * k.clump) + phase[1];
            const likely = k.grows(.{
                .x = x,
                .y = y,
                .z = z,
                .slope = std.math.hypot(dx, dz),
                .hollow = std.math.clamp(5 * (about - y) / e, -1, 1),
                .light = light,
                .clear = clear,
                .patch = @sin(u + 1.7 * @sin(0.63 * v)) * @sin(v + 1.3 * @sin(0.71 * u)),
            });
            if (chance >= likely) continue;
            const up = 1 / @sqrt(dx * dx + 1 + dz * dz);
            const one = standing(.{ x, y - k.sink * scale, z }, if (k.lies) .{ -dx * up, up, -dz * up } else .{ 0, 1, 0 }, scale, angle);
            try found.append(arena, one);
            try near.add(arena, k, which, one);
        }
        list.* = found.items;
    }
    return out;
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

test "each kind settles where it finds what it wants, and leaves room to the ones before it" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const ground = struct {
        // A ditch along z in a plain that rises to one side.
        fn height(depth: f32, x: f32, z: f32) f32 {
            return 0.1 * z - depth * @exp(-x * x);
        }
        fn damp(s: Site) f32 {
            return if (s.hollow > 0.3) 1 else 0;
        }
        fn shaded(s: Site) f32 {
            return if (s.light < 0.6) 1 else 0;
        }
        fn beside(s: Site) f32 {
            return if (s.clear < 0.5) 1 else 0;
        }
    };
    const kinds = [_]Settler{
        .{ .tries = 2, .apart = 3, .foot = 0.2, .crown = 2, .shade = 0.9, .by_hand = &.{.{ .position = .{ 5, 0.5, 5 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }} },
        .{ .tries = 5, .grows = ground.damp },
        .{ .tries = 5, .grows = ground.shaded, .lies = true },
        .{ .tries = 5, .grows = ground.beside },
    };
    const found = try settle(arena.allocator(), .{ -10, -10 }, .{ 10, 10 }, @as(f32, 0.5), ground.height, &kinds, 7);
    const again = try settle(arena.allocator(), .{ -10, -10 }, .{ 10, 10 }, @as(f32, 0.5), ground.height, &kinds, 7);
    for (found, again) |a, b| {
        try std.testing.expectEqualSlices(Instance, a, b);
        try std.testing.expect(a.len > 20);
    }
    for (found[0], 0..) |a, i| for (found[0][0..i]) |b| try std.testing.expect(std.math.hypot(a.position[0] - b.position[0], a.position[2] - b.position[2]) >= 3);
    for (found[1]) |a| try std.testing.expect(@abs(a.position[0]) < 1);
    for (found[1..], 0..) |list, kind| for (list) |a| {
        var nearest: f32 = 100;
        for (found[0]) |t| nearest = @min(nearest, std.math.hypot(a.position[0] - t.position[0], a.position[2] - t.position[2]) - 0.2 * t.scale);
        try std.testing.expect(nearest >= 0);
        if (kind == 1) try std.testing.expect(nearest < 2 * 1.25);
        if (kind == 2) try std.testing.expect(nearest < 0.5);
    };
}
