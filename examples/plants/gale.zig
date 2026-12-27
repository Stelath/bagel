//! Two trees in a gale before a house and a wooded hill, under a dull sky, through a long lens: a picture to hold against films of
//! real ones. Z and X change the wind.
const std = @import("std");
const bagel = @import("bagel");
const hills = @import("gale_hill.zig");

var wind: f32 = 17;

const Kind = struct { []const u8, []const bagel.Instance };
const kinds = [_]Kind{
    .{ "lime", &.{on(-3.95, -29.8, 0, 1)} },
    .{ "birch", &.{on(9.58, -41.8, 60, 1)} },
    .{ "birch_other", &.{on(1.4, -42, 200, 1)} },
    .{ "shrub", &.{ on(3.5, -37, 0, 1.05), on(6.9, -38.6, 80, 1.1), on(8.2, -39.6, 200, 0.85), on(12.6, -41.5, 130, 0.6), on(-9.6, -28, 40, 0.9) } },
    .{ "round", &.{on(14.8, -110, 0, 1.6)} },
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
        app.setWind(mesh, .{ .bend = 1, .branch = 1 }, .{ .bend = 1, .branch = 1, .flutter = 1 });
        try app.addInstances(mesh, k[1]);
        if (std.mem.eql(u8, k[0], "round")) try wooded(app, mesh);
    }
    try turf(app);
    app.environment.latitude = 48;
    app.environment.time_of_day = 13;
    app.environment.exposure_compensation = 3.1;
    app.environment.tone_curve = .agx_contrast;
    app.environment.weather = .{ .cloud_cover = 1, .cloud_depth = 45, .cloud_height = 1200, .fog_density = 0.0001, .fog_falloff = 300, .wind_direction = std.math.pi };
    app.environment.grade = .{ .white = .{ 0.98, 1, 1.28 }, .power = @splat(1.35), .saturation = 0.92 };
    app.environment.lens.shutter = 0.67 / 25.0;
    const lift = std.math.degreesToRadians(3.49);
    const lean = std.math.degreesToRadians(2.4);
    app.camera = .{ .position = .{ 0, 2.3, 0 }, .target = .{ 0, 2.3 + @sin(lift), -@cos(lift) }, .up = .{ -@sin(lean), @cos(lean), 0 }, .fov_y = 2 * std.math.atan(@as(f32, 540.0 / 3214.0)) };
}

/// Trees side by side up the hill, as far to either side as one sees it.
fn wooded(app: *bagel.App, mesh: bagel.MeshId) !void {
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
            var tree = on(x * z, -z, 360 * r.float(f32), 1.5 + 1.2 * r.float(f32));
            tree.position[1] = hills.hill(x, z) - 0.5;
            try trees.append(gpa, tree);
        }
    }
    try app.addInstances(mesh, trees.items);
}

/// Short turf before the path and taller, half dry, behind it.
fn turf(app: *bagel.App) !void {
    const gpa = app.allocator;
    var random: std.Random.DefaultPrng = .init(6);
    const r = random.random();
    var tufts: [2]std.ArrayList(bagel.Instance) = @splat(.empty);
    defer for (&tufts) |*t| t.deinit(gpa);
    var far: f32 = 19;
    while (far < 45) {
        const rough = far > 31;
        const apart: f32 = if (rough) 0.4 else 0.2;
        defer far += apart;
        var x: f32 = -0.34 * far;
        while (x < 0.34 * far) : (x += apart) {
            const at: [2]f32 = .{ x + apart * r.float(f32), far + apart * r.float(f32) };
            if (at[1] > 30.9 and at[1] < 33.4 and at[0] < 0) continue;
            // Patches of it are taller than others.
            const patch = 0.5 + 0.25 * (@sin(1.7 * at[0] + 0.9 * at[1]) + @sin(2.9 * at[1] - 1.1 * at[0] + 1));
            const dry = r.float(f32) < 0.12 + 0.2 * patch;
            const tall: f32 = if (rough) 0.6 + 0.5 * patch else 0.3 + 0.25 * patch;
            try tufts[@intFromBool(dry)].append(gpa, on(at[0], -at[1], 360 * r.float(f32), tall * (0.75 + 0.5 * r.float(f32))));
        }
    }
    for (tufts, [_][]const u8{ "grass", "grass_dry" }) |t, name| {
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
