const std = @import("std");
const noise = @import("noise.zig");
const poisson = @import("poisson.zig");
const Ground = @import("ground.zig").Ground;
const site = @import("reserve.zig");
const overlook = @import("overlook.zig");
const density = @import("density.zig");

pub const Kind = enum(u8) {
    broadleaf,
    conifer,
    shrub,
    rock,
    fern,
    stump,
    beech,
    birch,
    pasture_oak,
    field_beech,
    alder,
    dome_tree,
    layered_tree,
    airy_tree,
    bush_tree,
    tall_tree,
    tall_tree_light,
    tall_tree_dark,
    broadleaf_2,
    broadleaf_3,
    broadleaf_4,

    pub const open = [_]Kind{ .broadleaf, .broadleaf_2, .broadleaf_3, .broadleaf_4 };

    pub fn isTree(kind: Kind) bool {
        return kind == .broadleaf or kind == .conifer or kind == .beech or kind == .birch or kind == .pasture_oak or kind == .field_beech or
            kind == .alder or kind == .dome_tree or kind == .layered_tree or kind == .airy_tree or kind == .bush_tree or
            kind == .tall_tree or kind == .tall_tree_light or kind == .tall_tree_dark or
            kind == .broadleaf_2 or kind == .broadleaf_3 or kind == .broadleaf_4;
    }
};
pub const kind_count = std.enums.values(Kind).len;

pub const Instance = @import("world_format").Instance;

pub const Rule = struct {
    radius: f32,
    max_slope: f32,
    water: f32,
};

pub const rules = std.enums.EnumArray(Kind, Rule).init(.{
    .birch = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .dome_tree = .{ .radius = 3.2, .max_slope = 0.7, .water = 1.5 },
    .bush_tree = .{ .radius = 3.2, .max_slope = 0.7, .water = 1.5 },
    .tall_tree = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .tall_tree_light = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .tall_tree_dark = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .layered_tree = .{ .radius = 3.2, .max_slope = 0.7, .water = 1.5 },
    .airy_tree = .{ .radius = 3.2, .max_slope = 0.7, .water = 1.5 },
    .field_beech = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .alder = .{ .radius = 3.2, .max_slope = 0.9, .water = 1.5 },
    .pasture_oak = .{ .radius = 9, .max_slope = 0.577, .water = 1.5 },
    .beech = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .broadleaf = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .broadleaf_2 = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .broadleaf_3 = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .broadleaf_4 = .{ .radius = 3.2, .max_slope = 0.577, .water = 1.5 },
    .conifer = .{ .radius = 3.2, .max_slope = 0.700, .water = 1.5 },
    .shrub = .{ .radius = 2.4, .max_slope = 0.700, .water = 0.6 },
    .fern = .{ .radius = 1, .max_slope = 0.7, .water = 0.6 },
    .stump = .{ .radius = 1, .max_slope = 0.7, .water = 0.6 },
    .rock = .{ .radius = 2.5, .max_slope = 1.192, .water = 0.3 },
});

pub const full_tree_count = 1_000_000;
pub const full_size = 8192;

pub const reference_tree_count = 530_000;

pub fn treeCount(size: f32) usize {
    const share = (size / full_size) * (size / full_size);
    return @intFromFloat(@round(full_tree_count * share));
}

pub const Maps = struct {
    m: usize,
    spacing: f32,
    origin: f32,
    maps: [density.kinds.len][]const u8,
    gravel: []const u8,

    pub fn at(s: Maps, kind: density.Kind, x: f32, z: f32) f32 {
        return s.sample(s.maps[@backingInt(kind)], x, z);
    }

    fn sample(s: Maps, map: []const u8, x: f32, z: f32) f32 {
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

pub fn onBankSoil(maps: Maps, kind: Kind, x: f32, z: f32, edge: f32) bool {
    if (kind == .rock or edge >= 10) return true;
    const margin: f32 = if (kind.isTree()) 4.4 else 3.15;
    return edge >= margin and maps.sample(maps.gravel, x, z) < 0.12;
}

pub const World = struct {
    size: f32,
    seed: u32,
    ground: Ground,
    water: @import("stream.zig").Index,
    maps: Maps,
    trees: usize,
    mixed: bool = false,
    tall: bool = false,
    reference: bool = false,

    fn allowed(w: World, kind: Kind, x: f32, z: f32) bool {
        const r = rules.get(kind);
        if (w.reference and (site.reserved(x, z, kind.isTree()) or (kind.isTree() and overlook.reserved(x, z)))) return false;
        if (density.path(w.size, w.seed, x, z) > 0.2) return false;
        const edge = w.water.edge(x, z);
        return w.ground.slope(x, z) <= r.max_slope and edge >= r.water and (!w.reference or onBankSoil(w.maps, kind, x, z, edge));
    }
};

const Avoid = struct { w: World, trees: poisson.Layer, shrubs: ?poisson.Layer = null };

pub const Placed = struct {
    kinds: []Kind,
    instances: []Instance,
    tree_candidates: usize,
    tree_threshold: f32,

    pub fn deinit(p: Placed, gpa: std.mem.Allocator) void {
        gpa.free(p.kinds);
        gpa.free(p.instances);
    }
};

const tree_candidates = 0.25;
const shrub_candidates = 0.12;
const rock_candidates = 0.5;

pub fn place(gpa: std.mem.Allocator, w: World) !Placed {
    var kinds: std.ArrayList(Kind) = .empty;
    errdefer kinds.deinit(gpa);
    var instances: std.ArrayList(Instance) = .empty;
    errdefer instances.deinit(gpa);

    const trees = try poisson.sample(gpa, -w.size / 2, w.size, 7, tree_candidates, w.seed +% 1, w, struct {
        fn f(c: World, h: u32, x: f32, z: f32) f32 {
            if (!(c.maps.at(.broadleaf, x, z) + c.maps.at(.conifer, x, z) > 0 and c.allowed(if (closed(c, x, z) > 0.5) .alder else .conifer, x, z))) return 0;
            const scale = treeScale(c, h, x, z);
            return std.math.lerp(rules.get(.broadleaf).radius / 2 * scale, @min(3.5, 3.9 * scale), closed(c, x, z));
        }
    }.f);
    defer trees.deinit(gpa);
    var natural = w;
    if (w.reference) {
        if (w.trees <= site.oaks.len + overlook.trees.len) return error.BadTreeCount;
        natural.trees -= site.oaks.len + overlook.trees.len;
    }
    const stats = try selectTrees(gpa, natural, trees, &kinds, &instances);
    if (w.reference) {
        for (site.oaks, 0..) |oak, j| {
            try kinds.append(gpa, .pasture_oak);
            try instances.append(gpa, instance(w, try footing(w, .pasture_oak, .{ oak.x, oak.z }), noise.mix(@intCast(j + 77)), oak.scale, 0.02));
        }
        for (overlook.trees, 0..) |t, j| {
            try kinds.append(gpa, t.kind);
            try instances.append(gpa, instance(w, try footing(w, t.kind, t.site.at(t.a, t.r)), noise.mix(@intCast(j + 177)), t.scale, 0.02));
        }
    }

    const shrubs = try poisson.sample(gpa, -w.size / 2, w.size, 4, shrub_candidates, w.seed +% 2, Avoid{ .w = w, .trees = trees }, struct {
        fn f(c: Avoid, h: u32, x: f32, z: f32) f32 {
            if (!(c.w.maps.at(.shrub, x, z) > 0 and c.w.allowed(.shrub, x, z) and c.trees.clear(x, z, 1.5))) return 0;
            return rules.get(.shrub).radius / 2 * shrubScale(h);
        }
    }.f);
    defer shrubs.deinit(gpa);
    try thin(gpa, w, shrubs, .shrub, 2, &kinds, &instances);

    const rocks = try poisson.sample(gpa, -w.size / 2, w.size, 6, rock_candidates, w.seed +% 3, Avoid{ .w = w, .trees = trees, .shrubs = shrubs }, struct {
        fn f(c: Avoid, h: u32, x: f32, z: f32) f32 {
            if (!(c.w.maps.at(.rock, x, z) > 0 and c.w.allowed(.rock, x, z) and c.trees.clear(x, z, 2.0) and c.shrubs.?.clear(x, z, 1.2))) return 0;
            return rules.get(.rock).radius / 2 * (0.6 + 0.4 * rockScale(h));
        }
    }.f);
    defer rocks.deinit(gpa);
    try thin(gpa, w, rocks, .rock, 1, &kinds, &instances);

    return .{ .kinds = try kinds.toOwnedSlice(gpa), .instances = try instances.toOwnedSlice(gpa), .tree_candidates = stats[0], .tree_threshold = stats[1] };
}

fn footing(w: World, kind: Kind, at: [2]f32) ![2]f32 {
    const rule = rules.get(kind);
    var pos = at;
    var best: f32 = std.math.inf(f32);
    for (0..9) |a| for (0..9) |b| {
        const dx = @as(f32, @floatFromInt(a)) - 4;
        const dz = @as(f32, @floatFromInt(b)) - 4;
        const d2 = dx * dx + dz * dz;
        const x = at[0] + dx;
        const z = at[1] + dz;
        const edge = w.water.edge(x, z);
        if (d2 >= best or d2 > 16 or w.ground.slope(x, z) > rule.max_slope or edge < rule.water or !onBankSoil(w.maps, kind, x, z, edge) or density.path(w.size, w.seed, x, z) > 0.2) continue;
        best = d2;
        pos = .{ x, z };
    };
    if (!std.math.isFinite(best)) {
        std.log.err("no level ground for the {t} at {any}", .{ kind, at });
        return error.NoTreeSite;
    }
    return pos;
}

fn thin(gpa: std.mem.Allocator, w: World, layer: poisson.Layer, kind: Kind, gain: f32, kinds: *std.ArrayList(Kind), list: *std.ArrayList(Instance)) !void {
    for (layer.points, layer.hash) |*p, h| if (p[0] != poisson.empty) {
        if (noise.unit(noise.mix(h +% 90)) >= gain * w.maps.at(if (kind == .shrub) .shrub else .rock, p[0], p[1])) {
            p.* = .{ poisson.empty, poisson.empty };
            continue;
        }
        if (kind == .shrub) {
            const u = noise.unit(noise.mix(h +% 91));
            const forest = w.maps.at(.broadleaf, p[0], p[1]) + w.maps.at(.conifer, p[0], p[1]);
            const bank = w.water.edge(p[0], p[1]) < 12;
            if (w.reference and site.weight(p[0], p[1]) > 0.5 and !bank and forest > 0.2 and u > 0.34) {
                const size = if (u < 0.77) 0.24 + 0.44 * noise.unit(h) else shrubScale(h);
                try kinds.append(gpa, .shrub);
                try list.append(gpa, instance(w, p.*, h, size, 0.06));
                continue;
            }
            const detail: Kind = if (u < 0.07 and forest > 0.2) .stump else if (u < @as(f32, if (bank) 0.65 else 0.28)) .fern else .shrub;
            if (detail != .shrub) {
                try kinds.append(gpa, detail);
                try list.append(gpa, instance(w, p.*, h, 0.7 + 0.65 * noise.unit(noise.mix(h +% 92)), 0.04));
                continue;
            }
        }
        try kinds.append(gpa, kind);
        var prop = if (kind == .shrub) instance(w, p.*, h, shrubScale(h), 0.07) else instance(w, p.*, h, rockScale(h), 0);
        if (w.reference and site.mask(p[0], p[1]) > 0 and w.water.edge(p[0], p[1]) < 12) {
            const exposure = noise.unit(noise.mix(h +% 213));
            prop.scale *= if (kind == .rock) 0.29 + 0.71 * exposure * exposure else 0.38 + 0.57 * exposure;
        }
        if (w.reference and kind == .rock and overlook.gravel(p[0], p[1]) > 0) prop.scale *= 0.3;
        try list.append(gpa, prop);
    };
}

fn closed(w: World, x: f32, z: f32) f32 {
    return if (w.reference) 1 - @max(site.weight(x, z), site.rimWeight(x, z)) else 0;
}

fn standing(h: u32) f32 {
    const u = noise.unit(noise.mix(h +% 81));
    return if (noise.unit(noise.mix(h +% 82)) < 0.04) 1.3 + 0.25 * u else 0.8 + 0.6 * u * @sqrt(u);
}

/// Older stands hold larger trees and so fewer (Yoda et al. 1963).
fn treeScale(w: World, h: u32, x: f32, z: f32) f32 {
    const stand = 1 + 0.25 * noise.fbm(x / 60, z / 60, w.seed +% 500, 3, 0.5);
    const u = noise.unit(noise.mix(h +% 81));
    const own = standing(h);
    const density_here = w.maps.at(.broadleaf, x, z) + w.maps.at(.conifer, x, z);
    const alone = 1 - std.math.clamp(density_here * 3, 0, 1);
    const wood = closed(w, x, z);
    if (wood > 0.5) {
        const young = std.math.lerp(0.5, 1.0, noise.smoothstep(0.35, 0.95, density_here));
        const size = if (noise.unit(noise.mix(h +% 82)) < 0.06) 1.2 + 0.25 * u else 0.5 + 0.62 * u;
        return @min(1.9, stand * size * young * overlook.growth(x, z));
    }
    if (w.reference and site.rimWeight(x, z) > 0 and density_here < 0.53) {
        const sapling = noise.smoothstep(0.53, 0.08, density_here) * site.rimWeight(x, z);
        return @min(1.9, stand * own * std.math.lerp(1.0, 0.38 + 0.34 * u, sapling));
    }
    return @min(1.9, stand * own * (1 + 0.35 * alone));
}

fn canopy(w: World, x: f32, z: f32) f32 {
    return 1 - 0.9 * noise.smoothstep(0.25, 0.45, noise.fbm(x / 35, z / 35, w.seed +% 600, 2, 0.5));
}

fn shrubScale(h: u32) f32 {
    var g = h;
    var sum: f32 = 0;
    for (0..3) |_| {
        g = noise.mix(g +% 0x9E3779B9);
        sum += noise.unit(g);
    }
    return 1 + 0.9 * (sum / 3 - 0.5);
}

fn rockScale(h: u32) f32 {
    const u = noise.unit(noise.mix(h +% 101));
    return 0.4 + 1.8 * u * u * u;
}

fn isBeech(p: [2]f32, h: u32, seed: u32) bool {
    const stand = noise.fbm(p[0] / 85, p[1] / 85, seed +% 431, 3, 0.5);
    const fraction = 0.14 + 0.58 * noise.smoothstep(-0.45, 0.45, stand);
    return noise.unit(noise.mix(h +% 416)) < fraction;
}

fn crowded(w: World, x: f32, z: f32) bool {
    return for ([_][2]f32{ .{ 0, 0 }, .{ 10, 0 }, .{ -10, 0 }, .{ 0, 10 }, .{ 0, -10 } }) |d| {
        if (w.maps.at(.broadleaf, x + d[0], z + d[1]) + w.maps.at(.conifer, x + d[0], z + d[1]) < 0.5) break false;
    } else true;
}

fn bushy(w: World, x: f32, z: f32) f32 {
    var light: f32 = 0;
    for ([_][2]f32{ .{ 15, 0 }, .{ -15, 0 }, .{ 0, 15 }, .{ 0, -15 } }) |d| light = @max(light, w.maps.at(.grass, x + d[0], z + d[1]));
    return (1 - site.weight(x, z)) * std.math.lerp(0.3, 0.9, noise.smoothstep(0.1, 0.5, light));
}

fn woodland(w: World, p: [2]f32, h: u32, scale: f32) Kind {
    if (w.ground.slope(p[0], p[1]) > rules.get(.field_beech).max_slope) return .alder;
    const u = noise.unit(noise.mix(h +% 417));
    if (u < @as(f32, if (scale < 0.62) 0.5 else 0.1)) return .dome_tree;
    const layered = 0.15 + 0.7 * noise.smoothstep(-0.35, 0.35, noise.fbm(p[0] / 140, p[1] / 140, w.seed +% 432, 3, 0.5));
    return if (noise.unit(noise.mix(h +% 418)) < layered) .layered_tree else .alder;
}

fn fitted(kind: Kind) f32 {
    return switch (kind) {
        .dome_tree => 1.5,
        .layered_tree => 1.2,
        else => 1,
    };
}

fn unlike(trees: poisson.Layer, shapes: []const u8, p: [2]f32, h: u32) u8 {
    const n = Kind.open.len;
    var near: [n]f32 = @splat(std.math.inf(f32));
    const cx: usize = @intFromFloat((p[0] - trees.origin) / trees.cell);
    const cz: usize = @intFromFloat((p[1] - trees.origin) / trees.cell);
    for (cz -| 3..@min(cz + 4, trees.cols)) |j| for (cx -| 3..@min(cx + 4, trees.cols)) |i| {
        const c = j * trees.cols + i;
        for (trees.starts[c]..trees.starts[c + 1]) |k| if (shapes[k] < n) {
            const d = [2]f32{ trees.points[k][0] - p[0], trees.points[k][1] - p[1] };
            near[shapes[k]] = @min(near[shapes[k]], d[0] * d[0] + d[1] * d[1]);
        };
    };
    var best: usize = noise.mix(h +% 30) % n;
    for (near, 0..) |d, k| {
        if (d > near[best]) best = k;
    }
    return @intCast(best);
}

fn selectTrees(gpa: std.mem.Allocator, w: World, trees: poisson.Layer, kinds: *std.ArrayList(Kind), list: *std.ArrayList(Instance)) !struct { usize, f32 } {
    if (w.trees == 0) return error.BadTreeCount;
    var keys: std.ArrayList(u64) = .empty;
    defer keys.deinit(gpa);
    for (trees.points, trees.hash, 0..) |p, h, i| if (p[0] != poisson.empty) {
        const wood = closed(w, p[0], p[1]);
        const d = (w.maps.at(.broadleaf, p[0], p[1]) + w.maps.at(.conifer, p[0], p[1])) * std.math.lerp(canopy(w, p[0], p[1]), 1.4, wood);
        const k: f32 = noise.unit(noise.mix(h +% 77)) / d;
        try keys.append(gpa, @as(u64, @as(u32, @bitCast(k))) << 32 | i);
    };
    if (keys.items.len < w.trees) return error.NotEnoughRoomForTrees;
    std.mem.sortUnstable(u64, keys.items, {}, std.sort.asc(u64));
    const threshold: f32 = @bitCast(@as(u32, @intCast(keys.items[w.trees - 1] >> 32)));
    for (keys.items[w.trees..]) |k| trees.points[@as(u32, @truncate(k))] = .{ poisson.empty, poisson.empty };
    const shapes = try gpa.alloc(u8, trees.points.len);
    defer gpa.free(shapes);
    @memset(shapes, Kind.open.len);
    for (trees.points, trees.hash, shapes) |p, h, *shape| if (p[0] != poisson.empty) {
        const b = w.maps.at(.broadleaf, p[0], p[1]);
        const c = w.maps.at(.conifer, p[0], p[1]);
        var kind: Kind = if (noise.unit(noise.mix(h +% 78)) * (b + c) < c) .conifer else .broadleaf;
        const wood = closed(w, p[0], p[1]) > 0.5;
        if (kind == .broadleaf and !wood and w.ground.slope(p[0], p[1]) > rules.get(.broadleaf).max_slope) kind = .conifer;
        if (kind == .broadleaf and w.reference) {
            const weight = site.weight(p[0], p[1]);
            const grove = if (weight == 0) 0 else noise.smoothstep(-0.3, 0.36, noise.fbm(p[0] / 40, p[1] / 37, 318, 3, 0.5));
            if (!wood and noise.unit(noise.mix(h +% 27)) < (0.06 + 0.29 * grove) * weight) kind = .birch;
        }
        const scale = treeScale(w, h, p[0], p[1]);
        if (wood and (kind == .broadleaf or w.ground.slope(p[0], p[1]) > rules.get(.conifer).max_slope)) kind = woodland(w, p, h, scale);
        if (kind == .broadleaf and w.reference and noise.unit(noise.mix(h +% 28)) < bushy(w, p[0], p[1])) kind = .field_beech;
        if (kind == .broadleaf and w.mixed and isBeech(p, h, w.seed)) kind = .beech;
        if (kind == .broadleaf and w.tall and crowded(w, p[0], p[1])) kind = if (standing(h) < 0.87) .tall_tree_light else if (standing(h) > 1.2) .tall_tree_dark else .tall_tree;
        if (kind == .broadleaf and w.tall) {
            shape.* = unlike(trees, shapes, p, h);
            kind = Kind.open[shape.*];
        }
        try kinds.append(gpa, kind);
        try list.append(gpa, instance(w, p, h, scale * if (wood) fitted(kind) else 1, if (kind == .conifer) 0.026 else 0.044));
    };
    return .{ keys.items.len, threshold };
}

fn direction(h: *u32) [2]f32 {
    var a: f32 = 0;
    var b: f32 = 0;
    var r2: f32 = 0;
    while (r2 < 0.01 or r2 > 1) {
        h.* = noise.mix(h.* +% 0x9E3779B9);
        a = noise.unit(h.*) * 2 - 1;
        h.* = noise.mix(h.* +% 0x9E3779B9);
        b = noise.unit(h.*) * 2 - 1;
        r2 = a * a + b * b;
    }
    const len = @sqrt(r2);
    return .{ a / len, b / len };
}

fn instance(w: World, p: [2]f32, hash: u32, scale: f32, lean: f32) Instance {
    var h = noise.mix(hash +% 0x7F4A7C15);
    const turn = direction(&h);
    const towards = direction(&h);
    const u = noise.unit(noise.mix(h));
    const t = lean * u * u;
    const tw = @sqrt(1 - t * t);
    const tx = towards[0] * t;
    const tz = towards[1] * t;
    const c = turn[0];
    const s = turn[1];
    return .{ .position = .{ p[0], w.ground.height(p[0], p[1]), p[1] }, .scale = scale, .rotation = .{ c * tx - tz * s, tw * s, c * tz + tx * s, tw * c } };
}
