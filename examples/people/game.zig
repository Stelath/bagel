//! Somebody made by tools/person, turning slowly: keys 1 to 9, or `--view 0` to `17`, pick from where the camera looks, by
//! day or in a room. The arrows go round and nearer; Q and E move the sun; space stops the turning; L brings him to life, as
//! views 11 to 13 do. `--view 1LPF` is one of a portrait's set: light L from a high window (0), sun (1) or a soft box before a
//! grey wall (2); still (0), eyes shut (1), smiling (2), alive (3) or turning, for a film (4); framing F of `portraits`.
//! For a closer view, `2LPF` uses `lights` and `heads` with the same poses.
const std = @import("std");
const bagel = @import("bagel");
const V = bagel.math.Vec3;

const Where = enum { street, room, studio, front };
const Light = struct { where: Where, hour: f32 = 15.2, facing: f32 = 0, overcast: bool = false, ev: f32 = 0 };
const lights = [_]Light{
    .{ .where = .studio },
    .{ .where = .street },
    .{ .where = .front },
    .{ .where = .street, .hour = 12, .overcast = true },
    // The meter sees horizontal ground. Low sun hits an upright face more directly.
    .{ .where = .street, .hour = 19.05, .facing = -1.46, .ev = 1.5 },
    .{ .where = .room, .facing = 0.92 },
    .{ .where = .street, .hour = 5.25, .facing = -0.38 },
    .{ .where = .studio, .facing = 0.66 },
    .{ .where = .street, .hour = 18.8, .facing = 0.24 },
};
/// Metres from the face and radians round it and up; `turn` is how far the head has turned. With `own` the camera is at his mouth and looks
/// so far down.
const View = struct { away: f32 = 0.75, round: f32 = 0, up: f32 = 0.02, lower: f32 = 0.05, turn: f32 = 0, hour: f32 = 15.5, where: Where = .street, light: ?Light = null, alive: bool = false, aside: f32 = 0, fov: f32 = 0.5, own: ?f32 = null, pose: enum { still, blink, smile, alive, turning } = .still };
const views = [_]View{
    .{ .round = 0.35, .hour = 11.5 },
    .{ .round = 1.0, .away = 0.6 },
    .{ .round = 1.6 },
    .{ .round = -2.3, .hour = 17 },
    .{ .round = 0.3, .away = 0.34, .lower = 0.03, .hour = 11.5 },
    .{ .round = 0.35, .where = .room },
    .{ .round = 1.15, .away = 0.6, .where = .room },
    // The sun comes from behind, through the ear.
    .{ .round = 0.45, .away = 0.62, .turn = -1.05, .hour = 7.7 },
    // All of them.
    .{ .round = 0.8, .away = 3.4, .lower = 0.8, .up = 0.15, .hour = 11.5 },
    // Across a table, and across a street.
    .{ .round = 0.5, .away = 2, .lower = 0.15, .hour = 11.5 },
    .{ .round = 0.5, .away = 6, .lower = 0.6, .hour = 11.5 },
    // Alive, in high sun: at arm's length, and near.
    .{ .round = 0.3, .away = 0.8, .lower = 0.04, .hour = 12.5, .alive = true },
    .{ .round = 0.25, .away = 0.56, .lower = 0.045, .hour = 12.5, .alive = true },
    // One who sits on a motorbike, from beside its bars.
    .{ .round = -0.85, .away = 1.0, .up = -0.124, .lower = 0.41, .hour = 12.5, .fov = 0.9, .alive = true },
    // Out of his own eyes, ahead and a little down, and down at his feet: for one made without a head.
    .{ .own = 0.35, .hour = 11.5, .fov = 1.2 },
    .{ .own = 1.1, .hour = 11.5, .fov = 1.2 },
    .{ .own = 0.35, .fov = 1.2, .where = .front },
    .{ .own = 1.5, .fov = 0.5, .where = .front },
};
/// A portrait's framings: from before, turned by 40 degrees, from the side, an eye, the ear and hairline, and whole.
const portraits = [_]View{
    .{ .away = 1.55, .lower = 0.02, .fov = 0.28 },
    .{ .away = 1.55, .lower = 0.02, .fov = 0.28, .turn = -0.70 },
    .{ .away = 1.6, .lower = 0.02, .fov = 0.28, .turn = -1.57 },
    .{ .away = 0.45, .lower = 0, .fov = 0.28, .aside = 0.033 },
    .{ .away = 0.75, .lower = 0.01, .fov = 0.28, .turn = -1.4 },
    .{ .away = 3.2, .lower = 0.72, .fov = 0.62, .turn = -0.35, .up = 0.05 },
};
// 2LPF uses a closer lens and a single colour grade across the nine lights.
const heads = [_]View{
    .{ .away = 0.69, .lower = 0.012, .up = 0.12, .fov = 0.39 },
    .{ .away = 0.79, .lower = 0.012, .up = 0.11, .fov = 0.39, .turn = -0.62 },
    .{ .away = 0.91, .lower = 0.022, .up = -0.03, .fov = 0.39, .turn = -1.26, .round = 0.15 },
};
const eyes = 1.63;
/// Where tools/set.zig has each `Where`.
const places = [_]V{ .{ 0, 0, 0 }, .{ 40, 0, 0 }, .{ 80, 0, 0 }, .{ 120, 0, 0 } };

var view = views[0];
var shown: ?u32 = null;
var turning = true;
var people: [places.len]bagel.InstanceId = undefined;
var someone: bagel.Person = undefined;
var life: bagel.Life = .init(5);

pub fn init(app: *bagel.App) !void {
    someone = try app.addPerson("someone", 0.06);
    for (&people, places) |*p, at| p.* = try app.addInstance(someone.mesh, standing(at, 0));
    _ = try app.addInstance(try app.addBakedMesh("set"), standing(.{ 0, 0, 0 }, 0));
    app.setEffects(.{ .rooms = true, .near_shadows = 1.5, .contact_shadows = true, .soft_shadows = true });
    app.environment.latitude = 45;
    app.environment.tone_curve = .agx_contrast;
    app.environment.exposure_compensation = 1.2;
}

fn standing(at: V, turn: f32) bagel.Instance {
    return .{ .position = at, .scale = 1, .rotation = .{ 0, @sin(turn / 2), 0, @cos(turn / 2) } };
}

fn camera(v: u32) !View {
    if (v < views.len) return views[v];
    const light = v / 100 % 10;
    const pose = v / 10 % 10;
    const framing = v % 10;
    if (pose >= 5) return error.InvalidView;
    var shot = switch (v / 1000) {
        1 => if (light < 3 and framing < portraits.len) portraits[framing] else return error.InvalidView,
        2 => if (light < lights.len and framing < heads.len) heads[framing] else return error.InvalidView,
        else => return error.InvalidView,
    };
    shot.where = lights[light].where;
    shot.hour = lights[light].hour;
    if (v >= 2000) shot.light = lights[light];
    shot.pose = @fromBackingInt(@intCast(pose));
    // Keep a resting gaze for still profiles.
    shot.alive = !(v >= 2000 and framing == 2 and shot.pose == .still);
    return shot;
}

test "head shots share framing across lights and reject unknown view digits" {
    for (0..lights.len) |l| for (heads, 0..) |head, i| {
        const shot = try camera(@intCast(2000 + 100 * l + i));
        try std.testing.expectEqual(head.turn, shot.turn);
        try std.testing.expectEqual(lights[l], shot.light.?);
    };
    try std.testing.expect((try camera(1202)).light == null and (try camera(1202)).alive);
    try std.testing.expect((try camera(2421)).pose == .smile and (try camera(2401)).light.?.ev == 1.5);
    for ([_]u32{ 18, 999, 1006, 1300, 2003, 2050, 2900, 3000 }) |v| try std.testing.expectError(error.InvalidView, camera(v));
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (shown != v) {
        shown = v;
        view = try camera(v);
        if (v >= 1000) life = .init(5);
        turning = view.pose == .turning;
        if (view.own != null) view.turn = 0;
    };
    const keys = &app.input;
    for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7", .@"8", .@"9" }, views[0..9]) |key, v| if (keys.held(key)) {
        view = v;
    };
    if (keys.held(.left)) view.round -= dt;
    if (keys.held(.right)) view.round += dt;
    if (keys.held(.up)) view.away = @max(0.2, view.away * (1 - dt));
    if (keys.held(.down)) view.away = @min(6, view.away * (1 + dt));
    if (keys.held(.q)) view.hour = @max(6, view.hour - dt);
    if (keys.held(.e)) view.hour = @min(19, view.hour + dt);
    if (keys.held(.space)) turning = false;
    if (keys.held(.l)) view.alive = true;
    if (turning) view.turn += 0.25 * dt;
    const at = places[@backingInt(view.where)];
    // Turn the camera and subject together to change the light without changing the view.
    const light = view.light orelse Light{ .where = view.where };
    const facing: f32 = if (view.where == .front) 0.5 * std.math.pi else light.facing;
    const turn = view.turn + facing;
    for (people, places) |p, place| try app.updateInstance(p, standing(place, turn));
    const mid = (@as(V, someone.rig.eyes[0][0..3].*) + @as(V, someone.rig.eyes[1][0..3].*)) * @as(V, @splat(0.5));
    // Aim between the eyes from the front, farther back towards the ears in profile.
    const side = @sin(view.round - view.turn);
    const target = if (view.light != null)
        at + bagel.math.rotate(bagel.math.axisAngle(.{ 0, 1, 0 }, turn), mid - V{ 0, view.lower, 0.061 * side * side })
    else
        at + bagel.math.rotate(bagel.math.axisAngle(.{ 0, 1, 0 }, facing), if (view.fov == 0.5) .{ 0, eyes - view.lower, 0.03 } else .{ view.aside, someone.rig.eyes[0][1] - view.lower, 0.03 });
    app.camera.target = target;
    app.camera.position = target + V{ @sin(view.round + facing) * @cos(view.up), @sin(view.up), @cos(view.round + facing) * @cos(view.up) } * @as(V, @splat(view.away));
    if (view.own) |down| {
        const mouth = mid + V{ 0, -0.07, 0.03 };
        const faces = bagel.math.axisAngle(.{ 0, 1, 0 }, facing);
        app.camera.position = at + bagel.math.rotate(faces, mouth);
        app.camera.target = app.camera.position + bagel.math.rotate(faces, .{ 0, -@sin(down), @cos(down) });
    }
    app.camera.near = 0.02;
    app.camera.fov_y = view.fov;
    // The mesh's own space: he stands turned.
    const back = bagel.math.axisAngle(.{ 0, 1, 0 }, -turn);
    switch (view.pose) {
        .blink => life.blink = 0.08 - dt,
        .still, .smile => {
            life.blink = -1;
            // Into the lens, not at the points about it that eyes rest on.
            life.aside = @splat(0);
            life.rests = 1;
        },
        .alive, .turning => {},
    }
    app.stand(someone, if (view.alive) life.advance(&someone.rig, mood(bagel.math.rotate(back, app.camera.position - at)), dt) else .{});
    app.environment.time_of_day = view.hour;
    app.environment.weather = if (view.where == .front or light.overcast) .overcast else .clear;
    // Clouds glow a little warm: ground of this colour below them makes up for it, as a photographer's lamp is white.
    app.environment.ground_albedo = if (view.where == .front) .{ 0.215, 0.3, 0.355 } else @splat(0.3);
    // A portrait's grade: white is the light on the face, and the curve is a little steeper than the engine's own. In the front room
    // it only gives back what that curve takes from bright colours, skin's above all.
    const portrait = view.light == null and view.fov != 0.5 and view.where != .front;
    // The room probes return less fill than rays for the same window.
    const probes = !app.renderer.device.supportsRays() or app.renderer.gi.rays == 0;
    app.environment.grade = if (portrait) .{ .white = switch (view.where) {
        .studio => .{ 1.17, 1, 0.74 },
        else => .{ 1.04, 1, 0.92 },
    }, .slope = @splat(1.12), .power = @splat(1.16), .saturation = 1.12 } else .{ .saturation = if (view.where != .front and view.light == null) 1 else if (probes) 1.09 else 1.2 };
    // The meter reads the daylight outside; indoors it is several stops darker.
    app.environment.exposure = app.environment.meteredExposure() - @as(f32, switch (view.where) {
        .street => -light.ev,
        .room => 4,
        .studio => 6.7,
        .front => if (probes) 6.09 else 5.69,
    });
    // As a portrait lens at f/16 has it, sharp from the lashes back.
    app.environment.lens = if (view.fov < 0.5) .{ .aperture = if (view.away < 1) 0.002 else 0.006, .focus = view.away - 0.075, .grain = 0.006 } else .{};
    if (view.light != null) {
        app.environment.lens.softness = 1.13;
        app.environment.lens.corner_softness = 1.35;
    }
}

/// He looks at whoever holds the camera and now and then past him, smiles at him, and moves his head as one who stands easy.
fn mood(eye: V) bagel.Mood {
    if (view.pose == .turning) return .{ .at = .{ 0, 1.6, 9 } };
    if (view.pose != .alive and view.fov < 0.5 or view.pose == .smile) return .{ .smile = if (view.pose == .smile) 1 else 0, .at = eye };
    const t = life.seconds;
    const past = @mod(t, 7.3) > 5.6;
    const glad = 0.5 - 0.5 * @cos(std.math.tau * @min(1, @mod(t, 6.1) / 5));
    return .{
        .smile = 0.15 + 0.75 * glad,
        .squint = 0.35,
        .head = .{
            0.10 * @sin(0.9 * t) + 0.05 * @sin(2.3 * t + 1) + (if (past) @as(f32, 0.12) else 0) * @min(1, 4 * (@mod(t, 7.3) - 5.6)),
            0.03 * @sin(1.3 * t + 2) - 0.03 * glad,
            0.04 * @sin(0.7 * t) + 0.05 * glad,
        },
        .at = if (past) .{ 1.6, 1.5, 2.5 } else eye,
    };
}
