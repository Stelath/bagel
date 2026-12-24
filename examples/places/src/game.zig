//! Three places, each made after a photo: a beach near sunset, a headland in flower under grey cloud, a waterfall in a
//! wood. `--view 0`, `1` and `2`, or the keys 1 to 3, stand where the photos were taken; `--walk SECOND`, or the key F,
//! walks down the beach.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const falls = @import("falls.zig");
const plants = @import("plants.zig");
const sound = @import("sound.zig");
const walk = @import("walk.zig");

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
    air: bagel.Atmosphere,
    /// What the land and water around send back up into the air.
    albedo: math.Vec3,
    /// Of the weather's clock, when the clouds stand as in the photo; other winds or cloud sizes need another.
    seconds: f64,
    /// Null where none is in view.
    sea: ?bagel.WorldSea = null,
};

/// The camera each place is taken with, and how its picture is graded.
const Look = struct {
    curve: bagel.ToneCurve = .agx_detail,
    compensation: f32 = 0,
    lens: bagel.Lens,
    grade: bagel.Grade,
};

const degrees = std.math.rad_per_deg;
const stops = [_]Stop{
    // Sea haze lying low, a few streaks of ice cloud.
    .{ .x = 60, .z = 330, .yaw = -2.478, .eye = 1.65, .pitch = 2.1 * degrees, .fov = 28.4 * degrees, .hour = 18.354, .day = 208, .latitude = 45, .weather = .{ .cirrus = 0.45, .cirrus_cover = 0.7, .cirrus_speed = 13, .wind_speed = 3.2 }, .air = .{ .mie_scattering = 3.2e-5, .mie_absorption = 1.5e-6, .mie_scale_height = 500, .mie_anisotropy = 0.78 }, .albedo = .{ 0.12, 0.13, 0.14 }, .seconds = 29005.1, .sea = .{ .wind_speed = 13, .wind_direction = -0.9, .fetch = 420, .swell = 0.23, .period = 4.8, .tide = 0.7, .medium = .{ .absorption = .{ 1.25, 1.0, 1.75 }, .scattering = .{ 0.21, 0.22, 0.12 } } } },
    // A closed sheet drawn out into bands across the view, haze thickest on the water.
    .{ .x = 40, .z = -330, .yaw = -0.12, .eye = 1.7, .pitch = -0.5 * degrees, .fov = 39 * degrees, .hour = 12.979, .day = 224, .latitude = 45, .weather = .{ .cloud_cover = 1, .cloud_depth = 60, .cloud_height = 1200, .cloud_size = 3, .cloud_stretch = 1.5, .wind_speed = 5, .wind_direction = 1.45, .fog_density = 6e-5, .fog_falloff = 400, .mist_density = 2e-4, .mist_falloff = 25 }, .air = .{ .mie_scattering = 3e-5 }, .albedo = .{ 0.09, 0.12, 0.09 }, .seconds = 3780, .sea = .{ .wind_speed = 2, .wind_direction = -0.6, .fetch = 2500, .swell = 0.05, .medium = .{ .absorption = .{ 0.6, 0.28, 0.34 }, .scattering = .{ 0.055, 0.07, 0.062 } } } },
    // Small broken cloudlets; the bluer air is the forest sample's.
    .{ .x = 300, .z = 60, .yaw = 3.51, .eye = 1.65, .pitch = 7.5 * degrees, .fov = 34.6 * degrees, .hour = 14.4, .day = 230, .latitude = 45, .weather = .{ .cloud_cover = 0.1, .cloud_depth = 0.25, .cloud_height = 2200, .cloud_thickness = 60, .cloud_size = 0.38, .wind_speed = 3.5, .wind_direction = 2.3 }, .air = .{ .rayleigh_scattering = .{ 5.802e-6, 15.4e-6, 37e-6 }, .mie_scattering = 5e-5, .mie_absorption = 4e-6, .mie_anisotropy = 0.77 }, .albedo = .{ 0.1, 0.13, 0.06 }, .seconds = 942.86 },
};

const looks = [_]Look{
    .{
        .compensation = -0.6,
        .lens = .{ .glare = 0.008, .corner_softness = 1.4, .distortion = 0.018, .vignette = 0.1, .grain = 0.004 },
        .grade = .{ .white = .{ 0.82, 1, 1.19 }, .offset = .{ -0.012, -0.01, -0.004 }, .power = .{ 0.92, 0.93, 0.9 } },
    },
    .{
        .curve = .agx,
        .compensation = 1.25,
        .lens = .{ .glare = 0.03, .aperture = 0.006, .focus = 14, .softness = 1.2, .corner_softness = 3.2, .distortion = 0.018, .vignette = 0.35, .grain = 0.006 },
        .grade = .{ .mix = .{ .{ 1.051, -0.024, -0.027 }, .{ 0.005, 0.993, 0.002 }, .{ 0.012, -0.005, 0.993 } }, .slope = .{ 1.1, 1.09, 1.18 }, .offset = .{ 0.02, 0.032, -0.03 }, .power = .{ 1.3, 1.35, 1.4 } },
    },
    .{
        .compensation = 1.15,
        .lens = .{ .glare = 0.02, .aperture = 0.012, .focus = 30, .corner_softness = 0.8, .distortion = 0.018, .vignette = 0.3, .grain = 0.004 },
        .grade = .{ .slope = .{ 0.99, 1, 1 }, .offset = .{ 0.051, 0.055, 0.03 }, .power = .{ 1.16, 1.2, 1.1 } },
    },
};

/// The walk's: the photo's own curve swallows what lies in the shade.
const walk_look: Look = .{
    .compensation = 0.35,
    .lens = .{ .glare = 0.008, .corner_softness = 0.8, .distortion = 0.018, .vignette = 0.1, .grain = 0.004 },
    .grade = .{ .white = .{ 0.88, 1, 1.1 }, .power = .{ 0.85, 0.86, 0.85 } },
};

var world: *bagel.World = undefined;
var current: ?usize = null;
var yaw: f32 = 0;
var pitch: f32 = 0;
/// Set by `--walk`: the second it starts at.
var from: ?f32 = null;
/// Seconds into the walk while it goes on.
var walking: ?f32 = null;
var pressed = false;

/// Called by the entry point for an option that is not the engine's own.
pub fn option(name: []const u8, value: []const u8) !bool {
    if (!std.mem.eql(u8, name, "--walk")) return false;
    from = try std.fmt.parseFloat(f32, value);
    return true;
}

pub fn init(app: *bagel.App) !void {
    world = try app.openWorld(700);
    const kinds = try app.allocator.alloc(bagel.WorldKind, world.index.kinds.count);
    defer app.allocator.free(kinds);
    for (kinds, 0..) |*k, i| {
        const name = world.index.kinds.get(i);
        // Stone stays still, and in its triangles to the last few pixels; only the cliff's shade needs its voxel form.
        k.* = plants.drawing(name) orelse if (std.mem.startsWith(u8, name, "rock_")) .{ .kind = name, .mesh = name, .switch_px = 4, .voxels = std.mem.startsWith(u8, name, "rock_cliff") } else .{ .kind = name, .mesh = name, .wind = .{ .wood = .wood, .foliage = .foliage } };
    }
    try app.drawWorld(.{ .kinds = kinds, .ground = &.{
        .{ .set = "sand", .map = "ground_sand", .excludes_grass = true, .varied = true },
        .{ .set = "crust", .map = "ground_crust", .excludes_grass = true, .varied = true },
        .{ .set = "meadow", .map = "ground_meadow", .blades = .{ .density = 500, .height = 0.4, .colour = .{ 0.060, 0.094, 0.022 } } },
        .{ .set = "turf", .map = "ground_turf", .blades = .{ .density = 900, .height = 0.42, .colour = .{ 0.235, 0.330, 0.060 } } },
        .{ .set = "straw", .map = "ground_straw", .blades = .{ .density = 900, .height = 0.48, .colour = .{ 0.400, 0.420, 0.140 } } },
        .{ .set = "litter", .map = "ground_litter" },
        .{ .set = "moss", .map = "ground_moss" },
        .{ .set = "rock", .map = "ground_rock", .excludes_grass = true, .relief = 0.036 },
    } });
    try app.setSea(stops[0].sea);
    try @import("prints.zig").press(app, world, photo(0));
    try falls.pour(app, stops[2].yaw);
    try @import("built.zig").build(app, photo(0), photo(1));
    var frames: [stops.len]sound.Frame = undefined;
    for (&frames, stops) |*f, s| f.* = .{ .x = s.x, .z = s.z, .yaw = s.yaw };
    try sound.init(app, world, frames);
    app.setEffects(.{ .contact_shadows = true, .soft_shadows = true });
    app.setQuality(.native);
    try go(app, 0);
    walking = from;
    if (from != null) {
        show(app, walk_look);
        stroll(app);
    }
}

fn photo(stop: usize) @import("built.zig").Photo {
    const s = stops[stop];
    return .{ .eye = .{ s.x, world.ground.height(s.x, s.z) + s.eye, s.z }, .yaw = s.yaw, .pitch = s.pitch, .fov = s.fov };
}

/// Called by the entry point once a frame of a run with sound, after the camera has moved.
pub fn listen(app: *bagel.App, dt: f32) void {
    sound.update(app, stops[current.?].sea orelse .{}, dt);
}

fn go(app: *bagel.App, index: usize) !void {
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
    e.atmosphere = s.air;
    e.ground_albedo = s.albedo;
    e.seconds = s.seconds;
    show(app, looks[index]);
    // In deep shade it opens up, as an eye does; the photos' own views are as bright as open ground.
    e.follow_scene = 0.7;
    try app.setSea(s.sea);
    app.cameraCut();
}

fn show(app: *bagel.App, l: Look) void {
    const e = &app.environment;
    e.tone_curve = l.curve;
    e.exposure_compensation = l.compensation;
    e.lens = l.lens;
    e.grade = l.grade;
    e.exposure = e.meteredExposure();
}

/// The walk's view at `walking`; where it ends, a walker goes on.
fn stroll(app: *bagel.App) void {
    const p = walk.at(world, .{ stops[0].x, stops[0].z, stops[0].yaw }, walking.?);
    yaw = p.yaw;
    pitch = p.pitch;
    app.camera.position = p.eye;
    app.camera.fov_y = walk.fov;
    app.camera.up = .{ -@sin(yaw) * @sin(p.roll), @cos(p.roll), @cos(yaw) * @sin(p.roll) };
    app.environment.lens.aperture = 0;
    look(app);
}

fn look(app: *bagel.App) void {
    app.camera.target = app.camera.position + direction() * @as(math.Vec3, @splat(128));
}

/// Yaw 0 looks east (+x), turning towards south (+z).
fn direction() math.Vec3 {
    return .{ @cos(pitch) * @cos(yaw), @sin(pitch), @cos(pitch) * @sin(yaw) };
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (walking == null) return if (v < stops.len) try go(app, v) else error.InvalidView;
    const in = &app.input;
    if (in.held(.f) and !pressed) {
        try go(app, 0);
        walking = if (walking == null) from orelse 0 else null;
        show(app, if (walking == null) looks[0] else walk_look);
        app.camera.up = .{ 0, 1, 0 };
        app.cameraCut();
    }
    pressed = in.held(.f);
    if (walking) |*t| {
        t.* += dt;
        if (t.* <= walk.seconds) return stroll(app);
        walking = null;
        app.camera.up = .{ 0, 1, 0 };
    }
    for ([_]bagel.Key{ .@"1", .@"2", .@"3" }, 0..) |key, i| if (in.held(key)) {
        current = null;
        return try go(app, i);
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
        // The photo's focus is for its own spot: a walker sees all of it sharp.
        const away = std.math.hypot(p[0] - stops[current.?].x, p[2] - stops[current.?].z);
        app.environment.lens.aperture = looks[current.?].lens.aperture * std.math.clamp(1.5 - away, 0, 1);
    }
    look(app);
}
