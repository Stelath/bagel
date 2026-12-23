//! Shows one material in the engine's own light: on a trunk, a ball and an upright panel. Keys 1 to 4, or `--view 0`
//! to `3`, pick what the camera looks at; the arrows go round it and nearer; Q and E move the sun.
const std = @import("std");
const bagel = @import("bagel");
const beside = @import("options").beside;

/// Where to stand: what to look at, metres from it, and radians round it and up.
const View = struct { at: bagel.math.Vec3, away: f32, turn: f32 = 0, up: f32 = 0.12, hour: f32 = 13.9 };
const views = [_]View{
    .{ .at = .{ 0, 1.3, 0 }, .away = 6 },
    .{ .at = .{ if (beside) 0.75 else 0, 1.3, 0.4 }, .away = if (beside) 1.7 else 0.9, .turn = if (beside) 0 else -0.35 },
    .{ .at = .{ -1.7, 0.5, 0 }, .away = 1.7 },
    .{ .at = .{ 2.2, 1.2, 0 }, .away = 1.3, .turn = 0.3 },
};

var view = views[0];
var shown: ?u32 = null;

pub fn init(app: *bagel.App) !void {
    const floor: bagel.Mesh = .{
        .vertices = &.{
            .{ .position = .{ -40, 0, -40 }, .normal = .{ 0, 1, 0 } }, .{ .position = .{ -40, 0, 40 }, .normal = .{ 0, 1, 0 } },
            .{ .position = .{ 40, 0, 40 }, .normal = .{ 0, 1, 0 } },   .{ .position = .{ 40, 0, -40 }, .normal = .{ 0, 1, 0 } },
        },
        .indices = &.{ 0, 1, 2, 0, 2, 3 },
        .color = @splat(0.18),
    };
    try put(app, try app.addMesh(floor), .{ 0, 0, 0 });
    // With another material to compare with, its trunk stands right of ours, where the panel was.
    try put(app, try app.addBakedMesh("trunk"), .{ 0, 0, 0 });
    try put(app, try app.addBakedMesh("ball"), .{ -1.7, 0, 0 });
    try put(app, try app.addBakedMesh("panel"), .{ if (beside) 4 else 2.2, 0, 0 });
    if (beside) try put(app, try app.addBakedMesh("beside"), .{ 1.5, 0, 0 });
    app.environment.latitude = 50;
    app.environment.exposure_compensation = 1.5;
    app.camera.fov_y = 0.75;
}

fn put(app: *bagel.App, mesh: bagel.MeshId, at: bagel.math.Vec3) !void {
    _ = try app.addInstance(mesh, .{ .position = at, .scale = 1, .rotation = .{ 0, 0, 0, 1 } });
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (shown != v) {
        if (v >= views.len) return error.InvalidView;
        shown = v;
        view = views[v];
    };
    const keys = &app.input;
    for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4" }, views) |key, v| if (keys.held(key)) {
        view = v;
    };
    if (keys.held(.left)) view.turn -= dt;
    if (keys.held(.right)) view.turn += dt;
    if (keys.held(.up)) view.away = @max(0.2, view.away * (1 - dt));
    if (keys.held(.down)) view.away = @min(30, view.away * (1 + dt));
    if (keys.held(.q)) view.hour = @max(6, view.hour - dt);
    if (keys.held(.e)) view.hour = @min(18, view.hour + dt);
    const away: bagel.math.Vec3 = .{ @sin(view.turn) * @cos(view.up), @sin(view.up), @cos(view.turn) * @cos(view.up) };
    app.camera.target = view.at;
    app.camera.position = view.at + away * @as(bagel.math.Vec3, @splat(view.away));
    app.camera.near = 0.02;
    app.environment.time_of_day = view.hour;
    app.environment.exposure = app.environment.meteredExposure();
}
