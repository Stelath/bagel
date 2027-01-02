const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const film = @import("film.zig");
const house = @import("house.zig");

const start: math.Vec3 = .{ -1.7, 1.68, 3.6 };
const film_exposure = 10.35;

var from: ?f32 = null;
var playing: ?f32 = null;
var me: bagel.Walker = .{ .yaw = -std.math.pi / 2.0 };

pub fn option(name: []const u8, value: []const u8) !bool {
    if (!std.mem.eql(u8, name, "--film")) return false;
    from = try std.fmt.parseFloat(f32, value);
    return true;
}

pub fn init(app: *bagel.App) !void {
    _ = try app.openWorld(200);
    const modelled = house.present();
    try app.drawWorld(&.{});
    try app.extras().ground.draw(app, &.{
        .{ .set = "lawn", .map = "lawn", .blades = if (modelled) null else .{ .density = 2600, .height = 0.05, .colour = .{ 0.09, 0.15, 0.035 } } },
        .{ .set = "soil", .map = "soil", .excludes_grass = true },
    });
    try house.build(app);
    const e = &app.environment;
    e.latitude = -35;
    e.day_of_year = sun[0];
    e.time_of_day = sun[1];
    e.weather = .{ .cloud_cover = 0.1, .cloud_depth = 8, .cloud_height = 1600, .cloud_thickness = 300, .cloud_size = 1.5, .wind_speed = 2.5, .wind_direction = 0.35 };
    e.seconds = 1200;
    e.atmosphere.mie_scattering = 0.5e-4;
    e.atmosphere.mie_absorption = 0.04e-4;
    e.sky_light = 3;
    e.ground_albedo = .{ 0.07, 0.085, 0.045 };
    e.exposure = e.meteredExposure();
    e.eyes = .{};
    // What the eye itself scatters, young and healthy (CIE 1999).
    e.lens.glare = 0.035;
    e.tone_curve = .cones;
    app.setQuality(.native);
    app.setEffects(.{ .rooms = true, .contact_shadows = true, .soft_shadows = true });
    app.camera.near = 0.02;
    app.camera.position = start;
    playing = from;
    try show(app);
}

const sun = [2]f32{ 118.1, 13.77 };

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (dt == 0) {
        playing = @as(f32, @floatFromInt(v)) / film.rate;
    };
    if (app.input.pressed(.f)) {
        playing = if (playing == null) from orelse 0 else null;
        app.cameraCut();
    }
    if (playing) |*t| {
        t.* += dt;
        if (t.* < film.seconds()) return show(app);
        playing = null;
    }
    const in = &app.input;
    app.environment.lens = .{};
    app.environment.exposure = app.environment.meteredExposure();
    app.environment.follow_scene = 0.8;
    app.camera.up = .{ 0, 1, 0 };
    app.camera.fov_y = std.math.rad_per_deg * 60;
    const p = &app.camera.position;
    p.* += me.step(in, dt);
    const floor = house.floor(p[0], p[2]) + 1.68;
    p[1] += (floor - p[1]) * (1 - @exp(-12 * dt));
    app.camera.target = p.* + me.look();
    try house.swing(app, 97 * std.math.rad_per_deg, 0);
    try house.pose(app, null);
}

fn show(app: *bagel.App) !void {
    const t = playing orelse return;
    if (film.moments.len == 0) return;
    const m = film.at(t);
    const c = &app.camera;
    c.position = m.eye;
    c.target = c.position + @as(math.Vec3, m.ahead);
    c.up = m.up;
    c.fov_y = m.fov;
    me.yaw = std.math.atan2(m.ahead[2], m.ahead[0]);
    me.pitch = std.math.asin(std.math.clamp(m.ahead[1], -1, 1));
    const e = &app.environment;
    e.follow_scene = 0;
    e.exposure = film_exposure - m.stops;
    e.lens = .{ .glare = 0.02, .aperture = m.pupil, .focus = m.focus, .corner_softness = 1.2 };
    try house.swing(app, m.door, m.lever);
    try house.pose(app, t);
}
