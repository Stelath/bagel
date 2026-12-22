//! The water of the falls, after a photo: each strand on the cliff's lip (tools/sites/falls.zig). Places and speeds are in
//! the site's frame, metres right of its camera and ahead, heights over the ground the camera stands on.
const bagel = @import("bagel");
const math = bagel.math;

const Strand = struct { at: [3]f32, speed: [2]f32, width: f32, spread: f32, drops: u32, threads: u32, mist: f32 = 0.2 };
const strands = [_]Strand{
    .{ .at = .{ -10.46, 53.5, 10.9 }, .speed = .{ -0.9, -0.6 }, .width = 0.3, .spread = 0.35, .drops = 5400, .threads = 4 },
    .{ .at = .{ -8.68, 50.0, 10.9 }, .speed = .{ -0.3, -0.3 }, .width = 0.5, .spread = 0.08, .drops = 1500, .threads = 4, .mist = 0 },
    .{ .at = .{ -7.00, 47.2, 11.2 }, .speed = .{ -0.6, -0.6 }, .width = 0.25, .spread = 0.4, .drops = 5400, .threads = 4 },
    .{ .at = .{ -5.81, 45.1, 11.5 }, .speed = .{ -1.3, -0.9 }, .width = 0.5, .spread = 0.7, .drops = 12600, .threads = 7 },
    .{ .at = .{ -4.72, 43.3, 9.8 }, .speed = .{ -0.9, -0.9 }, .width = 0.3, .spread = 0.25, .drops = 9000, .threads = 4 },
    .{ .at = .{ -4.03, 42.1, 10.3 }, .speed = .{ -0.8, -0.6 }, .width = 0.3, .spread = 0.6, .drops = 3300, .threads = 4 },
    .{ .at = .{ -3.05, 40.5, 10.2 }, .speed = .{ 0.1, -0.6 }, .width = 0.35, .spread = 0.25, .drops = 10800, .threads = 3 },
    .{ .at = .{ -2.46, 39.8, 9.7 }, .speed = .{ 0.2, -0.3 }, .width = 0.12, .spread = 0.2, .drops = 1050, .threads = 2, .mist = 0 },
    .{ .at = .{ 0.05, 37.3, 11.5 }, .speed = .{ -1.0, -0.6 }, .width = 0.4, .spread = 0.6, .drops = 12600, .threads = 6 },
    .{ .at = .{ 0.29, 37.0, 11.3 }, .speed = .{ 0.0, -0.3 }, .width = 0.04, .spread = 0.03, .drops = 660, .threads = 1, .mist = 0 },
    .{ .at = .{ 0.98, 36.3, 11.5 }, .speed = .{ 0.0, -0.8 }, .width = 0.35, .spread = 0.4, .drops = 13800, .threads = 4 },
    .{ .at = .{ 1.57, 35.7, 11.5 }, .speed = .{ 0.2, -0.7 }, .width = 0.2, .spread = 0.45, .drops = 7800, .threads = 3 },
    .{ .at = .{ 2.45, 34.8, 10.9 }, .speed = .{ 0.05, -0.3 }, .width = 0.06, .spread = 0.05, .drops = 600, .threads = 1, .mist = 0 },
    .{ .at = .{ 3.97, 33.3, 11.4 }, .speed = .{ 0.4, -0.7 }, .width = 0.4, .spread = 0.4, .drops = 12600, .threads = 5 },
    .{ .at = .{ 5.87, 31.7, 10.0 }, .speed = .{ 0.6, -0.3 }, .width = 0.15, .spread = 0.3, .drops = 2700, .threads = 2 },
    .{ .at = .{ 8.70, 29.8, 11.4 }, .speed = .{ 1.4, -0.5 }, .width = 0.3, .spread = 0.5, .drops = 7800, .threads = 4 },
    .{ .at = .{ 10.06, 29.0, 10.5 }, .speed = .{ 0.2, -0.3 }, .width = 0.1, .spread = 0.1, .drops = 750, .threads = 2, .mist = 0 },
    .{ .at = .{ 10.64, 28.6, 7.7 }, .speed = .{ 0.3, -0.4 }, .width = 0.4, .spread = 0.3, .drops = 4500, .threads = 5 },
};

/// Veils over the rock at the foot, then the wet hollow the water gathers in.
const Sheet = struct { from: [3]f32, to: [3]f32, outward: [3]f32, width: f32, foam: f32 };
const sheets = [_]Sheet{
    .{ .from = .{ -10.4, 53.6, 3.0 }, .to = .{ -13.1, 52.6, -1.0 }, .outward = .{ -0.8, -0.5, 0.5 }, .width = 2.4, .foam = 0.55 },
    .{ .from = .{ -6.4, 46.4, 3.8 }, .to = .{ -9.0, 45.0, -1.0 }, .outward = .{ -0.8, -0.5, 0.5 }, .width = 4.2, .foam = 0.62 },
    .{ .from = .{ -2.6, 39.9, 5.2 }, .to = .{ -4.6, 37.7, -1.0 }, .outward = .{ -0.7, -0.7, 0.4 }, .width = 2.6, .foam = 0.6 },
    .{ .from = .{ 3.2, 33.9, 4.8 }, .to = .{ 1.4, 32.1, -1.0 }, .outward = .{ -0.7, -0.7, 0.4 }, .width = 1.6, .foam = 0.6 },
    .{ .from = .{ 10.6, 29.2, 2.2 }, .to = .{ 10.0, 27.8, -1.0 }, .outward = .{ -0.5, -0.8, 0.4 }, .width = 1.8, .foam = 0.6 },
    .{ .from = .{ -11.0, 47.0, -1.0 }, .to = .{ 6.0, 30.0, -1.0 }, .outward = .{ 0, 0, 1 }, .width = 5.0, .foam = 0.1 },
};

/// `x`, `z` and `yaw` are the site's frame, as its camera's.
pub fn pour(app: *bagel.App, ground: anytype, x: f32, z: f32, yaw: f32) !void {
    const level = ground.height(x, z);
    const c = @cos(yaw);
    const s = @sin(yaw);
    var falling: [strands.len]bagel.Strand = undefined;
    for (&falling, strands) |*to, f| {
        const from = turned(f.at, c, s) + math.Vec3{ x, level, z };
        const v = turned(.{ f.speed[0], f.speed[1], 0 }, c, s);
        to.* = .{ .from = from, .velocity = .{ v[0], v[2] }, .foot = ground.height(from[0] + v[0], from[2] + v[2]), .width = f.width, .spread = f.spread, .drops = f.drops, .threads = f.threads, .mist = f.mist };
    }
    var running: [sheets.len]bagel.Sheet = undefined;
    for (&running, sheets) |*to, f| to.* = .{
        .from = turned(f.from, c, s) + math.Vec3{ x, level, z },
        .to = turned(f.to, c, s) + math.Vec3{ x, level, z },
        .outward = turned(f.outward, c, s),
        .width = f.width,
        .foam = f.foam,
    };
    try app.drawFalls(&falling, &running);
}

/// Right, ahead and up in the frame as the world's x, y and z.
fn turned(v: [3]f32, c: f32, s: f32) math.Vec3 {
    return .{ v[1] * c - v[0] * s, v[2], v[1] * s + v[0] * c };
}
