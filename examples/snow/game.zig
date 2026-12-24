//! A bank of snow and a board that carves down it, over and over: powder and clods torn from the snow it ploughs, in the sun.
//! Views: 0 carried beside it, against the sun, 1 close by the track, 2 carried ahead of the board and looking back at it,
//! 3 from below, with the sun behind, 4 close over a track it has left,
//! 5 the same in a storm.
const std = @import("std");
const bagel = @import("bagel");
const Vec3 = bagel.math.Vec3;

const cells = 240;
const cell = 0.25;
const fall = 0.42;
/// Metres of snow.
const deep = 0.4;
/// Seconds a run takes.
const run = 3.2;
const smoke = 0;
const powder = 1;
const clods = 2;

var board: bagel.InstanceId = undefined;
var time: f32 = 0;
var view: u32 = 0;
var counting = false;
var quality: bagel.Quality = .native;
var asked = false;

fn splat(x: f32) Vec3 {
    return @splat(x);
}

fn height(x: f32, z: f32) f32 {
    return -fall * z + 0.35 * @sin(x * 0.43 + 0.6) * @cos(z * 0.31) + 0.12 * @sin(x * 1.3 + z * 0.7) + 0.05 * @sin(z * 2.1 - x * 0.9);
}

fn above(x: f32, z: f32) Vec3 {
    const e = 0.05;
    return bagel.math.normalize(.{ height(x - e, z) - height(x + e, z), 2 * e, height(x, z - e) - height(x, z + e) });
}

pub fn init(app: *bagel.App) !void {
    const a = app.allocator;
    const side = cells + 1;
    const vertices = try a.alloc(bagel.Vertex, side * side);
    defer a.free(vertices);
    const indices = try a.alloc(u32, cells * cells * 6);
    defer a.free(indices);
    for (0..side) |j| for (0..side) |i| {
        const x = (@as(f32, @floatFromInt(i)) - cells / 2) * cell;
        const z = (@as(f32, @floatFromInt(j)) - cells / 2) * cell;
        vertices[j * side + i] = .{ .position = .{ x, height(x, z) - deep, z }, .normal = above(x, z) };
    };
    for (0..cells) |j| for (0..cells) |i| {
        const v: u32 = @intCast(j * side + i);
        indices[(j * cells + i) * 6 ..][0..6].* = .{ v, v + side, v + 1, v + 1, v + side, v + side + 1 };
    };
    const laid = try a.alloc(f32, side * side);
    defer a.free(laid);
    for (vertices, laid) |v, *h| h.* = v.position[1] + deep;
    try app.layPack(.{ .corner = @splat(-cells / 2 * cell), .spacing = cell, .size = @splat(side), .heights = laid, .deep = deep - 0.02, .colour = .{ 0.86, 0.88, 0.9 }, .uneven = 0.004, .stands = 4, .flies = &.{
        .{ .kind = smoke, .part = 0.008, .size = .{ 0.00004, 0.0002 } },
        .{ .kind = powder, .part = 0.12, .size = .{ 0.00025, 0.002 } },
        .{ .kind = clods, .part = 0.2, .size = .{ 0.007, 0.035 } },
    } });
    _ = try app.addInstance(try app.addMesh(.{ .vertices = vertices, .indices = indices, .color = .{ 0.86, 0.88, 0.9 } }), .{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } });
    var plank = bagel.shapes.box;
    plank.color = .{ 0.55, 0.05, 0.03 };
    var corners = plank.vertices[0..24].*;
    for (&corners) |*v| v.position = .{ v.position[0] * 0.28, v.position[1] * 0.03, v.position[2] * 1.6 };
    plank.vertices = &corners;
    board = try app.addInstance(try app.addMesh(plank), .{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } });
    try app.drawGrains(&.{
        // The dust of broken crystals, that hangs in the air.
        .{ .count = 160_000, .colour = .{ 0.95, 0.97, 0.99 }, .density = 700, .forward = 0.5, .many = 16000, .apart = .{ 0.015, 0.06 }, .bounce = 0, .friction = 0.8, .flies = 4, .lies = 0 },
        .{ .count = 700_000, .colour = .{ 0.93, 0.95, 0.97 }, .density = 700, .forward = 0.6, .glint = 1, .bounce = 0.05, .friction = 0.7, .flies = 5, .lies = 0 },
        .{ .count = 60_000, .colour = .{ 0.88, 0.9, 0.93 }, .density = 280, .forward = 0.05, .bounce = 0.12, .friction = 0.62, .flies = 5, .lies = 6 },
    });
    app.setQuality(quality);
    app.environment.ground_albedo = .{ 0.8, 0.82, 0.85 };
    app.environment.day_of_year = 50;
    app.environment.time_of_day = 15.8;
    app.environment.exposure = app.environment.meteredExposure();
    app.environment.exposure_compensation = 0.1;
    // As a camera sets itself for snow in the sun: neutral, and hard.
    app.environment.grade = .{ .white = .{ 0.92, 1, 1.18 }, .slope = @splat(1.12), .power = @splat(1.25) };
    app.environment.tone_curve = .agx_contrast;
    app.environment.lens.glare = 0.02;
    app.environment.lens.shutter = 1.0 / 240.0;
    app.environment.weather.wind_speed = 1.5;
}

/// Where the board is `t` seconds into its run.
fn place(t: f32) Vec3 {
    const x = 2.6 * @sin(t * 2 * std.math.pi / run * 1.5);
    const z = -13 + 8.5 * t;
    return .{ x, height(x, z), z };
}

const Stand = struct { at: Vec3, middle: Vec3, turn: bagel.math.Quat, ahead: Vec3, up: Vec3, right: Vec3, lean: f32 };

/// How the board stands `t` seconds into its run.
fn stand(t: f32) Stand {
    const h = 1.0 / 240.0;
    const at = place(t);
    const v = (place(t + h) - place(t - h)) / splat(2 * h);
    const bend = (place(t + h) - splat(2) * at + place(t - h)) / splat(h * h);
    const up = above(at[0], at[2]);
    const ahead = bagel.math.normalize(v - up * splat(bagel.math.dot(v, up)));
    const right = bagel.math.cross(ahead, up);
    const lean = std.math.clamp(bagel.math.dot(bend, right) / 30, -1, 1);
    const roll = lean * 0.6;
    // It skids, its tail to the outside of the turn, and goes deeper where it leans harder.
    const heading = ahead * splat(@cos(0.4 * lean)) + right * splat(@sin(0.4 * lean));
    const side = bagel.math.cross(heading, up);
    return .{ .at = at, .middle = at - up * splat(0.03 + 0.09 * @abs(lean)), .turn = facing(heading, up * splat(@cos(roll)) + side * splat(@sin(roll))), .ahead = ahead, .up = up, .right = right, .lean = lean };
}

/// Radians about each axis from turn `a` to turn `b`, for small ones.
fn spun(a: bagel.math.Quat, b: bagel.math.Quat) Vec3 {
    const p: Vec3 = .{ a[0], a[1], a[2] };
    const q: Vec3 = .{ b[0], b[1], b[2] };
    const s = q * splat(a[3]) - p * splat(b[3]) - bagel.math.cross(q, p);
    return s * splat(if (bagel.math.dot(p, q) + a[3] * b[3] < 0) @as(f32, -2) else 2);
}

/// `--quality fast` and the like; `--count 1` prints how many grains are about, for `--bench`: a picture is read back the same way.
pub fn option(name: []const u8, value: []const u8) !bool {
    if (std.mem.eql(u8, name, "--quality")) {
        quality = std.meta.stringToEnum(bagel.Quality, value) orelse return false;
        return true;
    }
    if (!std.mem.eql(u8, name, "--count")) return false;
    counting = std.mem.eql(u8, value, "1");
    return true;
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| view = v;
    if (counting) {
        const g = &app.renderer.grains.?;
        g.flight.count = 1;
        if (asked) if (app.renderer.device.readback()) |b| {
            std.debug.print("about {d}\n", .{std.mem.bytesAsSlice(u32, b[0..64])[6]});
            asked = false;
        };
        if (!asked) app.read = .{ .buffer = .{ g.tally, 64 } };
        asked = true;
    }
    time += dt;
    const t = @mod(time, run);
    const now = stand(t);
    const h = if (dt > 0) dt else 1.0 / 60.0;
    const before = stand(t - h);
    const at = now.at;
    const v = (now.middle - before.middle) / splat(h);
    const up = now.up;
    const ahead = now.ahead;
    const middle = now.middle;
    try app.updateInstance(board, .{ .position = middle, .scale = 1, .rotation = now.turn });
    app.setSolids(&.{.{ .at = middle, .half = .{ 0.14, 0.015, 0.8 }, .turn = now.turn, .velocity = v, .spin = spun(before.turn, now.turn) / splat(h) }});
    const sun = app.environment.sunDirection();
    const low = bagel.math.normalize(.{ sun[0], 0, sun[2] });
    const beside = at - low * splat(3.2);
    const eyes = [_][2]Vec3{
        .{ .{ beside[0], @max(height(beside[0], beside[2]) + 0.4, at[1] + 0.3), beside[2] }, at + up * splat(0.9) },
        .{ .{ -1.4, height(-1.4, 3.2) + 0.45, 3.2 }, .{ 0.8, height(0.8, 0) + 0.3, 0 } },
        .{ at + ahead * splat(1.6) + up * splat(0.7), at - ahead * splat(1.5) + up * splat(0.35) },
        .{ .{ -3, height(-3, 3.5) + 1, 3.5 }, .{ 0.3, height(0.3, -1) + 0.6, -1 } },
        .{ place(0.85) + Vec3{ 0.5, 0.45, 0 }, place(0.68) },
    };
    if (view == 5) app.environment.weather.wind_speed = 11;
    app.camera.position = eyes[@min(view, eyes.len - 1)][0];
    app.camera.target = eyes[@min(view, eyes.len - 1)][1];
}

/// The turn that takes z to `ahead` and y to `up`, both unit and square to each other.
fn facing(ahead: Vec3, up: Vec3) bagel.math.Quat {
    const x = bagel.math.cross(up, ahead);
    const m = [3]Vec3{ x, up, ahead };
    const w = @sqrt(@max(0, 1 + m[0][0] + m[1][1] + m[2][2])) / 2;
    const turn = [3]f32{ @sqrt(@max(0, 1 + m[0][0] - m[1][1] - m[2][2])) / 2, @sqrt(@max(0, 1 - m[0][0] + m[1][1] - m[2][2])) / 2, @sqrt(@max(0, 1 - m[0][0] - m[1][1] + m[2][2])) / 2 };
    return .{ std.math.copysign(turn[0], m[1][2] - m[2][1]), std.math.copysign(turn[1], m[2][0] - m[0][2]), std.math.copysign(turn[2], m[0][1] - m[1][0]), w };
}
