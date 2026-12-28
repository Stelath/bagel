//! Two trees in a gale before a house and a wooded hill, under a dull sky, through a long lens: a picture to hold against films of
//! real ones. Z and X change the wind.
const std = @import("std");
const bagel = @import("bagel");
const hills = @import("gale_hill.zig");

var wind: f32 = 17;

/// Its mesh, how far it bends and how far its boughs swing, by films of real ones in a storm, and where it stands.
const Kind = struct { []const u8, f32, f32, []const bagel.Instance };
const kinds = [_]Kind{
    .{ "lime", 2.2, 4, &.{ on(-3.95, -29.8, 0, 1), on(14.8, -110, 140, 0.64) } },
    .{ "birch", 2.8, 2.8, &.{on(9.58, -41.8, 60, 1)} },
    .{ "birch_other", 2.8, 2.8, &.{on(1.4, -42, 200, 1)} },
    .{ "shrub", 4, 1.8, &.{ on(3.5, -37, 0, 1.25), on(6.6, -38.6, 80, 1.3), on(8.2, -39.6, 200, 1.15), on(12.6, -41.5, 130, 0.9), on(-9.6, -28, 40, 1.1) } },
};

fn on(x: f32, z: f32, degrees: f32, scale: f32) bagel.Instance {
    const half = 0.5 * std.math.degreesToRadians(degrees);
    return .{ .position = .{ x, 0, z }, .scale = scale, .rotation = .{ 0, @sin(half), 0, @cos(half) } };
}

pub fn init(app: *bagel.App) !void {
    var sods: [15 * 15]bagel.Instance = undefined;
    for (&sods, 0..) |*s, i| s.* = on(6.4 * (@as(f32, @floatFromInt(i % 15)) - 7), -6.4 * @as(f32, @floatFromInt(i / 15)), 0, 1);
    try app.addInstances(try app.addBakedMesh("lawn"), &sods);
    inline for (.{ "hill", "house", "walls" }) |name| _ = try app.addInstance(try app.addBakedMesh(name), on(0, 0, 0, 1));
    for (kinds) |k| {
        const mesh = try app.addBakedMesh(k[0]);
        app.setWind(mesh, .{ .bend = k[1], .branch = k[2] }, .{ .bend = k[1], .branch = k[2], .flutter = 1 });
        try app.addInstances(mesh, k[3]);
    }
    try wooded(app);
    try turf(app);
    // Of the trees on the hill, which far off are lit as crowns.
    app.environment.tree_height = 11;
    app.environment.latitude = 48;
    app.environment.time_of_day = 13;
    app.environment.exposure_compensation = 3.9;
    app.environment.tone_curve = .agx_contrast;
    app.environment.weather = .{ .cloud_cover = 1, .cloud_depth = 45, .cloud_height = 1200, .fog_density = 0.00002, .fog_falloff = 300, .fog_tint = .{ 0.72, 0.95, 1.2 }, .wind_direction = std.math.pi };
    app.environment.grade = .{ .white = .{ 0.89, 1, 1.38 }, .power = @splat(1.75), .saturation = 0.9 };
    app.environment.lens.shutter = 0.67 / 25.0;
    const lift = std.math.degreesToRadians(3.49);
    const lean = std.math.degreesToRadians(2.4);
    app.camera = .{ .position = .{ 0, 2.3, 0 }, .target = .{ 0, 2.3 + @sin(lift), -@cos(lift) }, .up = .{ -@sin(lean), @cos(lean), 0 }, .fov_y = 2 * std.math.atan(@as(f32, 540.0 / 3214.0)) };
}

/// Trees side by side up the hill, as far to either side as one sees it.
fn wooded(app: *bagel.App) !void {
    const gpa = app.allocator;
    var random: std.Random.DefaultPrng = .init(5);
    const r = random.random();
    var trees: std.ArrayList(bagel.Instance) = .empty;
    defer trees.deinit(gpa);
    var far: f32 = hills.wood_from;
    while (far < hills.wood_to) : (far += 9) {
        const apart = 9 / far;
        var aside: f32 = -0.36;
        while (aside < 0.36) : (aside += apart) {
            // The large tree hides the rest.
            if (aside > -0.24 and aside < 0.02) continue;
            const z = far + 9 * r.float(f32);
            const x = aside + apart * r.float(f32);
            var tree = on(x * z, -z, 360 * r.float(f32), 0.7 + 0.6 * r.float(f32));
            tree.position[1] = hills.hill(x, z) - 0.5;
            try trees.append(gpa, tree);
        }
    }
    // A few bushes stand about on the meadow.
    for (0..14) |_| {
        const x = 0.03 + 0.3 * r.float(f32);
        const z = 480 + 460 * r.float(f32);
        var bush = on(x * z, -z, 360 * r.float(f32), 0.15 + 0.25 * r.float(f32));
        bush.position[1] = hills.hill(x, z) - 0.2;
        try trees.append(gpa, bush);
    }
    try app.addInstances(try app.addBakedMesh("far_tree"), trees.items);
}

/// Short turf before the path, and behind it more that is long and half dry.
fn turf(app: *bagel.App) !void {
    const gpa = app.allocator;
    var random: std.Random.DefaultPrng = .init(6);
    const r = random.random();
    var tufts: [2]std.ArrayList(bagel.Instance) = @splat(.empty);
    defer for (&tufts) |*t| t.deinit(gpa);
    var far: f32 = 19;
    while (far < 45) {
        const rough = far > 31;
        const apart: f32 = if (rough) 0.25 else 0.15;
        defer far += apart;
        var x: f32 = -0.34 * far;
        while (x < 0.34 * far) : (x += apart) {
            const at: [2]f32 = .{ x + apart * r.float(f32), far + apart * r.float(f32) };
            if (at[1] > 30.9 and at[1] < 33.4 and at[0] < 0) continue;
            // Patches of it nobody has mown.
            const patch = 0.5 + 0.25 * (@sin(1.7 * at[0] + 0.9 * at[1]) + @sin(2.9 * at[1] - 1.1 * at[0] + 1));
            const long = r.float(f32) < if (rough) 0.3 + 0.6 * patch else 0.12 * patch * patch * patch;
            try tufts[@intFromBool(long)].append(gpa, on(at[0], -at[1], 360 * r.float(f32), 0.7 + 0.6 * r.float(f32)));
        }
    }
    for (tufts, [_][]const u8{ "turf", "turf_long" }) |t, name| {
        const mesh = try app.addBakedMesh(name);
        app.setWind(mesh, .{ .limp = 0.8, .branch = 1 }, .{ .limp = 0.8, .branch = 1, .flutter = 1 });
        try app.addInstances(mesh, t.items);
    }
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.input.held(.z)) wind = @max(0, wind - 3 * dt);
    if (app.input.held(.x)) wind = @min(20, wind + 3 * dt);
    app.environment.weather.wind_speed = wind;
    app.environment.exposure = app.environment.meteredExposure();
}
