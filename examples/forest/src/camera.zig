//! Forest walk and fly camera, time controls and repeatable capture positions.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const reserve = @import("reference.zig");
var reference = false;
var stop_held = false;
var toggle_held = false;
pub var walking = false;
var current: ?usize = null;

fn goToStop(app: *bagel.App, index: usize) void {
    const stop = reserve.stops[index];
    walking = stop.height < 2; // a stop at standing height opens on foot
    place(app, .{ .eye = .{ stop.x, world.ground.height(stop.x, stop.z) + stop.height, stop.z }, .yaw = stop.yaw, .pitch = stop.pitch });
    app.camera.fov_y = stop.fov;
    // The benchmark comes here every frame, and may have set its own hour.
    if (current != index) {
        app.environment.time_of_day = stop.hour;
        app.environment.exposure = app.environment.meteredExposure();
    }
    current = index;
}

/// Metres per second, and with Shift held.
const fly_speed = 30;
const fast_speed = 150;
/// Radians per window coordinate of mouse movement.
const look_speed = 0.003;
/// Hours of the day per second while an arrow key is held.
const hours_per_second = 2;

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

pub fn init(app: *bagel.App, scene: *bagel.World, use_reserve: bool) void {
    world = scene;
    reference = use_reserve;
    walking = false;
    stop_held = false;
    toggle_held = false;
    views = if (world.index.size > 4096) desktop_views else web_views;
    if (reference) {
        current = null;
        goToStop(app, reserve.start);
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
        const chosen = for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7", .@"8", .@"9", .@"0", .minus }, 0..) |button, k| {
            // 0 is the hilltop, minus the flowering bank.
            if (in.held(button)) break @as(?usize, if (k == 10) 16 else k);
        } else null;
        defer stop_held = chosen != null;
        if (chosen) |k| if (!stop_held) {
            current = null;
            goToStop(app, k);
            app.cameraCut();
            return;
        };
    }
    const toggle = in.held(.f);
    if (toggle and !toggle_held) {
        walking = !walking;
        if (walking) app.cameraCut();
    }
    toggle_held = toggle;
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
    const travel = if (walking) direction(yaw, 0) else forward;
    if (in.held(.w)) move += travel;
    if (in.held(.s)) move -= travel;
    if (in.held(.d)) move += right;
    if (in.held(.a)) move -= right;
    const fast = in.held(.left_shift) or in.held(.right_shift);
    if (walking) {
        // Walk at a constant speed along the slope even when looking straight down.
        const p = &app.camera.position;
        const g = world.ground;
        if (math.length(move) > 0) {
            const unit = math.normalize(move);
            const n = g.normal(p[0], p[2]);
            const grade = (n[0] * unit[0] + n[2] * unit[2]) / n[1];
            const speed: f32 = if (fast) 4.4 else 1.55;
            p.* += unit * @as(math.Vec3, @splat(speed * @min(dt, 0.15) / @sqrt(1 + grade * grade)));
            inline for ([_]usize{ 0, 2 }) |k| p[k] = std.math.clamp(p[k], g.origin, g.origin + world.index.size - g.spacing);
        }
        p[1] = g.triangleHeight(p[0], p[2]) + eye_height;
        std.debug.assert(std.math.isFinite(p[1]));
    } else {
        if (in.held(.e)) move += up;
        if (in.held(.q)) move -= up;
        const speed: f32 = if (fast) fast_speed else if (reference) 5.0 else fly_speed;
        if (math.length(move) > 0) app.camera.position += math.normalize(move) * @as(math.Vec3, @splat(speed * dt));
        const p = app.camera.position;
        app.camera.position[1] = @max(p[1], world.ground.height(p[0], p[2]) + @as(f32, if (reference) 1.2 else eye_height));
    }
    app.camera.target = app.camera.position + forward * @as(math.Vec3, @splat(128));
}

fn place(app: *bagel.App, v: View) void {
    yaw = v.yaw;
    pitch = v.pitch;
    app.camera.position = v.eye;
    // A one-metre sight line quantises turns at kilometre-scale coordinates.
    app.camera.target = v.eye + direction(v.yaw, v.pitch) * @as(math.Vec3, @splat(128));
}

/// Yaw 0 looks east (+x), turning towards south (+z).
fn direction(y: f32, p: f32) math.Vec3 {
    return .{ @cos(p) * @cos(y), @sin(p), @cos(p) * @sin(y) };
}
