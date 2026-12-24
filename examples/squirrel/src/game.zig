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

/// Where its eye is and the way it looks, or what at; whether it is in the air there, or carries the acorn, `tipped` that
/// many radians about the way across.
const View = struct { eye: V, to: V, leaps: bool = false, carries: bool = false, tipped: f32 = 1.35 };
/// `--view 0` and on, and keys 1 to 0: moments of the film.
const views = blk: {
    @setEvalBranchQuota(10_000);
    break :blk [_]View{
        .{ .eye = inHole(0.046, -0.050, -0.043), .to = inHole(0.30, -0.006, -0.012) }, // in the hollow, looking out
        .{ .eye = inHole(0.140, -0.004, -0.008), .to = inHole(1.14, -0.02, 0.02) }, // on its way out
        .{ .eye = onLimb(2.34), .to = onLimb(2.34) + V{ 0.76, -0.30, 0.58 } }, // on the limb, looking into the wood
        .{ .eye = .{ 5.55, 6.84, 0.0 }, .to = layout.landing(0.9) + V{ 0, 0.14, 0.05 }, .leaps = true }, // over the gap
        .{ .eye = onPath(0.86, 0.066), .to = layout.beside(1.86, -0.10) + V{ 0, -0.16, 0 } }, // running to the log
        .{ .eye = onPath(run - 0.145, 0.080), .to = onPath(run, 0.014) }, // the acorn, found
        .{ .eye = onPath(run - 0.10, 0.098), .to = onPath(run + 0.9, -0.20), .carries = true, .tipped = -0.75 }, // held to look at
        .{ .eye = onPath(run - 0.10, 0.098), .to = onPath(run + 0.9, -0.20), .carries = true, .tipped = 0.95 }, // from below
        .{ .eye = onPath(run - 0.10, 0.098), .to = onPath(run + 0.9, 0.95) }, // up into the crowns
        .{ .eye = onPath(-0.15, 0.10), .to = .{ 0, 1.2, 0 } }, // the foot of the oak
    };
};
const run = layout.acorn_run;

/// From the oak's axis at the middle of its door.
fn inHole(x: f32, y: f32, z: f32) V {
    return layout.axis(layout.hole.y) + V{ x, y, z };
}
fn onLimb(s: f32) V {
    return layout.limb(s) + V{ 0, layout.limbRadius(s) + 0.074, 0 };
}
fn onPath(along: f32, over: f32) V {
    const p = layout.beside(along, 0);
    return .{ p[0], layout.ground(p[0], p[2]) + over, p[2] };
}

var me: Squirrel = undefined;
/// From where its eye would be to where the view has it; gone once it moves.
var held_off: V = @splat(0);
var shown: ?u32 = null;
var paws: Paws = .{};
var limbs: Paws.Limbs = undefined;
var pressed: std.EnumSet(bagel.Key) = .empty;
/// The acorn, where it lies, and how far it has come from there into its paws: 0 to 1.
var acorn: struct { id: bagel.InstanceId, at: V, lies: V, carried: bool = false, lifted: f32 = 0, tipped: f32 = 1.35 } = undefined;

const Falling = struct { id: bagel.InstanceId, from: V, phase: f32, drop: f32 };
var falling: [70]Falling = undefined;
/// What the film lights the hollow with besides the sun: a soft lamp in its door, that shines in.
var lamps = [_]bagel.Lamp{.{ .position = inHole(0.272, -0.005, 0), .radius = 0.047, .reach = 0.6, .facing = .{ -1, 0, 0 }, .highlight = 0 }};
/// The air in there, where the sun shows as a shaft.
const dust = [_]bagel.Dust{.{ .centre = inHole(0.115, 0.045, 0), .half = .{ 0.17, 0.165, 0.135 }, .density = 0.75, .motes = 50_000, .mote_radius = 0.0011 }};
var clock: f32 = 0;

pub fn init(app: *bagel.App) !void {
    const loose = try wood.grow(app);
    const p = layout.acorn;
    const lies: V = .{ p[0], layout.ground(p[0], p[2]) + 0.0125, p[2] };
    acorn = .{ .id = try app.addInstance(loose.acorn, place.still), .at = lies, .lies = lies };
    var seed: std.Random.DefaultPrng = .init(4);
    const random = seed.random();
    for (loose.leaves, 0..) |leaf, k| {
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
    e.weather.fog_density = 0.0075;
    e.weather.fog_falloff = 25;
    e.weather.fog_shadow_range = 150;
    e.weather.cirrus = 0.7;
    e.weather.cirrus_cover = 0.6;
    // Blue from the sky between the trees.
    e.weather.fog_tint = .{ 1.6, 2.1, 2.7 };
    e.weather.fog_sun = 1;
    e.weather.wind_speed = 2;
    e.far_ridges = 0;
    // These crowns are open enough for the sky to be reckoned leaf by leaf, not darkened by the metre.
    e.tree_height = 0;
    e.tone_curve = .agx_contrast;
    e.follow_scene = 0.7;
    e.exposure_compensation = 0.4;
    // As the film was graded: warm lights, cool shades.
    e.grade.white = .{ 0.95, 1.03, 1.18 };
    e.grade.slope = .{ 1.010, 1.002, 0.988 };
    e.grade.offset = .{ -0.003, 0, 0.006 };
    e.grade.saturation = 1.07;
    e.lens = .{ .aperture = 0.0015, .vignette = 0.45, .glare = 0.015, .shutter = 1.0 / 70.0 };
    e.lamps = &lamps;
    e.dust = &dust;
    e.exposure = e.meteredExposure();
    app.camera.near = 0.006;
    app.camera.fov_y = 0.97;
    // The eye is a hand's breadth from what it sees: shadows and bounced light in cells to suit.
    app.setEffects(.{ .fine_casters = true, .irradiance_volume = true, .world_scale = 0.25, .near_shadows = 1 });
    look(views[0]);
}

fn look(v: View) void {
    me = if (v.leaps) .{ .at = v.eye, .rides = v.eye, .over = v.eye, .airborne = true } else .init(v.eye);
    me.ahead = unit(v.to - v.eye);
    me.front = me.ahead;
    held_off = v.eye - me.sees().at;
    acorn.carried = v.carries;
    acorn.tipped = v.tipped;
    acorn.lifted = if (v.carries) 1 else 0;
    acorn.at = if (v.carries) held(me.sees()) else acorn.lies;
    paws.cut(body());
}

/// What its arms go by.
fn body() Paws.Body {
    var b = me.body();
    b.eye += held_off;
    b.tucked = inside(b.eye);
    if ((acorn.carried or acorn.lifted > 0.3) and layout.length(acorn.at - b.eye) < 0.18) b.holds = acorn.at;
    return b;
}

fn inside(at: V) bool {
    return layout.length(at - layout.hole.room) < 0.17;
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

/// Where the acorn is while it is carried.
fn held(e: Squirrel.Eye) V {
    return e.at + held_off + e.ahead * splat(0.0605) - e.up * splat(0.011);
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
        for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7", .@"8", .@"9", .@"0" }, views) |key, v| if (once(in, key)) {
            look(v);
            app.cameraCut();
        };
        if (in.held(.left)) app.environment.time_of_day = @max(5, app.environment.time_of_day - dt);
        if (in.held(.right)) app.environment.time_of_day = @min(20, app.environment.time_of_day + dt);
        app.environment.exposure = app.environment.meteredExposure();
        if (in.buttonHeld(.right)) me.look(0.003 * in.mouse_delta[0], -0.003 * in.mouse_delta[1]);
        var want: V = @splat(0);
        const right = unit(cross(me.ahead, me.crown));
        if (in.held(.w)) want += me.ahead;
        if (in.held(.s)) want -= me.ahead;
        if (in.held(.d)) want += right;
        if (in.held(.a)) want -= right;
        if (once(in, .space)) me.leap(me.ahead);
        me.move(want, if (in.held(.left_shift)) Squirrel.hurry else 1, dt);
        if (me.airborne or dot(want, want) > 0) held_off *= splat(@exp(-6 * dt));
    }
    // White, and as much less than the sun whatever the hour.
    lamps[0].light = V{ 0.0032, 0.0037, 0.0054 } * app.environment.sunLight(0);
    const sight = me.sees();
    const at = sight.at + held_off;
    const ahead = sight.ahead;
    const side = unit(cross(ahead, sight.up));
    app.camera.position = at;
    app.camera.target = at + ahead * splat(16);
    app.camera.up = sight.up;

    if (once(in, .e)) {
        if (acorn.carried) {
            acorn.carried = false;
            acorn.lies = at + ahead * splat(0.05);
            // It rolls to where it lies.
            for (0..400) |_| {
                if (layout.distance(acorn.lies) < 0.0125) break;
                acorn.lies[1] -= 0.004;
            }
            for (0..20) |_| acorn.lies += layout.normal(acorn.lies) * splat(0.0125 - layout.distance(acorn.lies));
        } else if (layout.length(acorn.at - at) < 0.6) acorn.carried = true;
    }
    acorn.lifted = std.math.clamp(acorn.lifted + (if (acorn.carried) @as(f32, 2) else -2) * dt, 0, 1);
    // Its paws reach it before it leaves the ground.
    const lifts = layout.smooth(0.3, 1, acorn.lifted);
    acorn.at = acorn.lies + (held(sight) - acorn.lies) * splat(lifts);
    // The way its cup points and one side of it, as it lies and as it is held.
    const lying = [2]V{ unit(.{ -0.86, 0.20, -0.44 }), unit(.{ -0.44, 0, 0.86 }) };
    const axis = unit(lying[0] + (sight.up * splat(@cos(acorn.tipped)) + ahead * splat(@sin(acorn.tipped)) - lying[0]) * splat(lifts));
    const beside = lying[1] + (side - lying[1]) * splat(lifts);
    const across = unit(beside - axis * splat(dot(beside, axis)));
    try app.updateInstance(acorn.id, frame(acorn.at, across, axis, cross(across, axis), 1));

    // The eye is sharp where it looks, a hand's breadth away at the nearest, but past an acorn held up tip first.
    // Deep in the hollow it looks at the door's rim, not through it.
    const door: f32 = if (inside(at)) layout.length(at - layout.axis(layout.hole.y) - V{ layout.radius(layout.hole.y, 0), 0, 0 }) else 0;
    const looks_at = acorn.carried and acorn.tipped > 0;
    const near = 1 / std.math.clamp(if (looks_at) layout.length(acorn.at - at) else if (acorn.carried) 0.45 else if (door > 0.15) door else sees(at, ahead), 0.055, 12);
    const lens = &app.environment.lens;
    // Its pupil: wide in the dark and on what it holds, narrow in a leap.
    lens.aperture = if (looks_at) 0.0022 else if (me.airborne) 0.0007 else if (inside(at)) 0.0028 else 0.0017;
    // Deep in the dark of the hollow it lets the wood outside go white.
    const lift: f32 = if (inside(at)) 0.8 + 2.8 * std.math.clamp((lamps[0].position[0] - at[0]) / 0.226, 0, 1) else 0.8;
    app.environment.exposure_compensation = if (app.bench_view != null) lift else std.math.lerp(app.environment.exposure_compensation, lift, 1 - @exp(-4 * dt));
    lens.focus = if (app.bench_view != null) 1 / near else 1 / std.math.lerp(1 / lens.focus, near, 1 - @exp(-7 * dt));
    paws.update(body(), dt);
    try limbs.show(app, paws, body());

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
