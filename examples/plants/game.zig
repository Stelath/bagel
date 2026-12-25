//! A garden of plants made from code. Keys 1 to 9 pick one; the arrows go round it and nearer, W and S look up and down
//! it; Q and E move the sun, Z and X the wind. `--view 0` and on do the same: four views of each, from all of it to a leaf.
const std = @import("std");
const bagel = @import("bagel");
const V = bagel.math.Vec3;

/// Where one stands, how high it is, and where to look at its foot and at a leaf from.
const Bed = struct { name: []const u8, at: V, high: f32, foot: View, leaf: View, sway: bagel.WindResponse = .foliage };
/// What to look at from a plant's foot, metres from it, and radians round it and up.
const View = struct { at: V, away: f32, turn: f32 = 0, up: f32 = 0.05 };
const beds = [_]Bed{
    .{ .name = "oak", .at = .{ 0, 0, 0 }, .high = 12, .foot = .{ .at = .{ 0, 1, 0 }, .away = 3 }, .leaf = .{ .at = .{ 3.4, 1.9, 3.4 }, .away = 0.5, .turn = 0.8 } },
};

var shown: ?u32 = null;
var bed: usize = 0;
var view: View = undefined;
var hour: f32 = 10.5;
var wind: f32 = 5;

pub fn init(app: *bagel.App) !void {
    const ground = try app.addMesh(.{
        .vertices = &.{
            .{ .position = .{ -400, 0, -400 }, .normal = .{ 0, 1, 0 } }, .{ .position = .{ -400, 0, 400 }, .normal = .{ 0, 1, 0 } },
            .{ .position = .{ 400, 0, 400 }, .normal = .{ 0, 1, 0 } },   .{ .position = .{ 400, 0, -400 }, .normal = .{ 0, 1, 0 } },
        },
        .indices = &.{ 0, 1, 2, 0, 2, 3 },
        .color = .{ 0.10, 0.115, 0.05 },
    });
    _ = try app.addInstance(ground, .{ .position = @splat(0), .scale = 1, .rotation = .{ 0, 0, 0, 1 } });
    for (beds) |b| {
        const mesh = for (bagel.mesh_names) |name| {
            if (std.mem.eql(u8, name, b.name)) break try app.addBakedMesh(name);
        } else continue;
        for (app.renderer.baked.items[app.renderer.meshes.items[mesh].baked].materials, 0..) |m, i|
            app.renderer.setWind(mesh, @intCast(i), if (m.two_sided != 0) b.sway else .{ .bend = b.sway.bend, .branch = b.sway.branch });
        _ = try app.addInstance(mesh, .{ .position = b.at, .scale = 1, .rotation = .{ 0, 0, 0, 1 } });
    }
    app.environment.latitude = 50;
    app.camera.fov_y = 0.8;
    look(0);
}

fn look(v: u32) void {
    bed = v / 4;
    const b = beds[bed];
    view = switch (v % 4) {
        0 => .{ .at = .{ 0, 0.5 * b.high, 0 }, .away = 1.5 * b.high, .up = -0.2 },
        1 => b.foot,
        2 => b.leaf,
        else => .{ .at = .{ 0, 0.5 * b.high, 0 }, .away = 7 * b.high, .up = -0.03 },
    };
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (shown != v) {
        if (v >= 4 * beds.len) return error.InvalidView;
        shown = v;
        look(v);
    };
    const keys = &app.input;
    for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7", .@"8", .@"9" }, 0..) |key, i| if (i < beds.len and keys.held(key)) look(@intCast(4 * i));
    if (keys.held(.left)) view.turn -= dt;
    if (keys.held(.right)) view.turn += dt;
    if (keys.held(.up)) view.away = @max(0.2, view.away * (1 - dt));
    if (keys.held(.down)) view.away = @min(300, view.away * (1 + dt));
    if (keys.held(.w)) view.at[1] += dt * @min(view.away, 3);
    if (keys.held(.s)) view.at[1] = @max(0.1, view.at[1] - dt * @min(view.away, 3));
    if (keys.held(.q)) hour = @max(6, hour - dt);
    if (keys.held(.e)) hour = @min(18, hour + dt);
    if (keys.held(.z)) wind = @max(0, wind - 3 * dt);
    if (keys.held(.x)) wind = @min(20, wind + 3 * dt);
    const at = beds[bed].at + view.at;
    const away: V = .{ @sin(view.turn) * @cos(view.up), @sin(view.up), @cos(view.turn) * @cos(view.up) };
    app.camera.target = at;
    app.camera.position = at + away * @as(V, @splat(view.away));
    app.camera.position[1] = @max(app.camera.position[1], 0.15);
    app.camera.near = 0.03;
    app.environment.time_of_day = hour;
    app.environment.weather.wind_speed = wind;
    app.environment.exposure = app.environment.meteredExposure();
}
