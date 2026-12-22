//! The summer landscape, its ground cover and authored landmarks.
const std = @import("std");
const bagel = @import("bagel");

pub const Look = struct { x: f32, z: f32, height: f32, yaw: f32, pitch: f32, fov: f32 = 0.88, hour: f32 = 9.35 };

/// The first three stops also work with the benchmark's three cameras.
pub const stops = [_]Look{
    .{ .x = -2794, .z = -2640, .height = 1.7, .yaw = 1.96, .pitch = -0.116 },
    .{ .x = -2976, .z = -2616, .height = 1.7, .yaw = -1.32, .pitch = -0.20 },
    .{ .x = -2864, .z = -2434, .height = 1.7, .yaw = 0.03, .pitch = -0.12 },
    .{ .x = -2776, .z = -2594, .height = 1.7, .yaw = -1.21, .pitch = 0.14 },
    .{ .x = -2814, .z = -2560, .height = 3.8, .yaw = 2.14, .pitch = -0.29 },
    .{ .x = -2978, .z = -2625, .height = 1.7, .yaw = -0.55, .pitch = -0.13 },
    .{ .x = -2770, .z = -2692, .height = 1.7, .yaw = -1.93, .pitch = 0.105 },
    .{ .x = -2940, .z = -2500, .height = 34.37, .yaw = 2.5829933, .pitch = 0.1118905 },
    .{ .x = -2600, .z = -2600, .height = 25.74, .yaw = 2.8250234, .pitch = -0.0098305 },
    // The hilltop over the cliff valley, turning left from the cliff, then the flowering bank
    // (tools/world/overlook.zig).
    .{ .x = -1000, .z = 1400, .height = 1.75, .yaw = 1.3217, .pitch = -0.1125, .fov = wide, .hour = late },
    .{ .x = -999, .z = 1395, .height = 1.6, .yaw = 1.1135, .pitch = -0.0475, .fov = wide, .hour = late },
    .{ .x = -997.2, .z = 1393.8, .height = 1.7, .yaw = 0.1348, .pitch = 0.1057, .fov = wide, .hour = late },
    .{ .x = -997.2, .z = 1393.8, .height = 1.7, .yaw = -0.6963, .pitch = 0.2060, .fov = wide, .hour = late },
    .{ .x = -997.2, .z = 1393.8, .height = 1.7, .yaw = -2.5950, .pitch = 0.3986, .fov = wide, .hour = late },
    .{ .x = -996.7, .z = 1407.5, .height = 1.6, .yaw = 1.3126, .pitch = -0.1909, .fov = wide, .hour = late },
    .{ .x = 2600, .z = -2700, .height = 1.9, .yaw = 3.0045, .pitch = 0.1711, .fov = wide, .hour = late },
    .{ .x = 2600, .z = -2700, .height = 1.9, .yaw = 2.1391, .pitch = -0.2146, .fov = wide, .hour = late },
    .{ .x = 2600, .z = -2700, .height = 1.9, .yaw = 1.7322, .pitch = -0.1820, .fov = wide, .hour = late },
    .{ .x = 2599.4, .z = -2694.7, .height = 2.4, .yaw = 1.5851, .pitch = -0.5068, .fov = wide, .hour = late },
};
/// Where the sample opens.
pub const start = 9;
const wide = std.math.pi / 3.0;
const late = 10.4;

fn at(x: f32, z: f32) usize {
    const i: usize = @intFromFloat(@round((x + 4096) / 4));
    const k: usize = @intFromFloat(@round((z + 4096) / 4));
    return k * 2048 + i;
}

fn plant(w: *const bagel.World, x: f32, z: f32, scale: f32, turn: f32, sink: f32) bagel.Instance {
    return .{ .position = .{ x, w.ground.height(x, z) - sink, z }, .scale = scale, .rotation = .{ 0, @sin(turn / 2), 0, @cos(turn / 2) } };
}

fn fallen(w: *const bagel.World, x: f32, z: f32, scale: f32, angle: f32, sink: f32) bagel.Instance {
    return bagel.placeOnGround(w.ground, x, z, scale, angle, sink, true);
}

/// Metres `r` from stop `s` at `azimuth` degrees clockwise from the `heading` its place is drawn about
/// (tools/world/overlook.zig).
fn around(s: usize, heading: f32, azimuth: f32, r: f32) [2]f32 {
    const t = (azimuth + heading) * std.math.rad_per_deg;
    return .{ stops[s].x + r * @sin(t), stops[s].z - r * @cos(t) };
}

/// The broad-leaved low growth: a dark tangle where the turf of the flowering bank gives way (`tangle` in
/// tools/world/overlook.zig), pale leaves in the grass, bushes at the wood's edge and stones in the gully.
fn undergrow(app: *bagel.App, w: *bagel.World, mask: []u8, meadow: []const u8, gravel: []const u8, known: struct { nettle: bagel.MeshId, fern: bagel.MeshId }) !void {
    const Leafy = struct {
        fn load(game: *bagel.App, name: []const u8, minimum_px: f32) !bagel.MeshId {
            const id = try game.addDetailMesh(name, .{ .minimum_px = minimum_px, .switch_px = 0.001 });
            // They sway with the grass, and their own colours need no correction for a scan's sheen.
            game.renderer.setWind(id, 0, .{ .bend = 6, .branch = 1, .flutter = 0.6 });
            return id;
        }
    };
    const burdock = try Leafy.load(app, "burdock", 7);
    const thicket = try Leafy.load(app, "thicket", 9);
    const strapleaf = try Leafy.load(app, "strapleaf", 9);
    const mugwort = try Leafy.load(app, "mugwort", 9);
    const cushion = try Leafy.load(app, "cushion", 9);
    const elder = try app.addDetailMesh("elder", .{});
    app.renderer.setWind(elder, 0, .{ .bend = 3, .branch = 1, .flutter = 0.6 });
    const away = struct {
        fn of(i: usize) f32 {
            const dx = @as(f32, @floatFromInt(i % 2048)) * 4 - 4096 - stops[16].x;
            const dz = @as(f32, @floatFromInt(i / 2048)) * 4 - 4096 - stops[16].z;
            return @sqrt(dx * dx + dz * dz);
        }
    }.of;
    for (mask, meadow, gravel, 0..) |*m, grass, stones, i| m.* = if (away(i) > 48) 0 else (255 -| grass -| stones *| 12) *| 3;
    try app.addGroundCover(mask, &.{
        .{ .mesh = strapleaf, .rule = .{ .groups = 100, .copies = 2, .radius = 0.45, .scale = 1.35, .max_slope = 0.95, .seed = 18 } },
        .{ .mesh = thicket, .rule = .{ .groups = 15, .copies = 2, .radius = 0.7, .scale = 0.95, .max_slope = 0.95, .seed = 19 } },
        .{ .mesh = mugwort, .rule = .{ .groups = 9, .copies = 2, .radius = 0.6, .scale = 1.25, .max_slope = 0.95, .seed = 20 } },
        .{ .mesh = burdock, .rule = .{ .groups = 13, .scale = 1.45, .max_slope = 0.95, .seed = 21 } },
        .{ .mesh = cushion, .rule = .{ .groups = 4, .copies = 4, .radius = 0.55, .scale = 1.8, .max_slope = 0.95, .seed = 25 } },
        .{ .mesh = known.nettle, .rule = .{ .groups = 20, .copies = 6, .radius = 0.8, .scale = 3.0, .sink = 0.01, .max_slope = 0.95, .seed = 22 } },
        .{ .mesh = known.fern, .rule = .{ .groups = 8, .copies = 3, .radius = 0.9, .scale = 2.2, .sink = 0.02, .max_slope = 0.95, .seed = 23 } },
    });
    // Broad leaves stand in any sward, and close together before the bank.
    for (mask, meadow, 0..) |*m, grass, i| m.* = if (away(i) < 14) grass / 2 else grass / 4;
    try app.addGroundCover(mask, &.{
        .{ .mesh = burdock, .rule = .{ .groups = 30, .scale = 0.95, .seed = 24 } },
        .{ .mesh = thicket, .rule = .{ .groups = 16, .scale = 0.6, .seed = 26 } },
    });
    // Pale flowering bushes: one in the middle of the meadow, a skirt under the near trees, the far copse's edge.
    var prng = std.Random.DefaultPrng.init(0x656c646572);
    const rng = prng.random();
    const Drift = struct { azimuth: [2]f32, range: [2]f32, count: usize, scale: f32 };
    var bushes: [28]bagel.Instance = undefined;
    var n: usize = 0;
    for ([_]Drift{
        .{ .azimuth = .{ 6, 11.6 }, .range = .{ 70, 74 }, .count = 7, .scale = 1.1 },
        .{ .azimuth = .{ 43, 70 }, .range = .{ 18, 21 }, .count = 11, .scale = 0.72 },
        .{ .azimuth = .{ 351, 358 }, .range = .{ 178, 190 }, .count = 10, .scale = 1.3 },
    }) |d| for (0..d.count) |k| {
        const t = (@as(f32, @floatFromInt(k)) + rng.float(f32)) / @as(f32, @floatFromInt(d.count));
        const p = around(9, 150, std.math.lerp(d.azimuth[0], d.azimuth[1], t), std.math.lerp(d.range[0], d.range[1], rng.float(f32)));
        bushes[n] = plant(w, p[0], p[1], d.scale * (0.7 + 0.6 * rng.float(f32)), rng.float(f32) * std.math.tau, 0.1);
        n += 1;
    };
    try app.addInstances(elder, bushes[0..n]);
    // Dark bushes stand out of the tangle where the clip's do.
    const middles = [_][2]f32{ .{ 322, 9.5 }, .{ 340, 14 }, .{ 262, 20 } };
    var clumps: [18]bagel.Instance = undefined;
    for (&clumps, 0..) |*c, k| {
        const middle = middles[k / 6];
        const p = around(16, 290, middle[0], middle[1]);
        c.* = plant(w, p[0] + 2.2 * (rng.float(f32) - 0.5), p[1] + 2.2 * (rng.float(f32) - 0.5), 1.0 + 0.5 * rng.float(f32), rng.float(f32) * std.math.tau, 0.02);
    }
    try app.addInstances(thicket, &clumps);
    // Mossy stones washed down the gully.
    const stone = try app.addDetailMesh("gully_stone", .{ .mineral = true, .minimum_px = 3 });
    var stones: [26]bagel.Instance = undefined;
    for (&stones) |*s| {
        const azimuth = 226 + 66 * rng.float(f32);
        const p = around(16, 290, azimuth, 16.4 + 0.004 * @max(0, 262 - azimuth) * @max(0, 262 - azimuth) + 2.6 * (rng.float(f32) - 0.5));
        const u = rng.float(f32);
        const scale = 0.24 + 0.24 * u * u;
        s.* = fallen(w, p[0], p[1], scale, rng.float(f32) * std.math.tau, 0.06 * scale);
    }
    try app.addInstances(stone, &stones);
}

/// As shaders/shared.slang's `flowerValley`: 0 where the flowers are orange, 1 where they are cream.
fn creamValley(i: usize) f32 {
    const x = @as(f32, @floatFromInt(i % 2048)) * 4 - 4096;
    const z = @as(f32, @floatFromInt(i / 2048)) * 4 - 4096;
    return std.math.clamp(0.5 + @sin((x - z) * 0.00042), 0, 1);
}

/// What the blades cannot draw near the eye: whole flowers, grass in seed and stands of foxtail.
fn flower(app: *bagel.App, w: *bagel.World, mask: []u8, meadow: []const u8, flowers: []const u8) !void {
    const Sway = struct {
        fn load(game: *bagel.App, name: []const u8, minimum_px: f32, bend: f32) !bagel.MeshId {
            const id = try game.addDetailMesh(name, .{ .minimum_px = minimum_px, .switch_px = 0.001 });
            for (0..2) |part| game.renderer.setWind(id, @intCast(part), .{ .bend = bend, .branch = 1 });
            return id;
        }
    };
    const bloom = try Sway.load(app, "meadow_bloom", 7, 6);
    const lily = try Sway.load(app, "meadow_lily", 7, 6);
    const buttercup = try Sway.load(app, "meadow_buttercup", 7, 6);
    const panicle = try Sway.load(app, "meadow_panicle", 14, 6);
    const foxtail = try Sway.load(app, "meadow_foxtail", 5, 1);
    try app.addGroundCover(meadow, &.{
        .{ .mesh = panicle, .rule = .{ .groups = 3, .copies = 4, .radius = 0.9, .scale = 0.85, .max_slope = 0.95, .seed = 31 } },
    });
    for (mask, flowers, 0..) |*m, f, i| m.* = @trunc(@as(f32, @floatFromInt(f)) * creamValley(i));
    try app.addGroundCover(mask, &.{
        .{ .mesh = buttercup, .rule = .{ .groups = 18, .copies = 7, .radius = 0.75, .scale = 1.05, .max_slope = 0.95, .seed = 33 } },
    });
    // The big blooms crowd the ledge before the flowering bank and are few elsewhere.
    for (mask, 0..) |*m, i| {
        const dx = @as(f32, @floatFromInt(i % 2048)) * 4 - 4096 - stops[16].x;
        const dz = @as(f32, @floatFromInt(i / 2048)) * 4 - 4096 - stops[16].z;
        m.* = @trunc(@as(f32, @floatFromInt(m.*)) * (0.09 + 0.91 * std.math.clamp((18 - @sqrt(dx * dx + dz * dz)) / 5, 0, 1)));
    }
    try app.addGroundCover(mask, &.{
        .{ .mesh = bloom, .rule = .{ .groups = 13, .copies = 13, .radius = 1.5, .scale = 0.8, .max_slope = 0.95, .seed = 32 } },
    });
    for (mask, flowers, 0..) |*m, f, i| m.* = @trunc(@as(f32, @floatFromInt(f)) * (1 - creamValley(i)));
    try app.addGroundCover(mask, &.{
        .{ .mesh = lily, .rule = .{ .groups = 24, .copies = 5, .radius = 1.5, .scale = 0.78, .max_slope = 0.95, .seed = 34 } },
    });
    // The clip's stands: degrees clockwise from north and metres from the flowering bank's viewpoint.
    var prng = std.Random.DefaultPrng.init(0x666f78);
    const rng = prng.random();
    var stands: [16]bagel.Instance = undefined;
    for (&stands, 0..) |*s, k| {
        const at_ = ([_][2]f32{ .{ 253, 9 }, .{ 257, 13 }, .{ 271, 10 }, .{ 191, 21 } })[k % 4];
        const turn = at_[0] * std.math.rad_per_deg;
        const x = stops[16].x + at_[1] * @sin(turn) + 1.1 * (rng.float(f32) - 0.5);
        const z = stops[16].z - at_[1] * @cos(turn) + 1.1 * (rng.float(f32) - 0.5);
        s.* = plant(w, x, z, 0.95 + 0.5 * rng.float(f32), rng.float(f32) * std.math.tau, 0.02);
    }
    try app.addInstances(foxtail, &stands);
}

pub fn dress(app: *bagel.App, w: *bagel.World) !void {
    if (w.index.size != 8192 or w.index.texels != 2048) return error.UnexpectedReferenceGrid;
    const a = app.allocator;
    const flowers = try w.readMap(a, "density_flowers");
    defer a.free(flowers);
    const meadow = try w.readMap(a, "ground_meadow");
    defer a.free(meadow);
    const litter = try w.readMap(a, "ground_litter");
    defer a.free(litter);
    const moisture = try w.readMap(a, "moisture");
    defer a.free(moisture);
    const bank = try w.readMap(a, "ground_pebbles");
    defer a.free(bank);
    var instances: std.ArrayList(bagel.Instance) = .empty;
    defer instances.deinit(a);
    var prng = std.Random.DefaultPrng.init(0x4d6561646f77);
    const rng = prng.random();
    const moss = try w.readMap(a, "ground_moss");
    defer a.free(moss);
    const crowns = try w.readMap(a, "canopy_shape");
    defer a.free(crowns);
    if (crowns.len != 16 * litter.len) return error.UnexpectedReferenceGrid;
    // Bare gravel, paths and stream beds interrupt both habitats.
    for (litter, moss, meadow, flowers, moisture, bank, 0..) |*soil, *wood, *grass, *bloom, damp, gravel, i| {
        if (gravel > 18) {
            soil.* = 0;
            grass.* = 0;
        } else {
            soil.* = soil.* +| wood.*;
            if (grass.* > 100) soil.* = 0;
            soil.* = @intCast(@as(u32, soil.*) * (170 + @as(u32, damp)) / 425);
        }
        const shade = bagel.world_format.canopyCover(crowns, w.index.texels, i);
        wood.* = @intCast(@as(u32, soil.*) * shade / 480);
        bloom.* = @min(bloom.*, grass.*);
    }
    // A shared shade gradient puts the taller thickets along the woodland margin.
    for (bagel.mesh_names) |name| {
        if (std.mem.eql(u8, name, "shrub_02")) {
            for (moisture, meadow, litter, bank, 0..) |*edge, grass, soil, gravel, i| {
                const shade = bagel.world_format.canopyCover(crowns, w.index.texels, i);
                const border = 255 - @abs(@as(i32, shade) * 2 - 255);
                edge.* = if (gravel > 18) 0 else @intCast(@as(u32, border) * @max(grass, soil) / 255);
            }
            try app.addGroundCover(moisture, &.{
                .{ .mesh = try app.addDetailMesh(name, .{ .minimum_px = 22 }), .rule = .{ .groups = 3, .copies = 2, .scale = 0.65, .radius = 1.65, .sink = 0.05, .seed = 15 } },
            });
        } else if (std.mem.eql(u8, name, "dandelion_01")) {
            try app.addGroundCover(flowers, &.{
                .{ .mesh = try app.addDetailMesh(name, .{ .minimum_px = 12, .switch_px = 0.001 }), .rule = .{ .groups = 6, .copies = 5, .scale = 1.85, .radius = 0.52, .sink = 0.006, .align_normal = true, .seed = 17 } },
            });
        }
    }
    const woody = moss;
    const sorrel = try app.addDetailMesh("sorrel", .{ .minimum_px = 18, .switch_px = 0.001 });
    const nettle = try app.addDetailMesh("nettle_plant", .{ .minimum_px = 12, .switch_px = 0.001 });
    const fern = try app.addDetailMesh("fern", .{ .minimum_px = 11 });
    try app.addGroundCover(litter, &.{
        .{ .mesh = sorrel, .rule = .{ .groups = 25, .copies = 11, .radius = 0.53, .scale = 2.85, .sink = 0.002, .align_normal = true, .seed = 1 } },
        .{ .mesh = fern, .rule = .{ .groups = 16, .copies = 5, .radius = 1.15, .scale = 2.25, .sink = 0.018, .seed = 2 } },
        .{ .mesh = nettle, .rule = .{ .groups = 10, .copies = 7, .scale = 2.5, .sink = 0.01, .seed = 3 } },
        .{ .mesh = try app.addDetailMesh("rock_moss_set_02", .{ .mineral = true, .minimum_px = 13 }), .rule = .{ .groups = 4, .copies = 2, .scale = 0.48, .sink = 0.12, .align_normal = true, .seed = 4 } },
    });
    try app.addGroundCover(woody, &.{
        .{ .mesh = try app.addDetailMesh("tree_stump_01", .{ .minimum_px = 16 }), .rule = .{ .groups = 1, .scale = 0.8, .sink = 0.045, .seed = 5 } },
        .{ .mesh = try app.addDetailMesh("dead_tree_trunk_02", .{ .minimum_px = 16 }), .rule = .{ .groups = 1, .scale = 0.69, .sink = 0.12, .align_normal = true, .seed = 6 } },
        .{ .mesh = try app.addDetailMesh("dry_branches_medium_01", .{ .minimum_px = 14 }), .rule = .{ .groups = 51, .copies = 3, .scale = 1.1, .sink = -0.016, .align_normal = true, .seed = 7 } },
        .{ .mesh = try app.addDetailMesh("root_cluster_02", .{ .minimum_px = 16 }), .rule = .{ .groups = 12, .copies = 2, .scale = 1.12, .sink = 0.01, .align_normal = true, .seed = 8 } },
        .{ .mesh = try app.addDetailMesh("bark_debris_01", .{ .minimum_px = 10 }), .rule = .{ .groups = 60, .copies = 3, .scale = 0.68, .align_normal = true, .seed = 9 } },
    });
    // Larger clumps occupy the gaps in the sward, with broad leaves around the flowering patches.
    try app.addGroundCover(meadow, &.{
        .{ .mesh = sorrel, .rule = .{ .groups = 2, .copies = 8, .radius = 0.46, .scale = 2.6, .sink = 0.003, .align_normal = true, .seed = 12 } },
        .{ .mesh = nettle, .rule = .{ .groups = 11, .copies = 6, .radius = 0.64, .scale = 2.5, .sink = 0.01, .seed = 13 } },
    });
    try app.addGroundCover(flowers, &.{
        .{ .mesh = nettle, .rule = .{ .groups = 6, .copies = 8, .radius = 0.51, .scale = 3.1, .sink = 0.009, .seed = 14 } },
        .{ .mesh = try app.addDetailMesh("celandine_01", .{ .minimum_px = 8, .switch_px = 0.001 }), .rule = .{ .groups = 22, .copies = 7, .scale = 1.92, .sink = 0.006, .seed = 11 } },
    });
    try undergrow(app, w, moisture, meadow, bank, .{ .nettle = nettle, .fern = fern });
    // Cluster exposed blocks on steep sections of the far bank. Sink the
    // back of each scan into the rock so that the ridge has a broken lip.
    const exposed = try w.readMap(a, "ground_rock");
    defer a.free(exposed);
    const face = try app.addDetailMesh("rock_face_02", .{ .landmark = true, .mineral = true, .minimum_px = 3 });
    const ledge = try app.addDetailMesh("coastal_cliff_04", .{ .landmark = true, .mineral = true, .minimum_px = 3 });
    var ledges: std.ArrayList(bagel.Instance) = .empty;
    defer ledges.deinit(a);
    instances.clearRetainingCapacity();
    // One kilometre square. Follow contours, using a shared bedding height
    // across neighbouring scans so that each shelf has a continuous lip.
    const talus = try app.addDetailMesh("outcrop", .{ .landmark = true, .mineral = true, .minimum_px = 6 });
    var scree: std.ArrayList(bagel.Instance) = .empty;
    defer scree.deinit(a);
    for (0..167) |row| for (0..167) |column| {
        const x = -3450 + 5.98 * (@as(f32, @floatFromInt(column)) + 0.15 + 0.70 * rng.float(f32));
        const z = -3000 + 5.98 * (@as(f32, @floatFromInt(row)) + 0.15 + 0.70 * rng.float(f32));
        if (x > -3050 and z < -2360) continue;
        const y = w.ground.triangleHeight(x, z);
        if (exposed[at(x, z)] < 100 or w.ground.slope(x, z) < 0.72 or y < 145 or bank[at(x, z)] > 12) continue;
        const n = w.ground.normal(x, z);
        const turn = std.math.atan2(n[0], n[2]) + 0.32 * (rng.float(f32) - 0.5);
        const dip = 0.065 * x - 0.035 * z + 1.7 * @sin(x * 0.044 + z * 0.016);
        const bed = 6 * @round((y - dip) / 6) + dip - y;
        const size = 5.3 + 6.9 * rng.float(f32);
        if (rng.float(f32) < 0.18) {
            const span = 0.38 + 0.55 * rng.float(f32);
            try ledges.append(a, plant(w, x, z, span, turn, 4.3 * span - bed * 0.38));
        } else {
            try instances.append(a, plant(w, x, z, size, turn, 1.08 * size - bed * 0.42));
        }
        // Broken foot blocks follow the downhill runout and stop before the channel.
        for (0..4) |_| {
            const drop = 6 + 23 * rng.float(f32);
            const drift = (rng.float(f32) - 0.5) * drop * 0.72;
            const u = x + n[0] * drop + n[2] * drift;
            const v = z + n[2] * drop - n[0] * drift;
            if (bank[at(u, v)] > 10 or w.ground.slope(u, v) > 0.66 or w.ground.height(u, v) > y - 1) continue;
            const scale = (0.46 + rng.float(f32) * 2.1) * (1.25 - drop / 34);
            try scree.append(a, fallen(w, u, v, scale, turn + rng.float(f32) * 3, 0.47 * scale));
        }
    };
    if (scree.items.len > 0) try app.addInstances(talus, scree.items);
    if (instances.items.len > 0) try app.addInstances(face, instances.items);
    if (ledges.items.len > 0) try app.addInstances(ledge, ledges.items);
    const log = try app.addDetailMesh("log", .{ .minimum_px = 6 });
    try app.addInstances(log, &.{
        fallen(w, -2966, -2631, 0.81, 2.25, 0.12),
        plant(w, -2982, -2619, 1.18, 1.95, 0.12),
        plant(w, -2954, -2623, 0.9, 2.1, 0.12),
        plant(w, -2909, -2438, 0.83, 0.23, 0.10),
    });
    // Deposits follow the channel. Small stones cluster on the gravel bars,
    // with a sparse scattering below the surface and on the high bank.
    for ([_][]const u8{ "stone_0", "stone_3", "stone_5" }) |name| {
        const pebble = try app.addDetailMesh(name, .{ .mineral = true, .minimum_px = 3 });
        instances.clearRetainingCapacity();
        for (w.stream) |line| for (line.points, 0..) |point, k| {
            if (@abs(point.x + 2864) > 95 or @abs(point.z + 2434) > 70) continue;
            const axis = bagel.world_format.across(line.points, k);
            const bar = 0.5 + 0.5 * @sin(point.x * 0.49 + point.z * 0.72);
            for (0..25) |_| {
                const sign: f32 = if (rng.boolean()) 1 else -1;
                const edge = point.half_width + 3.15 * rng.float(f32) - 1.65;
                const along = (rng.float(f32) - 0.5) * 0.5;
                const x = point.x + sign * axis[0] * edge + axis[1] * along;
                const z = point.z + sign * axis[1] * edge - axis[0] * along;
                if (bank[at(x, z)] < 90 or w.ground.slope(x, z) > 0.85) continue;
                const dry = w.ground.height(x, z) - point.level;
                if (dry > 0.42 or dry < -0.27 or rng.float(f32) > 0.25 + bar * 0.72) continue;
                const u = rng.float(f32);
                const scale = 0.6 + (1.65 + bar * 1.7) * u * u;
                try instances.append(a, fallen(w, x, z, scale, rng.float(f32) * 6.283, 0.006 * scale));
            }
        };
        if (instances.items.len != 0) try app.addInstances(pebble, instances.items);
    }
    const rocks = talus;
    try app.addInstances(rocks, &.{
        plant(w, -2889, -2365, 6.4, 1.1, 2.0),
        plant(w, -2900, -2362, 7.8, 1.5, 2.6),
        plant(w, -2915, -2356, 4.2, 2.1, 1.6),
        plant(w, -2919, -2433, 1.1, 0.5, 0.35),
        plant(w, -2907, -2426, 0.95, 1.2, 0.24),
    });
    // Last, so that the meshes the renderer has no voxel levels left for are these, which never use theirs.
    try flower(app, w, moisture, meadow, flowers);
}
