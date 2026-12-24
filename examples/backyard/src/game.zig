//! A backyard and the house beside it, after a one-minute film rendered by path tracing (see README.md). Walk about in it,
//! or with `--film SECOND`, or by the key F, look through the film's own camera.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const film = @import("film.zig");
const house = @import("house.zig");

/// Where a walker starts: up from the armchair, facing the garden.
const start: math.Vec3 = .{ -1.7, 1.68, 3.6 };
/// The film's stops are over light in its own units; this is the exposure value they are counted down from.
const film_exposure = 10.35;

/// Set by `--film`: the second it starts at.
var from: ?f32 = null;
/// Seconds into the film while it plays.
var playing: ?f32 = null;
var pressed = false;
var yaw: f32 = -std.math.pi / 2.0;
var pitch: f32 = 0;

/// Called by the entry point for an option that is not the engine's own.
pub fn option(name: []const u8, value: []const u8) !bool {
    if (!std.mem.eql(u8, name, "--film")) return false;
    from = try std.fmt.parseFloat(f32, value);
    return true;
}

pub fn init(app: *bagel.App) !void {
    _ = try app.openWorld(200);
    const modelled = house.present();
    try app.drawWorld(.{ .kinds = &.{}, .ground = &.{
        .{ .set = "lawn", .map = "lawn", .blades = if (modelled) null else .{ .density = 2600, .height = 0.05, .colour = .{ 0.09, 0.15, 0.035 } } },
        .{ .set = "soil", .map = "soil", .excludes_grass = true },
    } });
    try house.build(app);
    const e = &app.environment;
    // A late afternoon sun 35 degrees up, 32 degrees left of straight out of the door: south of the equator, as the door looks north.
    e.latitude = -35;
    e.day_of_year = sun[0];
    e.time_of_day = sun[1];
    e.weather = .{ .cloud_cover = 0.1, .cloud_depth = 8, .cloud_height = 1600, .cloud_thickness = 300, .cloud_size = 1.5, .wind_speed = 2.5, .wind_direction = 0.35 };
    // The clouds as they lie in the film: a few behind the house, and clear sky about the sun.
    e.seconds = 1200;
    // The film's blue. Its sky gives level ground 0.28 of what its sun gives a wall it faces, most of that from great white
    // clouds overhead that it never shows; this air gives 0.15.
    e.atmosphere.mie_scattering = 0.5e-4;
    e.atmosphere.mie_absorption = 0.04e-4;
    e.sky_light = 3;
    // Lawns, earth and roofs, which send far less back up into crowns and eaves than bare ground.
    e.ground_albedo = .{ 0.07, 0.085, 0.045 };
    e.exposure = e.meteredExposure();
    // Seen as someone walking there would, not as a camera.
    e.eyes = .{};
    // What the eye itself scatters, young and healthy (CIE 1999): it lifts dark leaves before a bright sky.
    e.lens.glare = 0.035;
    e.tone_curve = .cones;
    app.setQuality(.native);
    app.setEffects(.{ .rooms = true, .contact_shadows = true, .soft_shadows = true });
    app.camera.near = 0.02;
    app.camera.position = start;
    playing = from;
    try show(app);
}

/// The day of the year and the hour at which the sun stands so.
const sun = [2]f32{ 118.1, 13.77 };

pub fn update(app: *bagel.App, dt: f32) !void {
    // A view of the bench or of `--view` is a frame of the film, which then plays on.
    if (app.bench_view) |v| if (dt == 0) {
        playing = @as(f32, @floatFromInt(v)) / film.rate;
    };
    if (app.input.held(.f) and !pressed) {
        playing = if (playing == null) from orelse 0 else null;
        app.cameraCut();
    }
    pressed = app.input.held(.f);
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
    if (in.buttonHeld(.right)) {
        yaw += in.mouse_delta[0] * 0.003;
        pitch = std.math.clamp(pitch - in.mouse_delta[1] * 0.003, -1.5, 1.5);
    }
    const ahead: math.Vec3 = .{ @cos(yaw), 0, @sin(yaw) };
    const right: math.Vec3 = .{ -@sin(yaw), 0, @cos(yaw) };
    var move: math.Vec3 = @splat(0);
    if (in.held(.w)) move += ahead;
    if (in.held(.s)) move -= ahead;
    if (in.held(.d)) move += right;
    if (in.held(.a)) move -= right;
    const p = &app.camera.position;
    if (math.length(move) > 0) p.* += math.normalize(move) * @as(math.Vec3, @splat((if (in.held(.left_shift)) @as(f32, 4) else 1.3) * @min(dt, 0.1)));
    // Up and down the step at the door without a jolt.
    const floor = house.floor(p[0], p[2]) + 1.68;
    p[1] += (floor - p[1]) * (1 - @exp(-12 * dt));
    app.camera.target = p.* + math.Vec3{ @cos(pitch) * @cos(yaw), @sin(pitch), @cos(pitch) * @sin(yaw) };
    try house.swing(app, 97 * std.math.rad_per_deg, 0);
    try house.pose(app, null);
}

/// Looks through the film's camera at `playing`, with its door, its focus and its exposure.
fn show(app: *bagel.App) !void {
    const t = playing orelse return;
    if (film.moments.len == 0) return;
    const m = film.at(t);
    const c = &app.camera;
    c.position = m.eye;
    c.target = c.position + @as(math.Vec3, m.ahead);
    c.up = m.up;
    c.fov_y = m.fov;
    // Where the film leaves him, a walker goes on.
    yaw = std.math.atan2(m.ahead[2], m.ahead[0]);
    pitch = std.math.asin(std.math.clamp(m.ahead[1], -1, 1));
    const e = &app.environment;
    e.follow_scene = 0;
    e.exposure = film_exposure - m.stops;
    e.lens = .{ .glare = 0.02, .aperture = m.pupil, .focus = m.focus, .corner_softness = 1.2 };
    try house.swing(app, m.door, m.lever);
    try house.pose(app, t);
}
