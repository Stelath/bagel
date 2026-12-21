//! Detail for the 500 m square around the seed-one summer stream. The bake
//! supplies the trees and land cover. These small plants and fallen trunks are
//! local to the site. Their positions never depend on the camera.
const std = @import("std");
const bagel = @import("bagel");

pub const Look = struct { x: f32, z: f32, height: f32, yaw: f32, pitch: f32 };

/// The first three stops also work with the benchmark's three cameras.
pub const stops = [_]Look{
    .{ .x = -2752, .z = -2586, .height = 1.52, .yaw = 2.27, .pitch = -0.092 },
    .{ .x = -2976, .z = -2616, .height = 1.45, .yaw = -1.32, .pitch = -0.20 },
    .{ .x = -2864, .z = -2434, .height = 1.42, .yaw = 0.03, .pitch = -0.12 },
    .{ .x = -2776, .z = -2594, .height = 1.45, .yaw = -1.21, .pitch = 0.14 },
    .{ .x = -2814, .z = -2560, .height = 3.8, .yaw = 2.14, .pitch = -0.29 },
    .{ .x = -2978, .z = -2625, .height = 1.45, .yaw = -0.55, .pitch = -0.13 },
    .{ .x = -2770, .z = -2692, .height = 1.29, .yaw = -1.93, .pitch = 0.105 },
};

// World-space patches stay in place when the camera bookmarks change.
const patches = [_]struct { x: f32, z: f32 }{
    .{ .x = -2750, .z = -2590 },
    .{ .x = -2973, .z = -2624 },
    .{ .x = -2864, .z = -2434 },
    .{ .x = -2776, .z = -2594 },
    .{ .x = -2770, .z = -2692 },
};

const Scatter = struct {
    name: []const u8,
    attempts: usize,
    group_size: usize,
    size: f32,
    min_px: f32,
};

fn at(x: f32, z: f32) usize {
    const i: usize = @intFromFloat(@round((x + 4096) / 4));
    const k: usize = @intFromFloat(@round((z + 4096) / 4));
    return k * 2048 + i;
}

fn plant(w: *const bagel.World, x: f32, z: f32, scale: f32, turn: f32, sink: f32) bagel.Instance {
    return .{ .position = .{ x, w.ground.height(x, z) - sink, z }, .scale = scale, .rotation = .{ 0, @sin(turn / 2), 0, @cos(turn / 2) } };
}

/// Rotate a piece of litter about the local normal, keeping both ends
/// close to sloping ground rather than balancing it on its midpoint.
fn fallen(w: *const bagel.World, x: f32, z: f32, scale: f32, angle: f32, sink: f32) bagel.Instance {
    const n = w.ground.normal(x, z);
    const norm = @sqrt(2 * (1 + n[1]));
    const tx = n[2] / norm;
    const tz = -n[0] / norm;
    const c = @cos(angle / 2);
    const s = @sin(angle / 2);
    var piece = plant(w, x, z, scale, angle, sink);
    piece.position[1] = w.ground.triangleHeight(x, z) - sink;
    piece.rotation = .{ c * tx - s * tz, s * norm / 2, c * tz + s * tx, c * norm / 2 };
    return piece;
}

fn shelter(canopy: []const u8, x: f32, z: f32) f32 {
    const i: usize = @intFromFloat(@round((x + 4096) / 2));
    const k: usize = @intFromFloat(@round((z + 4096) / 2));
    return @as(f32, @floatFromInt(canopy[4 * (4096 * k + i) + 1])) / 255;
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
    // Scatter groups, not isolated points. Recheck each root at the shoreline.
    for ([_]Scatter{
        .{ .name = "celandine_01", .attempts = 13000, .group_size = 7, .size = 1.92, .min_px = 8 },
        .{ .name = "nettle_plant", .attempts = 7500, .group_size = 4, .size = 1.65, .min_px = 10 },
        .{ .name = "grass_medium_02", .attempts = 17600, .group_size = 6, .size = 2.35, .min_px = 13 },
    }, 0..) |layer, kind| {
        instances.clearRetainingCapacity();
        const mesh = try app.addBakedMesh(layer.name);
        app.renderer.setMinimum(mesh, layer.min_px);
        app.renderer.setSwitch(mesh, 0.001);
        for (0..layer.attempts) |i| {
            const patch = patches[i % patches.len];
            const spread: f32 = if (i % 3 == 0) 240 else if (i % 7 < 3) 14 else 44;
            const x = (if (i % 3 == 0) @as(f32, -2830) else patch.x) + (2 * rng.float(f32) - 1) * spread;
            const z = (if (i % 3 == 0) @as(f32, -2510) else patch.z) + (2 * rng.float(f32) - 1) * spread;
            const j = at(x, z);
            const weight: f32 = @floatFromInt(switch (kind) {
                0 => @min(flowers[j], meadow[j]),
                1 => @min(litter[j], 80 + @as(u16, moisture[j]) * 2),
                else => meadow[j],
            });
            if (rng.float(f32) * 255 > weight) continue;
            const extent = 0.25 + rng.float(f32) * 1.5;
            for (0..layer.group_size) |_| {
                const u = x + (2 * rng.float(f32) - 1) * extent;
                const v = z + (2 * rng.float(f32) - 1) * extent;
                const k = at(u, v);
                if (bank[k] > 18 or (if (kind == 1) litter[k] else meadow[k]) < 70) continue;
                const scale = layer.size * (0.56 + 0.82 * rng.float(f32));
                try instances.append(a, plant(w, u, v, scale, 6.283 * rng.float(f32), 0.012));
            }
        }
        if (instances.items.len > 0) try app.addInstances(mesh, instances.items);
    }
    // The crown map has two samples per ground texel along each axis.
    const canopy = try w.readMap(a, "canopy_shape");
    defer a.free(canopy);
    const fern = try app.addBakedMesh("fern");
    app.renderer.setMinimum(fern, 8);
    instances.clearRetainingCapacity();
    for (0..1650) |i| {
        const patch = patches[if (i % 2 == 0) @as(usize, 1) else 2];
        const x = patch.x + 24 * rng.float(f32) - 12;
        const z = patch.z + 24 * rng.float(f32) - 12;
        const j = at(x, z);
        if (bank[j] > 18 or litter[j] < 50 or w.ground.slope(x, z) > 0.42) continue;
        const shade = shelter(canopy, x, z);
        const damp = @as(f32, @floatFromInt(moisture[j])) / 255;
        if (rng.float(f32) > (0.13 + 0.68 * damp) * (0.3 + 0.7 * shade)) continue;
        try instances.append(a, plant(w, x, z, 0.75 + 1.38 * rng.float(f32), 6.283 * rng.float(f32), 0.025));
    }
    try app.addInstances(fern, instances.items);
    // Sorrel forms colonies at canopy gaps. Mossy stones and deadwood
    // collect in the damper, sheltered hollows.
    for ([_]Scatter{
        .{ .name = "sorrel", .attempts = 1050, .group_size = 6, .size = 1.85, .min_px = 32 },
        .{ .name = "rock_moss_set_02", .attempts = 145, .group_size = 3, .size = 0.48, .min_px = 14 },
        .{ .name = "tree_stump_01", .attempts = 25, .group_size = 1, .size = 0.79, .min_px = 10 },
        .{ .name = "dead_tree_trunk_02", .attempts = 15, .group_size = 1, .size = 0.83, .min_px = 12 },
    }, 0..) |layer, kind| {
        const mesh = try app.addBakedMesh(layer.name);
        app.renderer.setMinimum(mesh, layer.min_px);
        app.renderer.setSwitch(mesh, 0.001);
        instances.clearRetainingCapacity();
        for (0..layer.attempts) |_| {
            const x = patches[1].x + (rng.float(f32) - 0.5) * 36;
            const z = patches[1].z + (rng.float(f32) - 0.5) * 36;
            const shade = shelter(canopy, x, z);
            const damp = @as(f32, @floatFromInt(moisture[at(x, z)])) / 255;
            const habitat = if (kind == 0) 1 - 0.73 * shade else damp * shade;
            if (rng.float(f32) > habitat) continue;
            for (0..layer.group_size) |_| {
                const u = x + (rng.float(f32) - 0.5) * 2.4;
                const v = z + (rng.float(f32) - 0.5) * 2.4;
                const k = at(u, v);
                if (bank[k] > 18 or litter[k] < 90 or w.ground.slope(u, v) > 0.32) continue;
                const size = layer.size * (0.65 + 0.8 * rng.float(f32));
                const sink = size * @as(f32, if (kind == 0) 0.002 else if (kind == 1) 0.12 else 0.018);
                try instances.append(a, fallen(w, u, v, size, rng.float(f32) * 6.283, sink));
            }
        }
        if (instances.items.len > 0) try app.addInstances(mesh, instances.items);
    }
    // Broken branches in groups and shallow root fans on the litter layer.
    // Slopes at the bank use the same exclusion as the larger plants.
    for ([_][]const u8{ "dry_branches_medium_01", "root_cluster_02", "bark_debris_01" }, 0..) |name, kind| {
        const debris = try app.addBakedMesh(name);
        app.renderer.setMinimum(debris, 14);
        instances.clearRetainingCapacity();
        for (0..360) |_| {
            const x = patches[1].x + (rng.float(f32) - 0.5) * 42;
            const z = patches[1].z + (rng.float(f32) - 0.5) * 42;
            const wind = rng.float(f32) * 6.283;
            for (0..3) |_| {
                const u = x + rng.float(f32) * 1.75;
                const v = z + rng.float(f32) * 1.75;
                const j = at(u, v);
                if (litter[j] < 85 or bank[j] > 25 or w.ground.slope(u, v) > 0.42) continue;
                const scale = if (kind == 2) 0.35 + rng.float(f32) * 0.54 else 0.58 + rng.float(f32) * 1.15;
                const sink = if (kind == 0) -0.027 * scale else if (kind == 2) 0 else 0.015 * scale;
                try instances.append(a, fallen(w, u, v, scale, wind + 2 * rng.float(f32), sink));
            }
        }
        try app.addInstances(debris, instances.items);
    }
    // Cluster exposed blocks on steep sections of the far bank. Sink the
    // back of each scan into the rock so that the ridge has a broken lip.
    const exposed = try w.readMap(a, "ground_rock");
    defer a.free(exposed);
    const face = try app.addBakedMesh("rock_face_02");
    const ledge = try app.addBakedMesh("coastal_cliff_04");
    var ledges: std.ArrayList(bagel.Instance) = .empty;
    defer ledges.deinit(a);
    instances.clearRetainingCapacity();
    for (0..6200) |_| {
        const x = -3430 + 775 * rng.float(f32);
        const z = -2530 + 515 * rng.float(f32);
        // Keep the cliff scans on exposed bedrock outside the near meadow.
        if (x > -3050 and z < -2360) continue;
        if (exposed[at(x, z)] < 90 or w.ground.slope(x, z) < 0.72 or w.ground.height(x, z) < 145) continue;
        const size = 4.1 + 8.7 * rng.float(f32);
        const n = w.ground.normal(x, z);
        const turn = std.math.atan2(n[0], n[2]) + 1.7 * (rng.float(f32) - 0.5);
        if (rng.float(f32) < 0.095) {
            try ledges.append(a, plant(w, x, z, size * 0.095, turn, size * 0.46));
        } else try instances.append(a, plant(w, x, z, size, turn, 1.25 * size));
    }
    if (instances.items.len > 0) try app.addInstances(face, instances.items);
    if (ledges.items.len > 0) try app.addInstances(ledge, ledges.items);
    const log = try app.addBakedMesh("log");
    app.renderer.setMinimum(log, 6);
    try app.addInstances(log, &.{
        fallen(w, -2966, -2631, 0.81, 2.25, 0.12),
        plant(w, -2982, -2619, 1.18, 1.95, 0.12),
        plant(w, -2954, -2623, 0.9, 2.1, 0.12),
        plant(w, -2909, -2438, 0.83, 0.23, 0.10),
    });
    // Deposits follow the channel. Small stones cluster on the gravel bars,
    // with a sparse scattering below the surface and on the high bank.
    for ([_][]const u8{ "stone_0", "stone_3", "stone_5" }) |name| {
        const pebble = try app.addBakedMesh(name);
        app.renderer.setMinimum(pebble, 3);
        instances.clearRetainingCapacity();
        for (w.stream) |line| for (line.points, 0..) |point, k| {
            if (@abs(point.x + 2864) > 95 or @abs(point.z + 2434) > 70) continue;
            const axis = bagel.world_format.across(line.points, k);
            const bar = 0.5 + 0.5 * @sin(point.x * 0.49 + point.z * 0.72);
            for (0..25) |_| {
                const sign: f32 = if (rng.boolean()) 1 else -1;
                const edge = point.half_width + 4.8 * rng.float(f32) - 1.6;
                const along = (rng.float(f32) - 0.5) * 0.5;
                const x = point.x + sign * axis[0] * edge + axis[1] * along;
                const z = point.z + sign * axis[1] * edge - axis[0] * along;
                if (bank[at(x, z)] < 90 or w.ground.slope(x, z) > 0.85) continue;
                const dry = w.ground.height(x, z) - point.level;
                if (dry > 0.94 or dry < -0.27 or rng.float(f32) > 0.25 + bar * 0.72) continue;
                const u = rng.float(f32);
                const scale = 0.7 + (2.3 + bar * 2.5) * u * u;
                try instances.append(a, fallen(w, x, z, scale, rng.float(f32) * 6.283, 0.006 * scale));
            }
        };
        if (instances.items.len != 0) try app.addInstances(pebble, instances.items);
    }
    const rocks = try app.addBakedMesh("outcrop");
    app.renderer.setSwitch(rocks, 0.001);
    try app.addInstances(rocks, &.{
        plant(w, -2889, -2365, 6.4, 1.1, 2.0),
        plant(w, -2900, -2362, 7.8, 1.5, 2.6),
        plant(w, -2915, -2356, 4.2, 2.1, 1.6),
        plant(w, -2919, -2433, 1.1, 0.5, 0.35),
        plant(w, -2907, -2426, 0.95, 1.2, 0.24),
    });
}
