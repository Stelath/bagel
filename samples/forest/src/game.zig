//! The forest: the baked world (8 km a side on desktop, 2 km in the browser) with its terrain and its trees,
//! shrubs and rocks streamed in around the camera. Until real meshes arrive every kind is the generated tree,
//! shrubs and rocks scaled down. Hold the right mouse button to look, WASD to move, Q and E for down and up,
//! Shift to go faster; the camera stays at eye height or above the ground. The left and right arrows move the
//! time of day back and forward.

const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const reserve = @import("reference.zig");
var reference = false;
var stop_held = false;

fn populated(name: []const u8) bool {
    for (0..world.index.kinds.count) |i| {
        if (std.mem.eql(u8, world.index.kinds.get(i), name)) return world.index.kind_totals[i] != 0;
    }
    return false;
}

fn goToStop(app: *bagel.App, index: usize) void {
    const stop = reserve.stops[index];
    place(app, .{ .eye = .{ stop.x, world.ground.height(stop.x, stop.z) + stop.height, stop.z }, .yaw = stop.yaw, .pitch = stop.pitch });
}

/// Metres per second, and with Shift held.
const fly_speed = 30;
const fast_speed = 150;
/// Radians per window coordinate of mouse movement.
const look_speed = 0.003;
/// Hours of the day per second while an arrow key is held.
const hours_per_second = 2;

/// Trees and shrubs draw from their instances nearer than this, past about 440 m as voxels, and over the engine's
/// 100 m band after it, which the regions kept loaded reach to and no further; past it trees draw from the world's
/// canopy maps (tools/world/canopy.zig).
const handover = 1000;
const world_radius = handover + 100;
/// With `--without canopy`: every region loaded, so instances draw to the horizon.
const horizon_radius = 12_000;
/// The camera's eye stays at least this far above the ground.
const eye_height = 1.7;

/// A camera placed in one world: where it stands and which way it looks.
const View = struct { eye: math.Vec3, yaw: f32, pitch: f32 };

/// Picked from the placement of the worlds of seed 1 (`zig build world`), by world size. `start` shows forest,
/// meadow and hills; the bench views are `App.bench_view`'s 0 (about 150 m above the ground, across forest and
/// meadow to the horizon) and 1 (at eye height in dense forest, looking down the slope). View 2 is `hilltop`.
const Views = struct { start: View, bench: [2]View };
const desktop_views: Views = .{
    .start = .{ .eye = .{ -2867, 200, -2739 }, .yaw = 0.39, .pitch = -0.12 },
    .bench = .{
        .{ .eye = .{ -2867, 144 + 150, -2739 }, .yaw = 0.39, .pitch = -0.1 },
        .{ .eye = .{ -1514.8, 187.7 + eye_height, 2184.7 }, .yaw = std.math.atan2(@as(f32, -0.882), -0.472), .pitch = 0 },
    },
};
const web_views: Views = .{
    .start = .{ .eye = .{ 35, 330, -760 }, .yaw = std.math.pi / 2.0, .pitch = -0.15 },
    .bench = .{
        .{ .eye = .{ 35, 450, -760 }, .yaw = std.math.pi / 2.0, .pitch = -0.2 },
        .{ .eye = .{ -360, 210 + eye_height, 664 }, .yaw = std.math.atan2(@as(f32, -0.985), -0.171), .pitch = 0 },
    },
};

var world: *bagel.World = undefined;
var views: Views = undefined;
/// Bench view 2: at eye height on the world's highest point, looking across it towards its centre.
var hilltop: View = undefined;
var yaw: f32 = 0;
var pitch: f32 = 0;

pub fn init(app: *bagel.App) !void {
    world = try app.openWorld(if (app.canopy) world_radius else horizon_radius);
    reference = populated("pasture_oak");
    const kinds = [_]bagel.WorldKind{
        .{ .kind = "broadleaf", .mesh = "tree", .wind = .{ .wood = .wood, .foliage = .foliage } },
        // Needles flutter less than leaves, and the trunk is stiffer.
        .{ .kind = "conifer", .mesh = "conifer", .wind = .{ .wood = .{ .bend = 0.8, .branch = 0.7 }, .foliage = .{ .bend = 0.8, .branch = 0.7, .flutter = 0.5 } } },
        // The bend grows with height squared, so a bush a metre or two tall needs more of it to be seen to move.
        .{ .kind = "shrub", .mesh = "shrub", .wind = .{ .wood = .{ .bend = 6, .branch = 3 }, .foliage = .{ .bend = 6, .branch = 3, .flutter = 1.5 } } },
        .{ .kind = "fern", .mesh = "fern", .minimum_px = 4, .wind = .{ .wood = .{ .bend = 6, .branch = 3 }, .foliage = .{ .bend = 6, .branch = 3, .flutter = 1.5 } } },
        .{ .kind = "stump", .mesh = "stump", .minimum_px = 4 },
        // Rocks stay clusters at every distance: as voxels their outline blocks against the sky, and their
        // clusters cover very few pixels out at the horizon.
        .{ .kind = "rock", .mesh = "rock", .switch_px = 1e-6, .minimum_px = 3.5 },
        .{ .kind = "beech", .mesh = "beech", .wind = .{ .wood = .wood, .foliage = .foliage } },
        .{ .kind = "birch", .mesh = "birch", .wind = .{ .wood = .wood, .foliage = .foliage } },
        .{ .kind = "pasture_oak", .mesh = "pasture_oak", .wind = .{ .wood = .wood, .foliage = .foliage } },
    };
    const used: usize = if (reference) kinds.len else if (populated("beech")) kinds.len - 2 else kinds.len - 3;
    try app.drawWorld(.{
        .kinds = kinds[0..used],
        // The ground sets build.zig bakes, each over the weight map the world tool writes for it (tools/world/cover.zig).
        .ground = &.{
            .{ .set = "litter", .map = "ground_litter", .relief = if (reference) 0.026 else 0, .blades = if (reference) .{ .rosettes = true, .density = 7, .height = 0.19, .colour = .{ 0.047, 0.112, 0.018 } } else .{ .rosettes = true, .density = 32, .height = 0.32, .colour = .{ 0.074, 0.148, 0.033 } } },
            .{ .set = "meadow", .map = "ground_meadow", .flowers = "density_flowers", .blades = if (reference) .{ .density = 525, .height = 0.32, .colour = .{ 0.068, 0.146, 0.034 } } else .{ .density = 400, .height = 0.35, .colour = .{ 0.085, 0.175, 0.026 } } },
            .{ .set = "moss", .map = "ground_moss" },
            .{ .set = "rock", .map = "ground_rock", .excludes_grass = true, .relief = 0.036 },
            .{ .set = "pebbles", .map = "ground_pebbles", .excludes_grass = true, .relief = 0.054 },
        },
        .canopy = if (app.canopy) .{ .shape = "canopy_shape", .look = "canopy_look", .handover = handover } else null,
        // A clear stream stained a little by the forest: the water's trial's values (docs/plan.md, milestone 13).
        .water = .{ .absorption = .{ 0.9, 0.35, 0.25 }, .scattering = .{ 0.04, 0.05, 0.05 } },
    });
    views = if (world.index.size > 4096) desktop_views else web_views;
    app.environment.exposure_compensation = 0.72;
    app.environment.tone_curve = .agx_contrast;
    // Place the weather layers relative to the lowest terrain.
    app.environment.weather.fog_base += world.index.low;
    // Summer visibility. Preserve the cloudless path and the dense fog presets.
    const sky = &app.environment.weather;
    if (sky.fog_density == 0 and sky.cloud_cover > 0) {
        sky.fog_density = 0.000035;
        sky.fog_falloff = 750;
        sky.cloud_cover *= 0.72;
        sky.cloud_depth *= 0.55;
    }
    app.environment.weather.mist_base += world.index.low;
    if (reference) {
        try reserve.dress(app, world);
        app.setQuality(.native);
        app.environment.tone_curve = .agx_detail;
        app.error_px = 0.74;
        app.renderer.gi.screen_bounce = true;
        app.renderer.shadows.fine_casters = true;
        app.renderer.far.switch_px = 28;
        if (app.renderer.grass) |*g| g.range_scale = 1.55;
        app.camera.fov_y = 0.88;
        app.environment.time_of_day = 8.15;
        app.environment.foliage_variation = 0.80;
        app.environment.tree_height = 15;
        app.environment.ground_albedo = .{ 0.155, 0.185, 0.096 };
        if (sky.cloud_cover == 0 and sky.fog_density == 0 and sky.wetness == 0) {
            sky.cloud_height = 1020;
            sky.cloud_cover = 0.19;
            sky.cloud_depth = 10;
            sky.wind_speed = 2.6;
            sky.wind_direction = 0.65;
            sky.fog_density = 0.00031;
            sky.mist_base = 136;
            sky.mist_density = 0.00039;
            sky.mist_falloff = 29;
            sky.fog_shadow_range = 58;
            sky.fog_falloff = 700;
        }
        sky.cloud_thickness = 275;
        app.environment.atmosphere.rayleigh_scattering = .{ 6.1e-6, 15.2e-6, 41.2e-6 };
        app.environment.exposure_compensation = 1.08;
        app.environment.exposure = app.environment.meteredExposure();
        goToStop(app, 0);
        return;
    }
    const half = world.index.size / 2 * 0.8;
    var top: math.Vec3 = .{ 0, -std.math.inf(f32), 0 };
    for (0..64) |i| for (0..64) |j| {
        const x = -half + 2 * half * @as(f32, @floatFromInt(i)) / 63;
        const z = -half + 2 * half * @as(f32, @floatFromInt(j)) / 63;
        const y = world.ground.height(x, z);
        if (y > top[1]) top = .{ x, y, z };
    };
    hilltop = .{ .eye = top + math.Vec3{ 0, eye_height, 0 }, .yaw = std.math.atan2(-top[2], -top[0]), .pitch = -0.05 };
    place(app, views.start);
}

pub fn update(app: *bagel.App, dt: f32) !void {
    const in = &app.input;
    // Under the canopy the indirect light leaves the frame about 2 EV below open ground: the exposure follows most
    // of that, in the benchmark too.
    app.environment.follow_scene = if (reference) 0.92 else 0.95;
    // The benchmark keeps the engine's fixed environment.
    if (app.bench_view) |v| {
        if (reference) {
            if (v >= reserve.stops.len) return error.InvalidReferenceView;
            return goToStop(app, v);
        }
        if (v > 2) return error.InvalidForestView;
        return place(app, if (v == 2) hilltop else views.bench[v]);
    }
    if (reference) {
        const chosen = for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7" }, 0..) |button, k| {
            if (in.held(button)) break @as(?usize, k);
        } else null;
        defer stop_held = chosen != null;
        if (chosen) |k| if (!stop_held) {
            goToStop(app, k);
            app.renderer.taa.cut();
            return;
        };
    }
    const e = &app.environment;
    if (in.held(.right)) e.time_of_day = @mod(e.time_of_day + hours_per_second * dt, 24);
    if (in.held(.left)) e.time_of_day = @mod(e.time_of_day - hours_per_second * dt, 24);
    e.exposure = e.meteredExposure();
    if (in.buttonHeld(.right)) {
        yaw += in.mouse_delta[0] * look_speed;
        pitch = std.math.clamp(pitch - in.mouse_delta[1] * look_speed, -1.5, 1.5);
    }
    const forward = direction(yaw, pitch);
    const right = math.normalize(math.cross(forward, .{ 0, 1, 0 }));
    const up: math.Vec3 = .{ 0, 1, 0 };
    var move: math.Vec3 = @splat(0);
    if (in.held(.w)) move += forward;
    if (in.held(.s)) move -= forward;
    if (in.held(.d)) move += right;
    if (in.held(.a)) move -= right;
    if (in.held(.e)) move += up;
    if (in.held(.q)) move -= up;
    const speed: f32 = if (in.held(.left_shift) or in.held(.right_shift)) fast_speed else if (reference) 5.0 else fly_speed;
    if (math.length(move) > 0) app.camera.position += math.normalize(move) * @as(math.Vec3, @splat(speed * dt));
    const p = app.camera.position;
    app.camera.position[1] = @max(p[1], world.ground.height(p[0], p[2]) + @as(f32, if (reference) 1.2 else eye_height));
    app.camera.target = app.camera.position + forward;
}

fn place(app: *bagel.App, v: View) void {
    yaw = v.yaw;
    pitch = v.pitch;
    app.camera.position = v.eye;
    app.camera.target = v.eye + direction(v.yaw, v.pitch);
}

/// Yaw 0 looks east (+x), turning towards south (+z).
fn direction(y: f32, p: f32) math.Vec3 {
    return .{ @cos(p) * @cos(y), @sin(p), @cos(p) * @sin(y) };
}
