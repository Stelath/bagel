const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const hand = @import("hand.zig");

const eye = 1.85;
const stand: [2]f32 = .{ 0, 100 };
const pitch = -0.0935;
const fov_y = 0.651;

const Shrub = struct { []const u8, f32, f32, f32, f32, f32 };
const hedge = [_]Shrub{
    .{ "bush", 12.6, 37.8, 0, 1.5, 0.3 },
    .{ "bush_other", 14.6, 38.0, 70, 1.62, 0.3 },
    .{ "bush", 16.0, 39.0, 140, 1.45, 0.4 },
    .{ "bush_other", 14.0, 40.4, 200, 1.55, 0.3 },
    .{ "bush", 19.0, 40.2, 300, 1.45, 0.4 },
    .{ "bare_bush", 18.6, 37.2, 20, 1.08, 0.1 },
    .{ "bare_bush", 15.8, 41.6, 200, 1.0, 0.1 },
    .{ "bush", 23.0, 39.0, 290, 1.65, 0.3 },
    .{ "bush_other", 25.8, 38.4, 30, 1.65, 0.3 },
};

var world: *bagel.World = undefined;
var me: bagel.Walker = .{ .yaw = -std.math.pi / 2.0, .pitch = pitch };
var held: ?f32 = null;

pub fn option(name: []const u8, value: []const u8) !bool {
    if (!std.mem.eql(u8, name, "--hand")) return false;
    held = try std.fmt.parseFloat(f32, value);
    return true;
}

pub fn init(app: *bagel.App) !void {
    world = try app.openWorld(400);
    try app.drawWorld(&.{});
    try app.extras().ground.draw(app, &.{
        .{ .set = "crop", .map = "crop", .blades = .{ .density = 1000, .height = 0.86, .colour = .{ 0.040, 0.092, 0.020 }, .ears = .{ .long = 0.21, .colour = .{ 0.235, 0.315, 0.072 } } } },
        .{ .set = "soil", .map = "soil", .blades = .{ .density = 160, .height = 0.16, .colour = .{ 0.16, 0.17, 0.04 } } },
    });
    for (hedge) |s| {
        const mesh = try app.addBakedMesh(s[0]);
        app.setWind(mesh, .{ .bend = 1.4, .branch = 1 }, .{ .bend = 1.4, .branch = 1, .flutter = 1 });
        _ = try app.addInstance(mesh, .{ .position = .{ s[1], world.ground.height(s[1], stand[1] - s[2]) - s[5], stand[1] - s[2] }, .scale = s[4], .rotation = math.axisAngle(.{ 0, 1, 0 }, std.math.degreesToRadians(s[3])) });
    }
    const e = &app.environment;
    e.latitude = -45;
    e.day_of_year = 300;
    e.time_of_day = 9.2;
    e.weather = .{ .cirrus = 1.1, .cirrus_cover = 1, .cirrus_speed = 8, .wind_speed = 4, .wind_direction = 2.9 };
    e.atmosphere.mie_scattering = 3e-5;
    e.ground_albedo = .{ 0.12, 0.17, 0.05 };
    e.exposure_compensation = 2.3;
    e.grade = .{ .slope = .{ 0.97, 1.02, 1.0 }, .saturation = 1.3 };
    e.tone_curve = .agx_detail;
    e.exposure = e.meteredExposure();
    app.setQuality(.native);
    app.extras().ground.grass.?.range_scale = 2.6;
    app.setEffects(.{ .contact_shadows = true, .soft_shadows = true });
    app.camera.fov_y = fov_y;
    app.camera.near = 0.05;
    app.camera.position = .{ stand[0], world.ground.height(stand[0], stand[1]) + eye, stand[1] };
    look(app);
}

fn look(app: *bagel.App) void {
    var sway: [3]f32 = @splat(0);
    if (held) |t| sway = hand.at(t);
    const way: bagel.Walker = .{ .yaw = me.yaw + sway[0], .pitch = me.pitch - sway[1] };
    app.camera.target = app.camera.position + way.look() * @as(math.Vec3, @splat(100));
    app.camera.up = .{ -@sin(way.yaw) * @sin(sway[2]), @cos(sway[2]), @cos(way.yaw) * @sin(sway[2]) };
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (v > 0) return error.InvalidView;
    if (held) |*t| t.* += dt;
    if (app.input.pressed(.h)) held = if (held == null) 0 else null;
    const step = me.step(&app.input, dt);
    if (math.length(step) > 0) {
        const p = &app.camera.position;
        p.* += step;
        p[1] = world.ground.height(p[0], p[2]) + eye;
    }
    look(app);
}
