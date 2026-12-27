//! A toy rocket over a toy planet. Up and down climb and sink, from the ground to far out. The planet is this game's own
//! small sky (toy_world.slang) on the engine's planet, and the rocket is lit by the same sun and the light off the ball.
const std = @import("std");
const bagel = @import("bagel");

var height: f64 = 400_000;
var turned: f32 = 0;

pub fn init(app: *bagel.App) !void {
    app.camera.position = .{ 0, 3, 12 };
    app.camera.target = .{ 0, -1.5, 0 };
    app.environment.time_of_day = 15;
    app.environment.ground_albedo = .{ 0.25, 0.45, 0.6 };
    app.environment.atmosphere.rayleigh_scattering = .{ 0, 0, 0 };
    var red = bagel.shapes.box;
    red.color = .{ 0.85, 0.12, 0.08 };
    var white = bagel.shapes.box;
    white.color = .{ 0.9, 0.9, 0.85 };
    const upright: bagel.math.Quat = .{ 0, 0, 0, 1 };
    const body = try app.addMesh(white);
    const trim = try app.addMesh(red);
    for ([_]f32{ -1, 0, 1 }) |y| _ = try app.addInstance(body, .{ .position = .{ 0, y, 0 }, .scale = 1, .rotation = upright });
    _ = try app.addInstance(trim, .{ .position = .{ 0, 1.9, 0 }, .scale = 0.8, .rotation = bagel.math.axisAngle(.{ 0, 1, 0 }, std.math.pi / 4.0) });
    for ([_][2]f32{ .{ 0.8, 0 }, .{ -0.8, 0 }, .{ 0, 0.8 }, .{ 0, -0.8 } }) |at| _ = try app.addInstance(trim, .{ .position = .{ at[0], -1.4, at[1] }, .scale = 0.6, .rotation = upright });
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.input.held(.up)) height = @min((height + 10) * (1 + dt), 40_000_000);
    if (app.input.held(.down)) height = @max(height * (1 - dt), 0);
    turned += dt * 0.02;
    app.environment.planet = .{
        .altitude = height,
        .turn = bagel.math.axisAngle(.{ 1, 0, 0 }, turned),
        .weather = .{ .cloud_cover = 0.45, .cloud_height = 700, .cloud_thickness = 2600 },
        .stillness = 0.5,
        .sea = .{ 0.02, 0.22, 0.6 },
    };
}
