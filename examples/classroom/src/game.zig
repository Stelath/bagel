//! A classroom in the afternoon sun, after a path-traced picture (see README.md). Walk about in it, or by the key F or with
//! `--walk SECOND` follow a fixed walk through it, which starts where the picture was taken.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const walk = @import("walk.zig");

const upright: math.Quat = .{ 0, 0, 0, 1 };
/// Metres the door slides open.
const way = 1.25;

var from: ?f32 = null;
/// Seconds into the walk while it goes on.
var playing: ?f32 = null;
var pressed = false;
var yaw: f32 = 0;
var pitch: f32 = 0;
var door: ?bagel.InstanceId = null;
var open: f32 = -1;

/// Called by the entry point for an option that is not the engine's own.
pub fn option(name: []const u8, value: []const u8) !bool {
    if (!std.mem.eql(u8, name, "--walk")) return false;
    from = try std.fmt.parseFloat(f32, value);
    return true;
}

pub fn init(app: *bagel.App) !void {
    if (comptime bagel.mesh_names.len > 0) {
        try app.addInstances(try app.addBakedMesh("room"), &.{.{ .position = @splat(0), .scale = 1, .rotation = upright }});
        door = try app.addInstance(try app.addDetailMesh("door", .{}), .{ .position = @splat(0), .scale = 1, .rotation = upright });
    } else try boxes(app);
    const e = &app.environment;
    // The picture's sun: 25 degrees up, a little north of west.
    e.latitude = 15;
    e.day_of_year = 152;
    e.time_of_day = 16.6;
    e.exposure = 12.6;
    app.setQuality(.native);
    app.setEffects(.{ .rooms = true, .contact_shadows = true, .soft_shadows = true, .fine_casters = true });
    app.camera.near = 0.02;
    playing = from;
    show(app, 0);
}

pub fn update(app: *bagel.App, dt: f32) !void {
    // A view of the bench or of `--view` is a frame of the walk, 30 to its second, which then goes on.
    if (app.bench_view) |v| if (dt == 0) {
        playing = @as(f32, @floatFromInt(v)) / 30;
    };
    const in = &app.input;
    if (in.held(.f) and !pressed) {
        playing = if (playing == null) from orelse 0 else null;
        app.cameraCut();
    }
    pressed = in.held(.f);
    if (playing) |*t| {
        t.* += dt;
        if (t.* >= walk.seconds) playing = null else show(app, t.*);
        return slide(app, walk.door(playing orelse walk.seconds));
    }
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
    p[1] += (1.6 - p[1]) * (1 - @exp(-12 * dt));
    app.camera.target = p.* + math.Vec3{ @cos(pitch) * @cos(yaw), @sin(pitch), @cos(pitch) * @sin(yaw) };
    app.camera.fov_y = std.math.rad_per_deg * 60;
    // The door opens to who comes near.
    const near = math.length(p.* - math.Vec3{ 4, 1.6, -4.9 }) < 1.8;
    return slide(app, open + std.math.clamp(@as(f32, if (near) 1 else 0) - open, -dt, dt));
}

/// Looks as the walk does at second `t`.
fn show(app: *bagel.App, t: f32) void {
    const s = walk.at(t);
    app.camera.position = s.eye;
    app.camera.fov_y = s.fov;
    // Where the walk leaves off one goes on alone.
    yaw = s.yaw;
    pitch = s.pitch;
    app.camera.target = app.camera.position + math.Vec3{ @cos(pitch) * @cos(yaw), @sin(pitch), @cos(pitch) * @sin(yaw) };
}

/// Opens the door by the share `to`.
fn slide(app: *bagel.App, to: f32) !void {
    if (open == to) return;
    open = to;
    if (door) |d| try app.updateInstance(d, .{ .position = .{ 0, 0, way * to }, .scale = 1, .rotation = upright });
}

/// The room without its models: floor, ceiling, walls with a row of windows on one side, and a few desks.
fn boxes(app: *bagel.App) !void {
    const wall = [3]f32{ 0.65, 0.67, 0.8 };
    const wood = [3]f32{ 0.55, 0.35, 0.18 };
    for ([_]struct { [3]f32, [3]f32, [3]f32 }{
        .{ .{ -9, -0.2, -9 }, .{ 9, 0, 9 }, .{ 0.66, 0.59, 0.52 } },
        .{ .{ -4.4, 3, -6 }, .{ 4.2, 3.2, 6 }, wall },
        .{ .{ -4.4, 0, -6.1 }, .{ 4.2, 3, -5.9 }, wall },
        .{ .{ -4.4, 0, 5.9 }, .{ 4.2, 3, 6.1 }, wall },
        .{ .{ 4, 0, -5.9 }, .{ 4.2, 3, 5.9 }, wall },
        .{ .{ -4.4, 0, -5.9 }, .{ -4.2, 0.8, 5.9 }, wall },
        .{ .{ -4.4, 2.6, -5.9 }, .{ -4.2, 3, 5.9 }, wall },
        .{ .{ -4.4, 0.8, -0.3 }, .{ -4.2, 2.6, 0.3 }, wall },
        .{ .{ -2.7, 0.7, -2 }, .{ -2.1, 0.74, 3 }, wood },
        .{ .{ 0.2, 0.7, -2 }, .{ 0.8, 0.74, 3 }, wood },
        .{ .{ -2.6, 0, -5.2 }, .{ -1.4, 1.2, -4.6 }, wood },
    }) |b| {
        const lo: math.Vec3 = b[0];
        const hi: math.Vec3 = b[1];
        const half: math.Vec3 = @splat(0.5);
        var vertices: [bagel.shapes.box.vertices.len]bagel.Vertex = undefined;
        for (&vertices, bagel.shapes.box.vertices) |*v, corner| v.* = .{ .position = (@as(math.Vec3, corner.position) + half) * (hi - lo) + lo, .normal = corner.normal };
        try app.addInstances(try app.addMesh(.{ .vertices = &vertices, .indices = bagel.shapes.box.indices, .color = b[2] }), &.{.{ .position = @splat(0), .scale = 1, .rotation = upright }});
    }
}
