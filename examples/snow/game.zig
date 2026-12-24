//! A bank of snow and a board that carves down it, over and over: powder and clods thrown from its edge, in the sun.
//! Views: 0 carried beside it, against the sun, 1 close by the track, 2 carried ahead of the board and looking back at it,
//! 3 from below, with the sun behind.
const std = @import("std");
const bagel = @import("bagel");
const Vec3 = bagel.math.Vec3;

const cells = 240;
const cell = 0.25;
const fall = 0.42;
/// Seconds a run takes.
const run = 3.2;
const smoke = 0;
const powder = 1;
const clods = 2;

var board: bagel.InstanceId = undefined;
var time: f32 = 0;
var view: u32 = 0;
var last: ?Vec3 = null;
var counting = false;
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
        vertices[j * side + i] = .{ .position = .{ x, height(x, z), z }, .normal = above(x, z) };
    };
    for (0..cells) |j| for (0..cells) |i| {
        const v: u32 = @intCast(j * side + i);
        indices[(j * cells + i) * 6 ..][0..6].* = .{ v, v + side, v + 1, v + 1, v + side, v + side + 1 };
    };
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
        .{ .count = 700_000, .colour = .{ 0.93, 0.95, 0.97 }, .density = 700, .forward = 0.6, .glint = 1, .bounce = 0.05, .friction = 0.7, .flies = 5, .lies = 5 },
        .{ .count = 60_000, .colour = .{ 0.88, 0.9, 0.93 }, .density = 280, .forward = 0.05, .bounce = 0.12, .friction = 0.62, .flies = 5, .lies = 14 },
    });
    app.environment.ground_albedo = .{ 0.8, 0.82, 0.85 };
    app.environment.day_of_year = 50;
    app.environment.time_of_day = 15.8;
    app.environment.exposure = app.environment.meteredExposure();
    app.environment.exposure_compensation = -0.5;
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

/// `--count 1` prints how many grains are about, for `--bench`: a picture is read back the same way.
pub fn option(name: []const u8, value: []const u8) !bool {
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
    const h = 1.0 / 240.0;
    const at = place(t);
    const v = (place(t + h) - place(t - h)) / splat(2 * h);
    const turn = (place(t + h) - splat(2) * at + place(t - h)) / splat(h * h);
    const speed = bagel.math.length(v);
    const up = above(at[0], at[2]);
    const ahead = bagel.math.normalize(v - up * splat(bagel.math.dot(v, up)));
    const right = bagel.math.cross(ahead, up);
    // Its edge bites on the inside of the turn and throws outwards.
    const lean = std.math.clamp(bagel.math.dot(turn, right) / 30, -1, 1);
    const out = right * splat(if (lean > 0) @as(f32, -1) else 1);
    const roll = lean * 0.6;
    const over = up * splat(@cos(roll)) + right * splat(@sin(roll));
    const rotation = facing(ahead, over);
    const middle = at + up * splat(0.06);
    try app.updateInstance(board, .{ .position = middle, .scale = 1, .rotation = rotation });
    app.setSolids(&.{.{ .at = middle, .half = .{ 0.14, 0.015, 0.8 }, .turn = rotation, .velocity = v }});
    const moved = if (last) |l| middle - l else splat(0);
    if (dt > 0 and bagel.math.length(moved) < 1) {
        const hard = @abs(lean);
        const thrown = ahead * splat(0.45 * speed) + (out + up * splat(1.1)) * splat(1.2 + 6 * hard);
        const edge = at + out * splat(0.12) + up * splat(0.02);
        app.throwGrains(.{ .kind = smoke, .count = @intFromFloat(2400 * hard + 60), .at = edge, .along = ahead * splat(0.75), .round = 0.06, .moved = moved, .velocity = thrown, .scatter = 1.2, .size = .{ 0.00004, 0.0002 }, .uneven = 0.8 });
        app.throwGrains(.{ .kind = powder, .count = @intFromFloat(9000 * hard + 300), .at = edge, .along = ahead * splat(0.75), .round = 0.05, .moved = moved, .velocity = thrown, .scatter = 0.9, .size = .{ 0.00025, 0.002 }, .uneven = 0.8 });
        app.throwGrains(.{ .kind = clods, .count = @intFromFloat(90 * hard + 2), .at = edge, .along = ahead * splat(0.7), .round = 0.04, .moved = moved, .velocity = thrown * splat(0.8), .scatter = 1.1, .size = .{ 0.003, 0.035 }, .uneven = 0.8 });
    }
    last = middle;
    const sun = app.environment.sunDirection();
    const low = bagel.math.normalize(.{ sun[0], 0, sun[2] });
    const beside = at - low * splat(3.2);
    const eyes = [_][2]Vec3{
        .{ .{ beside[0], @max(height(beside[0], beside[2]) + 0.4, at[1] + 0.3), beside[2] }, at + up * splat(0.9) },
        .{ .{ -1.4, height(-1.4, 3.2) + 0.45, 3.2 }, .{ 0.8, height(0.8, 0) + 0.3, 0 } },
        .{ at + ahead * splat(1.6) + up * splat(0.7), at - ahead * splat(1.5) + up * splat(0.35) },
        .{ .{ -3, height(-3, 3.5) + 1, 3.5 }, .{ 0.3, height(0.3, -1) + 0.6, -1 } },
    };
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
