//! Three places, each made after a photo: a beach near sunset, a headland in flower under grey cloud, a waterfall in a
//! wood. `--view 0`, `1` and `2`, or the keys 1 to 3, stand where the photos were taken.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const falls = @import("falls.zig");
const sound = @import("sound.zig");

/// Where a camera stands, as its site's frame in tools/sites, and the light there.
const Stop = struct {
    x: f32,
    z: f32,
    yaw: f32,
    /// Metres of the eye over the ground.
    eye: f32,
    pitch: f32,
    fov: f32,
    hour: f32,
    day: f32,
    latitude: f32,
    weather: bagel.Weather = .clear,
    compensation: f32 = 0,
};

const degrees = std.math.rad_per_deg;
const stops = [_]Stop{
    .{ .x = 60, .z = 330, .yaw = -2.478, .eye = 1.65, .pitch = 2.1 * degrees, .fov = 28.4 * degrees, .hour = 18.354, .day = 208, .latitude = 45, .weather = .{ .wind_speed = 3.2, .wind_direction = -0.9 } },
    .{ .x = 40, .z = -330, .yaw = -0.12, .eye = 1.7, .pitch = -0.5 * degrees, .fov = 39 * degrees, .hour = 12.979, .day = 224, .latitude = 45, .weather = .overcast },
    .{ .x = 300, .z = 60, .yaw = 0.4, .eye = 1.65, .pitch = 7.5 * degrees, .fov = 34.6 * degrees, .hour = 15, .day = 200, .latitude = 45, .weather = .{ .wind_speed = 1.4, .wind_direction = 1.9 } },
};

var world: *bagel.World = undefined;
var current: ?usize = null;
var yaw: f32 = 0;
var pitch: f32 = 0;

pub fn init(app: *bagel.App) !void {
    world = try app.openWorld(700);
    const kinds = try app.allocator.alloc(bagel.WorldKind, world.index.kinds.count);
    defer app.allocator.free(kinds);
    for (kinds, 0..) |*k, i| {
        const name = world.index.kinds.get(i);
        k.* = .{ .kind = name, .mesh = name, .wind = .{ .wood = .wood, .foliage = .foliage } };
    }
    try app.drawWorld(.{ .kinds = kinds, .ground = &.{
        .{ .set = "sand", .map = "ground_sand", .excludes_grass = true, .relief = 0.03 },
        .{ .set = "meadow", .map = "ground_meadow", .blades = .{ .density = 500, .height = 0.4, .colour = .{ 0.064, 0.138, 0.012 } } },
        .{ .set = "litter", .map = "ground_litter" },
        .{ .set = "moss", .map = "ground_moss" },
        .{ .set = "rock", .map = "ground_rock", .excludes_grass = true, .relief = 0.036 },
    } });
    try falls.pour(app, world.ground, stops[2].x, stops[2].z, stops[2].yaw);
    var frames: [stops.len]sound.Frame = undefined;
    for (&frames, stops) |*f, s| f.* = .{ .x = s.x, .z = s.z, .yaw = s.yaw };
    try sound.init(app, world, frames);
    app.setQuality(.native);
    app.environment.tone_curve = .agx_detail;
    go(app, 0);
}

/// Called by the entry point once a frame of a run with sound, after the camera has moved.
pub fn listen(app: *bagel.App, dt: f32) void {
    sound.update(app, current.?, dt);
}

fn go(app: *bagel.App, index: usize) void {
    const s = stops[index];
    if (current == index) return;
    current = index;
    yaw = s.yaw;
    pitch = s.pitch;
    app.camera.fov_y = s.fov;
    app.camera.position = .{ s.x, world.ground.height(s.x, s.z) + s.eye, s.z };
    look(app);
    const e = &app.environment;
    e.time_of_day = s.hour;
    e.day_of_year = s.day;
    e.latitude = s.latitude;
    e.weather = s.weather;
    e.exposure_compensation = s.compensation;
    e.exposure = e.meteredExposure();
    app.cameraCut();
}

fn look(app: *bagel.App) void {
    app.camera.target = app.camera.position + direction() * @as(math.Vec3, @splat(128));
}

/// Yaw 0 looks east (+x), turning towards south (+z).
fn direction() math.Vec3 {
    return .{ @cos(pitch) * @cos(yaw), @sin(pitch), @cos(pitch) * @sin(yaw) };
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| return if (v < stops.len) go(app, v) else error.InvalidView;
    const in = &app.input;
    for ([_]bagel.Key{ .@"1", .@"2", .@"3" }, 0..) |key, i| if (in.held(key)) {
        current = null;
        return go(app, i);
    };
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
    if (math.length(move) > 0) {
        const speed: f32 = if (in.held(.left_shift)) 6 else 1.6;
        const p = &app.camera.position;
        p.* += math.normalize(move) * @as(math.Vec3, @splat(speed * @min(dt, 0.1)));
        // On the ground, and no deeper than wading.
        p[1] = @max(world.ground.height(p[0], p[2]), -0.6) + 1.65;
    }
    look(app);
}
