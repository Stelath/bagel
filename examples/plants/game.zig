//! Plants made from code, in a row. Keys 1 to 9 pick one; the arrows go round it and nearer, W and S look up and down it;
//! Q and E move the sun, Z and X the wind. `--view 0` and on do the same, three views of each: all of it, from three metres
//! at eye height, and from afar.
const std = @import("std");
const bagel = @import("bagel");
const V = bagel.math.Vec3;

/// Where one stands, and the sphere about it.
const Bed = struct { x: f32, middle: V, radius: f32 };
var beds: [bagel.mesh_names.len - 1]Bed = undefined;

var shown: ?u32 = null;
var bed: usize = 0;
/// What one looks at, metres from the bed, how far away from it, and radians round it and up.
var at: V = undefined;
var away: f32 = undefined;
var turn: f32 = 0;
var up: f32 = undefined;
var hour: f32 = 10.5;
var wind: f32 = 5;

pub fn init(app: *bagel.App) !void {
    var turf: [71 * 71]bagel.Instance = undefined;
    for (&turf, 0..) |*t, i| t.* = .{ .position = .{ 6.4 * (@as(f32, @floatFromInt(i % 71)) - 35), 0, 6.4 * (@as(f32, @floatFromInt(i / 71)) - 35) }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } };
    try app.addInstances(try app.addBakedMesh(bagel.mesh_names[0]), &turf);
    var x: f32 = 0;
    for (bagel.mesh_names[1..], &beds, 0..) |name, *b, i| {
        const mesh = try app.addBakedMesh(name);
        const baked = app.renderer.baked.items[app.renderer.meshes.items[mesh].baked];
        const s = baked.bounds;
        if (i > 0) x += s[3];
        b.* = .{ .x = x, .middle = .{ s[0], s[1], s[2] }, .radius = s[3] };
        // For `--look`.
        std.log.info("{s}: x {d:.2}, middle {d:.2} high, {d:.2} m to its farthest", .{ name, x, s[1], s[3] });
        x += s[3] + 1;
        // All of a plant bends together, a small one further for its height, and its leaves flutter as well. A stone has none.
        const bend: bagel.WindResponse = if (s[1] + s[3] < 1.5) .{ .limp = 0.35, .branch = 1 } else .{ .bend = std.math.clamp(8 / (s[1] + s[3]), 1, 6), .branch = 1 };
        const grows = for (baked.materials) |m| {
            if (m.two_sided != 0) break true;
        } else false;
        if (grows) app.setWind(mesh, bend, .{ .bend = bend.bend, .limp = bend.limp, .branch = 1, .flutter = 1 });
        _ = try app.addInstance(mesh, .{ .position = .{ b.x, 0, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } });
    }
    app.environment.latitude = 50;
    app.environment.exposure_compensation = 1.2;
    app.camera.fov_y = 0.8;
    app.camera.near = 0.03;
    look(0);
}

fn look(view: u32) void {
    bed = view / 3;
    const b = beds[bed];
    at = b.middle;
    switch (view % 3) {
        0 => {
            away = 1.9 * b.radius;
            up = 0;
        },
        1 => {
            at = .{ 0, @min(b.middle[1], 1.5), 0 };
            away = @min(3, 1.2 * b.radius);
            up = 0.05;
        },
        else => {
            away = 12 * b.radius;
            up = 0;
        },
    }
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (shown != v) {
        if (v >= 3 * beds.len) return error.InvalidView;
        shown = v;
        look(v);
    };
    const keys = &app.input;
    for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7", .@"8", .@"9" }, 0..) |key, i| if (i < beds.len and keys.held(key)) look(@intCast(3 * i));
    if (keys.held(.left)) turn -= dt;
    if (keys.held(.right)) turn += dt;
    if (keys.held(.up)) away = @max(0.2, away * (1 - dt));
    if (keys.held(.down)) away = @min(300, away * (1 + dt));
    if (keys.held(.w)) at[1] += dt * @min(away, 3);
    if (keys.held(.s)) at[1] = @max(0.1, at[1] - dt * @min(away, 3));
    if (keys.held(.q)) hour = @max(6, hour - dt);
    if (keys.held(.e)) hour = @min(18, hour + dt);
    if (keys.held(.z)) wind = @max(0, wind - 3 * dt);
    if (keys.held(.x)) wind = @min(20, wind + 3 * dt);
    app.camera.target = at + V{ beds[bed].x, 0, 0 };
    app.camera.position = app.camera.target + V{ @sin(turn) * @cos(up), @sin(up), @cos(turn) * @cos(up) } * @as(V, @splat(away));
    app.camera.position[1] = @max(app.camera.position[1], 0.15);
    app.environment.time_of_day = hour;
    app.environment.weather.wind_speed = wind;
    app.environment.exposure = app.environment.meteredExposure();
}
