//! Somebody made by tools/person, turning slowly: keys 1 to 7, or `--view 0` to `6`, pick from where the camera looks, by
//! day or in a room. The arrows go round and nearer; Q and E move the sun; space stops the turning.
const std = @import("std");
const bagel = @import("bagel");
const V = bagel.math.Vec3;

/// Metres from the face and radians round it and up; `turn` is how far the head has turned.
const View = struct { away: f32 = 0.75, round: f32 = 0, up: f32 = 0.02, lower: f32 = 0.05, turn: f32 = 0, hour: f32 = 15.5, room: bool = false };
const views = [_]View{
    .{ .round = 0.35 },
    .{ .round = 1.0, .away = 0.6 },
    .{ .round = 1.6 },
    .{ .round = -2.3, .hour = 17 },
    .{ .round = 0.3, .away = 0.34, .lower = 0.03 },
    .{ .round = 0.35, .room = true },
    .{ .round = 1.15, .away = 0.6, .room = true },
};
const eyes = 1.63;
/// Where the room is.
const indoors = V{ 40, 0, 0 };

var view = views[0];
var shown: ?u32 = null;
var turning = true;
var people: [2]bagel.InstanceId = undefined;

pub fn init(app: *bagel.App) !void {
    const mesh = try app.addBakedMesh("someone");
    for (&people, [_]V{ .{ 0, 0, 0 }, indoors }) |*p, at| p.* = try app.addInstance(mesh, standing(at, 0));
    try box(app, .{ 0.20, 0.19, 0.17 }, .{ 0, -0.5, 0 }, .{ 80, 1, 80 });
    // A room 4 by 5 metres, its window on the person's left.
    const wall = V{ 0.62, 0.59, 0.54 };
    try box(app, .{ 0.22, 0.13, 0.075 }, .{ 0, -0.04, 0 }, .{ 4.2, 0.1, 5.2 });
    for ([_][2]V{
        .{ .{ 0, 2.75, 0 }, .{ 4.4, 0.2, 5.4 } },      .{ .{ -2.1, 1.3, 0 }, .{ 0.2, 2.8, 5.4 } },
        .{ .{ 0, 1.3, -2.6 }, .{ 4.4, 2.8, 0.2 } },    .{ .{ 0, 1.3, 2.6 }, .{ 4.4, 2.8, 0.2 } },
        .{ .{ 2.1, 0.4, 0 }, .{ 0.2, 1.0, 5.4 } },     .{ .{ 2.1, 2.5, 0 }, .{ 0.2, 0.5, 5.4 } },
        .{ .{ 2.1, 1.5, -1.6 }, .{ 0.2, 1.6, 2.2 } },  .{ .{ 2.1, 1.5, 2.2 }, .{ 0.2, 1.6, 1.0 } },
    }) |piece| try box(app, wall, indoors + piece[0], piece[1]);
    app.setEffects(.{ .rooms = true, .near_shadows = 1.5 });
    app.environment.latitude = 45;
    app.camera.fov_y = 0.5;
    app.environment.exposure_compensation = 1.6;
}

fn box(app: *bagel.App, color: V, at: V, size: V) !void {
    var corners = bagel.shapes.box.vertices[0..24].*;
    for (&corners) |*c| c.position = @as(V, c.position) * size + at;
    const mesh = try app.addMesh(.{ .vertices = &corners, .indices = bagel.shapes.box.indices, .color = color });
    _ = try app.addInstance(mesh, .{ .position = @splat(0), .scale = 1, .rotation = .{ 0, 0, 0, 1 } });
}

fn standing(at: V, turn: f32) bagel.Instance {
    return .{ .position = at, .scale = 1, .rotation = .{ 0, @sin(turn / 2), 0, @cos(turn / 2) } };
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (shown != v) {
        if (v >= views.len) return error.InvalidView;
        shown = v;
        view = views[v];
        turning = false;
    };
    const keys = &app.input;
    for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7" }, views) |key, v| if (keys.held(key)) {
        view = v;
    };
    if (keys.held(.left)) view.round -= dt;
    if (keys.held(.right)) view.round += dt;
    if (keys.held(.up)) view.away = @max(0.2, view.away * (1 - dt));
    if (keys.held(.down)) view.away = @min(6, view.away * (1 + dt));
    if (keys.held(.q)) view.hour = @max(6, view.hour - dt);
    if (keys.held(.e)) view.hour = @min(19, view.hour + dt);
    if (keys.held(.space)) turning = false;
    if (turning) view.turn += 0.25 * dt;
    const at: V = if (view.room) indoors else .{ 0, 0, 0 };
    for (people, [_]V{ .{ 0, 0, 0 }, indoors }) |p, place| try app.updateInstance(p, standing(place, view.turn));
    const target = at + V{ 0, eyes - view.lower, 0.03 };
    app.camera.target = target;
    app.camera.position = target + V{ @sin(view.round) * @cos(view.up), @sin(view.up), @cos(view.round) * @cos(view.up) } * @as(V, @splat(view.away));
    app.camera.near = 0.02;
    app.environment.time_of_day = view.hour;
    app.environment.exposure = app.environment.meteredExposure();
}
