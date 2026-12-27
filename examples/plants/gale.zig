//! Two trees in a gale before a house and a wooded hill, under a dull sky, through a long lens: a picture to hold against films of
//! real ones. Z and X change the wind.
const std = @import("std");
const bagel = @import("bagel");

var wind: f32 = 17;

const Kind = struct { []const u8, []const bagel.Instance };
const kinds = [_]Kind{
    .{ "maple", &.{on(-3.95, -29.8, 0, 1)} },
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
    }
    app.environment.latitude = 48;
    app.environment.time_of_day = 13;
    app.environment.exposure_compensation = 3.1;
    app.environment.tone_curve = .agx_contrast;
    app.environment.weather = .{ .cloud_cover = 1, .cloud_depth = 45, .cloud_height = 1200, .fog_density = 0.0004, .fog_falloff = 300, .wind_direction = std.math.pi };
    app.environment.grade = .{ .white = .{ 0.97, 1, 1.22 }, .power = @splat(1.35) };
    app.environment.lens.shutter = 0.67 / 25.0;
    const lift = std.math.degreesToRadians(3.49);
    const lean = std.math.degreesToRadians(2.4);
    app.camera = .{ .position = .{ 0, 2.3, 0 }, .target = .{ 0, 2.3 + @sin(lift), -@cos(lift) }, .up = .{ -@sin(lean), @cos(lean), 0 }, .fov_y = 2 * std.math.atan(@as(f32, 540.0 / 3214.0)) };
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.input.held(.z)) wind = @max(0, wind - 3 * dt);
    if (app.input.held(.x)) wind = @min(20, wind + 3 * dt);
    app.environment.weather.wind_speed = wind;
    app.environment.exposure = app.environment.meteredExposure();
}
