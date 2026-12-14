//! Stand-in for the forest: one million boxes over a 4 km square, seen from a camera on a scripted loop,
//! and a few thousand generated trees, drawn with clustered LOD, along the camera's path. The first key
//! or mouse button hands the camera to the player: hold the right button to look, WASD to move, Q and E
//! for down and up, Shift to go faster; the ground of the baked world, not drawn yet, keeps the free
//! camera at eye height or above. The world's regions stream in around the camera. The left and right
//! arrows move the time of day back and forward.

const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;

const count = 1_000_000;
const half_extent = 2000;
/// Chosen by measurement to keep the scene within a 120 Hz frame on Metal.
const tree_count = 3000;
/// Trees stand in a ring this far either side of the camera's 1 km circle.
const tree_band = 150;

/// Bench view 1: at eye height on the ring of trees, in a clearing of the box field so it sees trees
/// rather than the inside of a box.
const bench_eye: math.Vec3 = .{ 1000, 1.7, 0 };
const clearing_radius = 150;

/// Metres per second, and with Shift held.
const fly_speed = 30;
const fast_speed = 150;
/// Radians per window coordinate of mouse movement.
const look_speed = 0.003;
/// Hours of the day per second while an arrow key is held.
const hours_per_second = 2;
/// Exposure never goes below this, so twilight stays dim rather than turning as bright as day.
const min_exposure = 9;

/// Regions of the baked world nearer than this to the camera stay loaded.
const world_radius = 512;
/// The free camera's eye stays at least this far above the ground.
const eye_height = 1.7;
var world: *bagel.World = undefined;

var time: f32 = 0;
/// Set once the player takes over; null while the scripted loop flies.
var free: ?struct { yaw: f32, pitch: f32 } = null;

pub fn init(app: *bagel.App) !void {
    world = try app.openWorld(world_radius);
    const box = try app.addMesh(bagel.shapes.box);
    const instances = try app.allocator.alloc(bagel.Instance, count);
    defer app.allocator.free(instances);
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    for (instances) |*inst| {
        const scale = 1 + random.float(f32) * random.float(f32) * 7;
        // Any turn about a near-vertical axis: mostly upright, each one leaning a little.
        const axis = math.normalize(.{ (random.float(f32) - 0.5) * 0.4, 1, (random.float(f32) - 0.5) * 0.4 });
        inst.* = .{
            .position = .{ (random.float(f32) * 2 - 1) * half_extent, scale * 0.5, (random.float(f32) * 2 - 1) * half_extent },
            .scale = scale,
            .rotation = math.axisAngle(axis, random.float(f32) * std.math.tau),
        };
        // A box in the clearing stands at the opposite point of the square instead.
        const p = inst.position;
        if (math.length(.{ p[0] - bench_eye[0], 0, p[2] - bench_eye[2] }) < clearing_radius) inst.position = .{ -p[0], p[1], -p[2] };
    }
    try app.addInstances(box, instances);

    const tree = try app.addBakedMesh("tree");
    const trees = try app.allocator.alloc(bagel.Instance, tree_count);
    defer app.allocator.free(trees);
    for (trees) |*inst| {
        const a = random.float(f32) * std.math.tau;
        const r = 1000 + (random.float(f32) * 2 - 1) * tree_band;
        inst.* = .{
            .position = .{ @cos(a) * r, 0, @sin(a) * r },
            .scale = 0.7 + random.float(f32) * 0.6,
            .rotation = math.axisAngle(.{ 0, 1, 0 }, random.float(f32) * std.math.tau),
        };
    }
    try app.addInstances(tree, trees);
}

pub fn update(app: *bagel.App, dt: f32) !void {
    // Last frame's camera; nothing draws the streamed instances yet.
    _ = try world.update(app.camera.position);
    const in = &app.input;
    // The benchmark keeps the engine's fixed environment.
    if (app.bench_view == null) {
        const e = &app.environment;
        if (in.held(.right)) e.time_of_day = @mod(e.time_of_day + hours_per_second * dt, 24);
        if (in.held(.left)) e.time_of_day = @mod(e.time_of_day - hours_per_second * dt, 24);
        e.exposure = meteredExposure(e.*);
    }
    if (app.bench_view == 1) {
        // Looking along the ring and a little up.
        app.camera.position = bench_eye;
        app.camera.target = bench_eye + math.Vec3{ 0, 0.2, 1 };
        return;
    }
    if (free == null and (in.keys.count() > 0 or in.buttons.count() > 0)) {
        const d = math.normalize(app.camera.target - app.camera.position);
        free = .{ .yaw = std.math.atan2(d[2], d[0]), .pitch = std.math.asin(d[1]) };
    }
    const f = if (free) |*f| f else return circle(app, dt);
    if (in.buttonHeld(.right)) {
        f.yaw += in.mouse_delta[0] * look_speed;
        f.pitch = std.math.clamp(f.pitch - in.mouse_delta[1] * look_speed, -1.5, 1.5);
    }
    const forward: math.Vec3 = .{ @cos(f.pitch) * @cos(f.yaw), @sin(f.pitch), @cos(f.pitch) * @sin(f.yaw) };
    const right = math.normalize(math.cross(forward, .{ 0, 1, 0 }));
    const up: math.Vec3 = .{ 0, 1, 0 };
    var move: math.Vec3 = @splat(0);
    if (in.held(.w)) move += forward;
    if (in.held(.s)) move -= forward;
    if (in.held(.d)) move += right;
    if (in.held(.a)) move -= right;
    if (in.held(.e)) move += up;
    if (in.held(.q)) move -= up;
    const speed: f32 = if (in.held(.left_shift) or in.held(.right_shift)) fast_speed else fly_speed;
    if (math.length(move) > 0) app.camera.position += math.normalize(move) * @as(math.Vec3, @splat(speed * dt));
    const p = app.camera.position;
    app.camera.position[1] = @max(p[1], world.ground.height(p[0], p[2]) + eye_height);
    app.camera.target = app.camera.position + forward;
}

/// Circles the square at 1 km radius, bobbing between 20 and 60 m, looking ahead and down.
fn circle(app: *bagel.App, dt: f32) void {
    time += dt;
    const a = time * 0.04;
    const ahead = a + 0.15;
    app.camera.position = .{ @cos(a) * 1000, 40 + 20 * @sin(time * 0.3), @sin(a) * 1000 };
    app.camera.target = .{ @cos(ahead) * 1000, 0, @sin(ahead) * 1000 };
}

/// The exposure value an incident-light meter would pick for sunlight on the ground: log2 of lux over 2.5.
/// shortcut: meters the sun alone, not the sky; meter the frame itself once the sky is drawn from the atmosphere.
fn meteredExposure(e: bagel.Environment) f32 {
    const sun = e.sunLight(0) * @as(math.Vec3, @splat(@max(e.sunDirection()[1], 0)));
    const lux = math.dot(sun, .{ 0.2126, 0.7152, 0.0722 });
    return @max(@log2(@max(lux, 1) / 2.5), min_exposure);
}
