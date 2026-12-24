//! An oak wood at a squirrel's height, after Daniel Zambrini's film "Squirrel View" (README.md). It clings to whatever
//! `layout.distance` says is solid: W runs, up a trunk as well, Space leaps, E takes an acorn and lays it down.

const std = @import("std");
const bagel = @import("bagel");
const layout = @import("layout.zig");
const Squirrel = @import("squirrel.zig");
const wood = @import("wood.zig");
const place = @import("place.zig");
const Paws = @import("paws.zig");
const stand = place.stand;
const frame = place.frame;
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const dot = layout.dot;

const View = struct { from: V, to: V, leaps: bool = false, carries: bool = false };
/// `--view 0` and on, and keys 1 to 9: near where it stands, or where it is in the air, and what it looks at.
const views = [_]View{
    .{ .from = layout.hole.room + V{ -0.07, -0.11, 0.04 }, .to = .{ 0.6, 6.57, 0 } }, // in the hollow, looking out
    .{ .from = layout.limb(1.1) + V{ 0, 0.2, 0 }, .to = layout.limb(3.2) + V{ 0, -0.25, 0.35 } }, // on the limb
    .{ .from = .{ 4.45, 6.86, 0.0 }, .to = .{ 6.6, 6.2, 0.05 } }, // at its end, before the leap
    .{ .from = .{ 7.4, 6.36, 0.0 }, .to = .{ 0, 6.6, 0 } }, // from the neighbour's limb, looking home
    .{ .from = layout.acorn + V{ -0.17, 0.12, 0.10 }, .to = layout.acorn + V{ 0, 0.05, 0 } }, // the acorn
    .{ .from = .{ 1.55, 0.14, 0.12 }, .to = .{ 0, 0.7, -0.2 } }, // the foot of the oak
    .{ .from = .{ 0, 1.7, 0.4 }, .to = .{ 6, 2.6, 1.6 } }, // the wood, from the oak's side
    .{ .from = .{ 5.35, 6.95, -0.10 }, .to = .{ 7.4, 6.45, 0.15 }, .leaps = true }, // over the gap
    .{ .from = layout.acorn + V{ -0.17, 0.12, 0.10 }, .to = layout.acorn + V{ 0.3, 0.09, -0.15 }, .carries = true }, // with the acorn
};

var me: Squirrel = .{ .at = views[0].from };
var yaw: f32 = 0;
var pitch: f32 = 0;
var shown: ?u32 = null;
var paws: Paws = .{};
var limbs: Paws.Limbs = undefined;
/// Where its eye was a frame ago.
var last: V = @splat(0);
var pressed: std.EnumSet(bagel.Key) = .empty;
var acorn: struct { id: bagel.InstanceId, at: V, carried: bool = false } = undefined;

const Falling = struct { id: bagel.InstanceId, from: V, phase: f32, drop: f32 };
var falling: [70]Falling = undefined;
var clock: f32 = 0;

pub fn init(app: *bagel.App) !void {
    const mesh = try wood.grow(app);
    const p = layout.acorn;
    acorn = .{ .id = try app.addInstance(mesh, place.still), .at = .{ p[0], layout.ground(p[0], p[2]) + 0.028, p[2] } };
    var seed: std.Random.DefaultPrng = .init(4);
    const random = seed.random();
    for ([_][]const u8{ "leaf_b", "leaf_e" }, 0..) |name, k| {
        const leaf = try app.addDetailMesh(name, .{});
        for (0..falling.len / 2) |i| falling[2 * i + k] = .{ .id = try app.addInstance(leaf, place.still), .from = .{ 14 * random.float(f32) - 3, 0, 8 * random.float(f32) - 4 }, .phase = random.float(f32), .drop = 0.35 + 0.45 * random.float(f32) };
    }

    limbs = try .init(app);

    const e = &app.environment;
    // The morning whose sun is `layout.sun`: a southern one, for it stands in the north-east.
    e.latitude = -48;
    e.day_of_year = 266;
    e.time_of_day = 8.87;
    e.foliage_variation = 0.2;
    e.ground_albedo = .{ 0.12, 0.10, 0.06 };
    // A mist the sun draws shafts in, thinner above the crowns, under a veil of high cloud.
    e.weather.fog_density = 0.005;
    e.weather.fog_falloff = 25;
    e.weather.fog_shadow_range = 150;
    e.weather.cirrus = 0.7;
    e.weather.cirrus_cover = 0.6;
    e.weather.wind_speed = 2;
    e.far_ridges = 0;
    // These crowns are open enough for the sky to be reckoned leaf by leaf, not darkened by the metre.
    e.tree_height = 0;
    e.tone_curve = .agx_detail;
    e.follow_scene = 0.7;
    e.exposure_compensation = 0.95;
    // Cooler than the leaves make it, with its darkest shades lifted.
    e.grade.white = .{ 0.87, 0.98, 1.05 };
    e.grade.offset = .{ 0, 0, 0.01 };
    e.grade.power = @splat(0.92);
    e.lens = .{ .aperture = 0.0015, .vignette = 0.25, .glare = 0.015 };
    e.exposure = e.meteredExposure();
    app.camera.near = 0.006;
    app.camera.fov_y = 1.2;
    // The eye is a hand's breadth from what it sees: shadows and bounced light in cells to suit.
    app.setEffects(.{ .fine_casters = true, .irradiance_volume = true, .world_scale = 0.25 });
    look(views[0]);
}

fn look(v: View) void {
    me = .{ .at = v.from, .airborne = v.leaps };
    if (!v.leaps) me.move(@splat(0), 1, 0.01);
    const eye = me.head();
    const way = unit(v.to - eye);
    yaw = std.math.atan2(way[2], way[0]);
    pitch = std.math.asin(way[1]);
    acorn.carried = v.carries;
    last = eye;
    paws.cut(.{ .eye = eye, .ahead = way, .up = if (v.leaps) .{ 0, 1, 0 } else me.up, .airborne = v.leaps, .holds = if (v.carries) held(eye, way) else null });
}

/// Metres to the first wood `ahead` of `at`.
fn sees(at: V, ahead: V) f32 {
    var far: f32 = 0.06;
    for (0..60) |_| {
        const d = layout.distance(at + ahead * splat(far));
        if (d < 0.005 or far > 12) break;
        far += @max(0.8 * d, 0.005);
    }
    return far;
}

/// Where the acorn is while it is carried by one at `at` that looks `ahead`.
fn held(at: V, ahead: V) V {
    return at + ahead * splat(0.064) - unit(cross(unit(cross(ahead, .{ 0, 1, 0 })), ahead)) * splat(0.014);
}

fn once(in: *const bagel.Input, key: bagel.Key) bool {
    const now = in.held(key);
    defer pressed.setPresent(key, now);
    return now and !pressed.contains(key);
}

pub fn update(app: *bagel.App, dt0: f32) !void {
    const dt = @min(dt0, 0.05);
    const in = &app.input;
    clock += dt;
    if (app.bench_view) |v| {
        if (v >= views.len) return error.InvalidView;
        if (shown != v) look(views[v]);
        shown = v;
    } else {
        for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7", .@"8", .@"9" }, views) |key, v| if (once(in, key)) {
            look(v);
            app.cameraCut();
        };
        if (in.held(.left)) app.environment.time_of_day = @max(5, app.environment.time_of_day - dt);
        if (in.held(.right)) app.environment.time_of_day = @min(20, app.environment.time_of_day + dt);
        app.environment.exposure = app.environment.meteredExposure();
        if (in.buttonHeld(.right)) {
            yaw += in.mouse_delta[0] * 0.003;
            pitch = std.math.clamp(pitch - in.mouse_delta[1] * 0.003, -1.45, 1.45);
        }
    }
    const ahead: V = .{ @cos(pitch) * @cos(yaw), @sin(pitch), @cos(pitch) * @sin(yaw) };
    const side = unit(cross(ahead, .{ 0, 1, 0 }));
    if (app.bench_view == null) {
        var want: V = @splat(0);
        if (in.held(.w)) want += ahead;
        if (in.held(.s)) want -= ahead;
        if (in.held(.d)) want += side;
        if (in.held(.a)) want -= side;
        if (once(in, .space)) me.leap(ahead);
        me.move(want, if (in.held(.left_shift)) 2.2 else 1, dt);
    }
    const at = me.head();
    app.camera.position = at;
    app.camera.target = app.camera.position + ahead * splat(16);

    if (once(in, .e)) {
        if (acorn.carried) {
            acorn.carried = false;
            acorn.at = at + ahead * splat(0.05);
            // It rolls to where it lies.
            for (0..400) |_| {
                if (layout.distance(acorn.at) < 0.01) break;
                acorn.at[1] -= 0.004;
            }
            for (0..20) |_| acorn.at += layout.normal(acorn.at) * splat(0.01 - layout.distance(acorn.at));
        } else if (layout.length(acorn.at - at) < 0.6) acorn.carried = true;
    }
    if (acorn.carried) {
        const over = cross(side, ahead);
        acorn.at = held(at, ahead);
        // Its axis across the view, a little askew, between the hands.
        const axis = unit(over + ahead * splat(0.6));
        const x = unit(cross(axis, side));
        try app.updateInstance(acorn.id, frame(acorn.at - axis * splat(0.011), x, axis, cross(x, axis), 1));
    } else try app.updateInstance(acorn.id, stand(acorn.at - V{ 0.012, 0.005, 0 }, unit(.{ 0.9, 0.12, 0.35 }), 0, 1));

    const body: Paws.Body = .{
        .eye = at,
        .ahead = ahead,
        .up = if (me.airborne) .{ 0, 1, 0 } else me.up,
        .velocity = if (me.airborne or dt == 0) @splat(0) else (at - last) / splat(dt),
        .airborne = me.airborne,
        .holds = if (acorn.carried) acorn.at else null,
    };
    last = at;
    // The eye is sharp where it looks, a hand's breadth away at the nearest.
    const near = 1 / std.math.clamp(if (acorn.carried) layout.length(acorn.at - at) else sees(at, ahead), 0.1, 12);
    const lens = &app.environment.lens;
    lens.focus = if (app.bench_view != null) 1 / near else 1 / std.math.lerp(1 / lens.focus, near, 1 - @exp(-7 * dt));
    paws.update(body, dt);
    try limbs.show(app, paws, body);

    for (&falling) |*f| {
        // Round and round from the crowns to the ground, rocking as it goes.
        const height: f32 = 9.5;
        const t = @mod(f.phase + clock * f.drop / height, 1);
        const rock = 2.4 * clock + 40 * f.phase;
        const x = f.from[0] + 0.25 * @sin(rock) + 1.4 * t;
        const z = f.from[2] + 0.25 * @cos(0.8 * rock);
        const n = unit(V{ 0.8 * @cos(rock), 1, 0.7 * @sin(0.8 * rock) });
        try app.updateInstance(f.id, stand(.{ x, layout.ground(x, z) + 0.01 + height * (1 - t), z }, n, 1.7 * clock + 9 * f.phase, 0.9));
    }
}
