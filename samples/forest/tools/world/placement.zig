//! Instances drawn from the density maps: blue-noise candidates per kind, thinned by density, each
//! given a height from the ground, a scale and a turn about the vertical.

const std = @import("std");
const noise = @import("noise.zig");
const poisson = @import("poisson.zig");
const Ground = @import("ground.zig").Ground;
const density = @import("density.zig");

/// The kinds this generator places. Files name them (the index file's kind list) instead of numbering a shared enum.
pub const Kind = enum(u8) { broadleaf, conifer, shrub, rock };
pub const kind_count = std.enums.values(Kind).len;

/// 32 bytes, the region file's record (src/world/format.zig).
pub const Instance = @import("world_format").Instance;

pub const Rule = struct {
    /// Minimum distance to another instance of the same layer, in metres.
    radius: f32,
    /// Steepest ground allowed, as rise over run.
    max_slope: f32,
    /// Distance kept from the water's edge, in metres.
    water: f32,
};

pub const rules = std.enums.EnumArray(Kind, Rule).init(.{
    .broadleaf = .{ .radius = 3.6, .max_slope = 0.577, .water = 1.5 }, // 30 degrees
    .conifer = .{ .radius = 3.6, .max_slope = 0.700, .water = 1.5 }, // 35 degrees
    .shrub = .{ .radius = 2.4, .max_slope = 0.700, .water = 0.6 }, // 35 degrees
    .rock = .{ .radius = 2.5, .max_slope = 1.192, .water = 0.3 }, // 50 degrees
});

/// Trees in the full 8 km world; a smaller world gets the same number per square kilometre.
pub const full_tree_count = 1_000_000;
pub const full_size = 8192;
const passes = 8;

pub fn treeCount(size: f32) usize {
    const share = (size / full_size) * (size / full_size);
    return @intFromFloat(@round(full_tree_count * share));
}

pub const Maps = struct {
    m: usize,
    spacing: f32,
    /// World position of texel (0, 0).
    origin: f32,
    maps: [density.kinds.len][]const u8,

    /// Bilinear density in [0, 1] at a point in world coordinates.
    pub fn at(s: Maps, kind: density.Kind, x: f32, z: f32) f32 {
        const map = s.maps[@backingInt(kind)];
        const max: f32 = @floatFromInt(s.m - 1);
        const fx = std.math.clamp((x - s.origin) / s.spacing, 0, max);
        const fz = std.math.clamp((z - s.origin) / s.spacing, 0, max);
        const ix: usize = @min(@as(usize, @intFromFloat(fx)), s.m - 2);
        const iz: usize = @min(@as(usize, @intFromFloat(fz)), s.m - 2);
        const tx = fx - @as(f32, @floatFromInt(ix));
        const tz = fz - @as(f32, @floatFromInt(iz));
        const i = iz * s.m + ix;
        const v00: f32 = @floatFromInt(map[i]);
        const v10: f32 = @floatFromInt(map[i + 1]);
        const v01: f32 = @floatFromInt(map[i + s.m]);
        const v11: f32 = @floatFromInt(map[i + s.m + 1]);
        const a = v00 + (v10 - v00) * tx;
        const b = v01 + (v11 - v01) * tx;
        return (a + (b - a) * tz) * (1.0 / 255.0);
    }
};

pub const World = struct {
    size: f32,
    seed: u32,
    ground: Ground,
    water: @import("stream.zig").Index,
    maps: Maps,
    trees: usize,

    fn allowed(w: World, kind: Kind, x: f32, z: f32) bool {
        const r = rules.get(kind);
        return w.ground.slope(x, z) <= r.max_slope and w.water.edge(x, z) >= r.water;
    }
};

const Avoid = struct { w: World, trees: poisson.Layer, shrubs: ?poisson.Layer = null };

pub const Placed = struct {
    kinds: []Kind,
    instances: []Instance,
    tree_candidates: usize,
    /// The density-scaled key the last kept tree had; above 1 means every candidate in full forest was kept.
    tree_threshold: f32,

    pub fn deinit(p: Placed, gpa: std.mem.Allocator) void {
        gpa.free(p.kinds);
        gpa.free(p.instances);
    }
};

pub fn place(gpa: std.mem.Allocator, w: World) !Placed {
    var kinds: std.ArrayList(Kind) = .empty;
    errdefer kinds.deinit(gpa);
    var instances: std.ArrayList(Instance) = .empty;
    errdefer instances.deinit(gpa);

    // Trees are one layer so trunks of both kinds keep their spacing; the kind is chosen afterwards.
    const trees = try poisson.sample(gpa, -w.size / 2, w.size, rules.get(.broadleaf).radius, w.seed +% 1, passes, w, struct {
        fn f(c: World, x: f32, z: f32) bool {
            return c.maps.at(.broadleaf, x, z) + c.maps.at(.conifer, x, z) > 0 and c.allowed(.conifer, x, z);
        }
    }.f);
    defer trees.deinit(gpa);
    const stats = try selectTrees(gpa, w, trees, &kinds, &instances);

    const shrubs = try poisson.sample(gpa, -w.size / 2, w.size, rules.get(.shrub).radius, w.seed +% 2, passes, Avoid{ .w = w, .trees = trees }, struct {
        fn f(c: Avoid, x: f32, z: f32) bool {
            return c.w.maps.at(.shrub, x, z) > 0 and c.w.allowed(.shrub, x, z) and c.trees.clear(x, z, 1.5);
        }
    }.f);
    defer shrubs.deinit(gpa);
    try thin(gpa, w, shrubs, .shrub, &kinds, &instances);

    const rocks = try poisson.sample(gpa, -w.size / 2, w.size, rules.get(.rock).radius, w.seed +% 3, passes, Avoid{ .w = w, .trees = trees, .shrubs = shrubs }, struct {
        fn f(c: Avoid, x: f32, z: f32) bool {
            return c.w.maps.at(.rock, x, z) > 0 and c.w.allowed(.rock, x, z) and c.trees.clear(x, z, 2.0) and c.shrubs.?.clear(x, z, 1.2);
        }
    }.f);
    defer rocks.deinit(gpa);
    try thin(gpa, w, rocks, .rock, &kinds, &instances);

    return .{ .kinds = try kinds.toOwnedSlice(gpa), .instances = try instances.toOwnedSlice(gpa), .tree_candidates = stats[0], .tree_threshold = stats[1] };
}

/// Keeps exactly `w.trees` candidates: each gets the key u / density for a uniform u, and the
/// smallest keys win, which is thinning by density with the threshold chosen to hit the count.
/// Unkept candidates are emptied from the layer so later layers only avoid real trunks.
fn selectTrees(gpa: std.mem.Allocator, w: World, trees: poisson.Layer, kinds: *std.ArrayList(Kind), out: *std.ArrayList(Instance)) !struct { usize, f32 } {
    var keys: std.ArrayList(u64) = .empty;
    defer keys.deinit(gpa);
    for (trees.points, 0..) |p, i| if (p[0] != poisson.empty) {
        const d = w.maps.at(.broadleaf, p[0], p[1]) + w.maps.at(.conifer, p[0], p[1]);
        const k: f32 = noise.unit(noise.hash3(@intCast(i), 77, w.seed)) / d;
        try keys.append(gpa, @as(u64, @as(u32, @bitCast(k))) << 32 | i);
    };
    if (keys.items.len < w.trees) return error.NotEnoughRoomForTrees;
    std.mem.sortUnstable(u64, keys.items, {}, std.sort.asc(u64));
    const threshold: f32 = @bitCast(@as(u32, @intCast(keys.items[w.trees - 1] >> 32)));
    for (keys.items[w.trees..]) |k| trees.points[@as(u32, @truncate(k))] = .{ poisson.empty, poisson.empty };
    for (trees.points, 0..) |p, i| if (p[0] != poisson.empty) {
        const b = w.maps.at(.broadleaf, p[0], p[1]);
        const c = w.maps.at(.conifer, p[0], p[1]);
        const h = noise.hash3(@intCast(i), 78, w.seed);
        var kind: Kind = if (noise.unit(h) * (b + c) < c) .conifer else .broadleaf;
        // Broadleaf trees give way to conifers on ground too steep for them.
        if (kind == .broadleaf and w.ground.slope(p[0], p[1]) > rules.get(.broadleaf).max_slope) kind = .conifer;
        // Trees standing alone grow broader and taller than those crowded in the forest.
        const alone = 1 - std.math.clamp((b + c) * 3, 0, 1);
        try kinds.append(gpa, kind);
        try out.append(gpa, instance(w, p, i, 1 + 0.35 * alone, 0.6, 79));
    };
    return .{ keys.items.len, threshold };
}

/// Keeps each candidate with probability equal to the density at it.
fn thin(gpa: std.mem.Allocator, w: World, layer: poisson.Layer, kind: Kind, kinds: *std.ArrayList(Kind), out: *std.ArrayList(Instance)) !void {
    const dk: density.Kind = if (kind == .shrub) .shrub else .rock;
    for (layer.points, 0..) |p, i| if (p[0] != poisson.empty) {
        const h = noise.hash3(@intCast(i), 90 + @as(u32, @backingInt(kind)), w.seed);
        if (noise.unit(h) >= w.maps.at(dk, p[0], p[1])) continue;
        try kinds.append(gpa, kind);
        // Rocks vary far more in size than plants: a few boulders among many stones.
        const inst = if (kind == .rock) rock: {
            var r = instance(w, p, i, 1, 0, 100);
            const u = noise.unit(noise.hash3(@intCast(i), 101, w.seed));
            r.scale = 0.4 + 1.8 * u * u * u;
            break :rock r;
        } else instance(w, p, i, 1, 0.9, 102);
        try out.append(gpa, inst);
    };
}

fn instance(w: World, p: [2]f32, index: usize, base: f32, spread: f32, salt: u32) Instance {
    var h = noise.hash3(@intCast(index), salt, w.seed);
    var sum: f32 = 0;
    for (0..3) |_| {
        h = noise.mix(h +% 0x9E3779B9);
        sum += noise.unit(h);
    }
    // Sum of three uniforms: close to a bell curve, standard deviation about 0.17 * spread.
    const scale = base * (1 + spread * (sum / 3 - 0.5));
    // A turn about Y from a point in the unit disc, so no trigonometry is needed.
    var a: f32 = 0;
    var b: f32 = 0;
    var r2: f32 = 0;
    while (r2 < 0.01 or r2 > 1) {
        h = noise.mix(h +% 0x9E3779B9);
        a = noise.unit(h) * 2 - 1;
        h = noise.mix(h +% 0x9E3779B9);
        b = noise.unit(h) * 2 - 1;
        r2 = a * a + b * b;
    }
    const len = @sqrt(r2);
    return .{ .position = .{ p[0], w.ground.height(p[0], p[1]), p[1] }, .scale = scale, .rotation = .{ 0, b / len, 0, a / len } };
}
