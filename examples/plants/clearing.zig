//! A small clearing in a mixed wood, all of it from the recipes in plants/. Left and right walk round it, up and down go
//! nearer the middle and away, W and S look up and down; Q and E move the sun, Z and X the wind. `--view 0` to `7` stand
//! an eighth of the way round from each other.
const std = @import("std");
const bagel = @import("bagel");
const ground = @import("clearing_ground.zig");
const smooth = ground.smooth;
const V = bagel.math.Vec3;

var turn: f32 = 0;
var away: f32 = 4.4;
/// Metres up that one looks, at the far side.
var up: f32 = 1.5;
var hour: f32 = 15;
var wind: f32 = 2.5;

/// A thing's model, the pixels under which it is left out if it is small, and how far it bends in the wind.
const Kind = struct { []const u8, ?f32, bagel.WindResponse, bagel.Settler };

/// The large ones first, then what grows in their shade, at their feet or in the gaps.
const kinds = [_]Kind{
    .{ "oak", null, .{ .bend = 1 }, .{ .by_hand = &.{on(-10.5, -9, 0, 1.2)}, .tries = 0.012, .grows = broad, .apart = 8, .foot = 0.6, .crown = 5, .shade = 0.6, .scale = .{ 1, 1.4 } } },
    .{ "oak_other", null, .{ .bend = 1 }, .{ .by_hand = &.{on(12.5, 4.5, 100, 1.15)}, .tries = 0.012, .grows = broad, .apart = 8, .foot = 0.6, .crown = 5, .shade = 0.6, .scale = .{ 1, 1.4 } } },
    .{ "pole", null, .{ .bend = 1 }, .{ .by_hand = &.{ on(-7.4, -1.8, 0, 1), on(2.2, -8.8, 90, 0.9), on(-9.8, -3.4, 200, 1.1) }, .tries = 0.05, .grows = trees, .apart = 2.4, .foot = 0.3, .crown = 1.6, .shade = 0.3, .scale = .{ 0.85, 1.1 } } },
    .{ "spruce", null, .{ .bend = 1 }, .{ .by_hand = &.{on(6.5, -8.5, 40, 0.55)}, .tries = 0.07, .grows = dark, .apart = 3, .foot = 0.8, .crown = 2.4, .shade = 0.6, .scale = .{ 0.4, 1 } } },
    .{ "hazel", null, .{ .bend = 2 }, .{ .tries = 0.05, .grows = shrubs, .apart = 2.2, .foot = 0.3, .crown = 1.6, .shade = 0.4, .scale = .{ 0.8, 1.2 } } },
    .{ "hazel_other", null, .{ .bend = 2 }, .{ .tries = 0.05, .grows = shrubs, .apart = 2.2, .foot = 0.3, .crown = 1.6, .shade = 0.4, .scale = .{ 0.8, 1.2 } } },
    .{ "snag", null, .still, .{ .by_hand = &.{on(-1.5, -7.6, 0, 1)}, .tries = 0.003, .grows = trees, .apart = 9, .foot = 0.4 } },
    .{ "log", null, .still, .{ .by_hand = &.{on(0.6, -0.7, 24, 1)}, .tries = 0.01, .grows = trees, .apart = 5, .foot = 0.35, .lies = true, .sink = 0.05 } },
    .{ "mossy_stone", null, .still, .{ .by_hand = &.{ on(-2.3, 0.5, 0, 0.8), on(-2.75, 0.05, 130, 0.45), on(2.6, -2.7, 200, 1.3) }, .tries = 0.03, .grows = edge, .apart = 1.5, .foot = 0.25, .sink = 0.06, .scale = .{ 0.4, 1 } } },
    // Sawn and stacked by somebody, as long as an arm.
    .{ "cut_log", null, .still, .{ .by_hand = &pile(0), .foot = 0.4 } },
    .{ "cut_log_other", null, .still, .{ .by_hand = &pile(1), .foot = 0.4 } },
    .{ "split_log", null, .still, .{ .by_hand = &pile(2), .foot = 0.4 } },
    .{ "windfall", 4, .still, .{ .tries = 0.03, .grows = edge, .apart = 2, .foot = 0.1, .lies = true, .scale = .{ 0.7, 1.1 } } },
    .{ "fern", 4, .{ .limp = 0.35 }, .{ .by_hand = &.{ on(0.2, 2.5, 0, 0.8), on(2.1, 1.7, 70, 1), on(3, 0.35, 160, 0.75), on(-0.9, 2, 220, 0.65) }, .tries = 1.1, .grows = ferns, .apart = 0.55, .foot = 0.12, .crown = 0.6, .shade = 0.5, .clump = 2.4, .scale = .{ 0.6, 1.2 } } },
    .{ "fern_other", 4, .{ .limp = 0.35 }, .{ .tries = 0.6, .grows = ferns, .apart = 0.6, .foot = 0.12, .crown = 0.6, .shade = 0.5, .clump = 2.4, .scale = .{ 0.6, 1.2 } } },
    .{ "archangel", 6, .{ .limp = 0.3 }, .{ .tries = 7, .grows = carpet, .apart = 0.2, .lies = true, .clump = 2, .scale = .{ 0.8, 1.4 } } },
    .{ "ground_ivy", 6, .{ .limp = 0.05 }, .{ .tries = 0.5, .grows = edge, .apart = 0.8, .lies = true } },
    .{ "grass", 6, .{ .limp = 0.8 }, .{ .tries = 22, .grows = turf, .clump = 1.6, .scale = .{ 0.35, 0.85 } } },
    .{ "grass_dry", 6, .{ .limp = 0.7 }, .{ .tries = 8, .grows = turf, .clump = 1.1, .scale = .{ 0.4, 0.9 } } },
    .{ "sticks", 6, .still, .{ .tries = 1.6, .grows = litter, .lies = true } },
    .{ "litter", 8, .still, .{ .tries = 9, .grows = litter, .lies = true, .clump = 1.2, .scale = .{ 0.55, 0.95 } } },
};

fn on(x: f32, z: f32, degrees: f32, scale: f32) bagel.Instance {
    @setEvalBranchQuota(100_000);
    const half = 0.5 * std.math.degreesToRadians(degrees);
    return .{ .position = .{ x, ground.height(x, z), z }, .scale = scale, .rotation = .{ 0, @sin(half), 0, @cos(half) } };
}

/// Those of the woodpile's three rows that are the `which`th of three kinds.
fn pile(comptime which: usize) [3]bagel.Instance {
    var out: [3]bagel.Instance = undefined;
    var n: usize = 0;
    for ([_]usize{ 4, 3, 2 }, 0..) |many, up_by| for (0..many) |i| {
        defer n += 1;
        if (n % 3 != which) continue;
        const off = 0.19 * (@as(f32, @floatFromInt(i)) - 0.5 * @as(f32, @floatFromInt(many - 1)));
        // Side by side across their length, turned as the pile is.
        const degrees = 28;
        const a = std.math.degreesToRadians(degrees);
        out[n / 3] = on(-3.5 + off * @sin(a), -4.3 + off * @cos(a), degrees + (if (n % 2 == 0) 0 else 180), 0.62);
        out[n / 3].position[1] = ground.height(-3.5, -4.3) + 0.165 * @as(f32, @floatFromInt(up_by));
    };
    return out;
}

fn from(s: bagel.Site) f32 {
    return std.math.hypot(s.x, s.z);
}
fn trees(s: bagel.Site) f32 {
    return smooth(8.5, 10, from(s)) * smooth(1, 2, s.clear);
}
/// Whose crowns end where the clearing begins.
fn broad(s: bagel.Site) f32 {
    return smooth(11.5, 13.5, from(s)) * smooth(1, 2, s.clear);
}
/// Here and there among the others, and close together further off, where nobody sees out of the wood.
fn dark(s: bagel.Site) f32 {
    return (0.15 + 0.85 * smooth(17, 24, from(s))) * trees(s);
}
/// Where light still comes in from the clearing.
fn shrubs(s: bagel.Site) f32 {
    return smooth(6.8, 8, from(s)) * (0.35 + 0.65 * smooth(15, 11, from(s))) * smooth(0.5, 1.2, s.clear);
}
fn edge(s: bagel.Site) f32 {
    return smooth(4.8, 7, from(s)) * (0.6 + 0.4 * s.patch);
}
/// In clumps, in the half shade.
fn ferns(s: bagel.Site) f32 {
    return smooth(-0.1, 0.5, s.patch + 0.7 * s.hollow) * (0.15 + 0.85 * smooth(2.5, 6.5, from(s))) * smooth(18, 12, from(s));
}
fn carpet(s: bagel.Site) f32 {
    return smooth(-0.2, 0.5, s.patch) * (0.35 + 0.65 * smooth(3, 6, from(s))) * smooth(16, 11, from(s));
}
/// Where the sun comes down.
fn turf(s: bagel.Site) f32 {
    return smooth(8.5, 4, from(s)) * smooth(0.5, 0.9, s.light) * smooth(-0.9, 0.2, s.patch);
}
fn litter(s: bagel.Site) f32 {
    return (0.5 + 0.5 * smooth(2.5, 6, from(s))) * smooth(16, 11, from(s));
}

fn height(_: void, x: f32, z: f32) f32 {
    return ground.height(x, z);
}

pub fn init(app: *bagel.App) !void {
    const still: bagel.Instance = .{ .position = @splat(0), .scale = 1, .rotation = .{ 0, 0, 0, 1 } };
    inline for (0..ground.across * ground.across + 1) |i| _ = try app.addInstance(try app.addBakedMesh(std.fmt.comptimePrint("floor_{d}", .{i})), still);

    var arena: std.heap.ArenaAllocator = .init(app.allocator);
    defer arena.deinit();
    var settlers: [kinds.len]bagel.Settler = undefined;
    for (kinds, &settlers) |k, *s| s.* = k[3];
    const reach = ground.wide - 8;
    for (kinds, try bagel.settle(arena.allocator(), .{ -reach, -reach }, .{ reach, reach }, {}, height, &settlers, 3)) |k, found| {
        const mesh = try if (k[1]) |px| app.addDetailMesh(k[0], .{ .minimum_px = px }) else app.addBakedMesh(k[0]);
        if (k[2].bend + k[2].limp > 0) app.setWind(mesh, .{ .bend = k[2].bend, .limp = k[2].limp, .branch = 1 }, .{ .bend = k[2].bend, .limp = k[2].limp, .branch = 1, .flutter = 1 });
        try app.addInstances(mesh, found);
    }

    app.environment.latitude = 50;
    app.environment.exposure_compensation = 3.9;
    app.environment.tone_curve = .agx_contrast;
    // A mild afternoon after rain: the sun through a thin veil of cloud, the air still damp.
    app.environment.weather = .{ .cloud_cover = 1, .cloud_depth = 1.2, .fog_density = 0.0011, .fog_falloff = 25, .fog_shadow_range = 50, .wetness = 0.15 };
    app.camera.fov_y = 0.85;
    app.camera.near = 0.03;
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (dt == 0) {
        if (v > 7) return error.InvalidView;
        turn = std.math.tau / 8.0 * @as(f32, @floatFromInt(v));
    };
    const keys = &app.input;
    if (keys.held(.left)) turn -= 0.2 * dt;
    if (keys.held(.right)) turn += 0.2 * dt;
    if (keys.held(.up)) away = @max(0.5, away - dt);
    if (keys.held(.down)) away = @min(30, away + dt);
    if (keys.held(.w)) up = @min(12, up + dt);
    if (keys.held(.s)) up = @max(0, up - dt);
    if (keys.held(.q)) hour = @max(6, hour - dt);
    if (keys.held(.e)) hour = @min(20, hour + dt);
    if (keys.held(.z)) wind = @max(0, wind - 3 * dt);
    if (keys.held(.x)) wind = @min(20, wind + 3 * dt);
    const x = away * @sin(turn);
    const z = away * @cos(turn);
    app.camera.position = .{ x, ground.height(x, z) + 1.55, z };
    app.camera.target = .{ -0.6 * x, up, -0.6 * z };
    app.environment.time_of_day = hour;
    app.environment.weather.wind_speed = wind;
    app.environment.exposure = app.environment.meteredExposure();
}
