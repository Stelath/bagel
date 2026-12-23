//! Shows one material in the engine's own light: on a trunk, a ball and an upright panel. Keys 1 to 5, or `--view 0`
//! to `4`, pick what the camera looks at, the last of them glass; the arrows go round it and nearer; Q and E move the sun.
const std = @import("std");
const bagel = @import("bagel");
const options = @import("options");
const beside = options.beside;

/// Where to stand: what to look at, metres from it, and radians round it and up.
const View = struct { at: bagel.math.Vec3, away: f32, turn: f32 = 0, up: f32 = 0.12, hour: f32 = 13.9 };
const views = [_]View{
    .{ .at = .{ 0, 1.3, 0 }, .away = 6 },
    .{ .at = .{ if (beside) 0.75 else 0, 1.3, 0.4 }, .away = if (beside) 1.7 else 0.9, .turn = if (beside) 0 else -0.35 },
    .{ .at = .{ -1.7, 0.5, 0 }, .away = 1.7 },
    .{ .at = .{ 2.2, 1.2, 0 }, .away = 1.3, .turn = 0.3 },
    .{ .at = .{ 0, 0.5, 2.2 }, .away = 2.6, .up = 0.16 },
};

/// What lies on a material besides its textures, by its file's name; the rest have nothing.
const finish: bagel.Finish = finish: {
    const known = .{
        .{ "car_paint", bagel.Finish{ .coat = 1, .coat_roughness = 0.04 } },
        .{ "varnished_wood", bagel.Finish{ .coat = 1, .coat_roughness = 0.12, .coat_tint = .{ 0.95, 0.80, 0.55 } } },
        .{ "velvet", bagel.Finish{ .cloth = .{ 0.55, 0.12, 0.16 }, .cloth_roughness = 0.45 } },
        .{ "glazed_tiles", bagel.Finish{ .coat = 1, .coat_roughness = 0.03, .masked = true } },
        .{ "denim", bagel.Finish{ .cloth = .{ 0.08, 0.10, 0.14 }, .cloth_roughness = 0.6 } },
        .{ "skin", bagel.Finish{ .skin = .{ 0.55, 0.2, 0.12 }, .skin_depth = 0.4, .coat = 0.35, .coat_roughness = 0.42, .vary = 0.3 } },
        .{ "lava", bagel.Finish{ .glow = .{ 60_000, 9_000, 700 }, .masked = true } },
        .{ "rusty_paint", bagel.Finish{ .vary = 0.9 } },
        .{ "oak_bark", bagel.Finish{ .vary = 1.3 } },
        .{ "forest_floor", bagel.Finish{ .vary = 0.9 } },
    };
    @setEvalBranchQuota(10_000);
    for (known) |k| if (std.mem.eql(u8, k[0], options.material)) break :finish k[1];
    break :finish .{};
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
    for ([_][]const u8{ "trunk", "ball", "panel" }, [_]f32{ 0, -1.7, if (beside) 4 else 2.2 }) |name, x| {
        const mesh = try app.addBakedMesh(name);
        try app.setFinish(mesh, 0, finish);
        try put(app, mesh, .{ x, 0, 0 });
    }
    // Before the trunk, out of the way of the other views: a ball, three panes in a row and a frosted one.
    try app.addBakedGlass("smooth_ball", .{ .thickness = 1, .round = true, .colour = @splat(0.97) }, &.{at(.{ -0.75, 0, 2.2 }, 0.55)});
    try app.addGlass(pane, .{ .colour = .{ 0.55, 0.85, 0.7 } }, &.{ at(.{ 0.25, 0.4, 1.9 }, 1), at(.{ 0.4, 0.4, 2.1 }, 1), at(.{ 0.55, 0.4, 2.3 }, 1) });
    try app.addGlass(pane, .{ .roughness = 0.45 }, &.{at(.{ 1.15, 0.4, 2.3 }, 1)});
    if (beside) try put(app, try app.addBakedMesh("beside"), .{ 1.5, 0, 0 });
    app.environment.latitude = 50;
    app.environment.exposure_compensation = 1.5;
    app.camera.fov_y = 0.75;
}

fn put(app: *bagel.App, mesh: bagel.MeshId, place: bagel.math.Vec3) !void {
    _ = try app.addInstance(mesh, at(place, 1));
}

fn at(place: bagel.math.Vec3, scale: f32) bagel.Instance {
    return .{ .position = place, .scale = scale, .rotation = .{ 0, 0, 0, 1 } };
}

const pane: bagel.Mesh = .{ .indices = bagel.shapes.box.indices, .vertices = &pane_vertices };
/// The unit box, half a metre by four fifths by eight millimetres.
const pane_vertices = vertices: {
    var v = bagel.shapes.box.vertices[0..24].*;
    for (&v) |*p| p.position = @as(bagel.math.Vec3, p.position) * bagel.math.Vec3{ 0.5, 0.8, 0.008 };
    break :vertices v;
};

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (shown != v) {
        if (v >= views.len) return error.InvalidView;
        shown = v;
        view = views[v];
    };
    const keys = &app.input;
    for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5" }, views) |key, v| if (keys.held(key)) {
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
