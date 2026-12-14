//! Stand-in for the forest: one million boxes over a 4 km square, seen from a camera on a scripted loop.

const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;

const count = 1_000_000;
const half_extent = 2000;

var time: f32 = 0;

pub fn init(app: *bagel.App) !void {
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
    }
    try app.addInstances(box, instances);
}

/// Circles the square at 1 km radius, bobbing between 20 and 60 m, looking ahead and down.
pub fn update(app: *bagel.App, dt: f32) !void {
    time += dt;
    const a = time * 0.04;
    const ahead = a + 0.15;
    app.camera.position = .{ @cos(a) * 1000, 40 + 20 * @sin(time * 0.3), @sin(a) * 1000 };
    app.camera.target = .{ @cos(ahead) * 1000, 0, @sin(ahead) * 1000 };
}
