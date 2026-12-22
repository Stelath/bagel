//! The water of the falls, after a photo: each strand on the cliff's lip (tools/sites/falls.zig). Places and speeds are in
//! the site's frame, metres right of its camera and ahead, heights over the ground the camera stands on.
const bagel = @import("bagel");

const Strand = struct { at: [3]f32, speed: [2]f32, width: f32, spread: f32, drops: u32, threads: u32, mist: f32 = 0.12 };
pub const strands = [_]Strand{
    .{ .at = .{ -10.46, 53.5, 10.9 }, .speed = .{ -0.9, -0.6 }, .width = 0.3, .spread = 0.35, .drops = 7290, .threads = 4 },
    .{ .at = .{ -8.68, 50.0, 10.9 }, .speed = .{ -0.3, -0.3 }, .width = 0.5, .spread = 0.08, .drops = 2030, .threads = 4, .mist = 0 },
    .{ .at = .{ -7.00, 47.2, 11.2 }, .speed = .{ -0.6, -0.6 }, .width = 0.25, .spread = 0.4, .drops = 7290, .threads = 4 },
    .{ .at = .{ -5.81, 45.1, 11.5 }, .speed = .{ -1.3, -0.9 }, .width = 0.5, .spread = 0.7, .drops = 17010, .threads = 7 },
    .{ .at = .{ -4.72, 43.3, 9.8 }, .speed = .{ -0.9, -0.9 }, .width = 0.3, .spread = 0.25, .drops = 12150, .threads = 4 },
    .{ .at = .{ -4.03, 42.1, 10.3 }, .speed = .{ -0.8, -0.6 }, .width = 0.3, .spread = 0.6, .drops = 4460, .threads = 4 },
    .{ .at = .{ -3.05, 40.5, 10.2 }, .speed = .{ 0.1, -0.6 }, .width = 0.35, .spread = 0.25, .drops = 14580, .threads = 3 },
    .{ .at = .{ -2.46, 39.8, 9.7 }, .speed = .{ 0.2, -0.3 }, .width = 0.12, .spread = 0.2, .drops = 1420, .threads = 2, .mist = 0 },
    .{ .at = .{ 0.05, 37.3, 11.5 }, .speed = .{ -1.0, -0.6 }, .width = 0.4, .spread = 0.6, .drops = 17010, .threads = 6 },
    .{ .at = .{ 0.29, 37.0, 11.3 }, .speed = .{ 0.0, -0.3 }, .width = 0.04, .spread = 0.03, .drops = 890, .threads = 1, .mist = 0 },
    .{ .at = .{ 0.98, 36.3, 11.5 }, .speed = .{ 0.0, -0.8 }, .width = 0.35, .spread = 0.4, .drops = 18630, .threads = 4 },
    .{ .at = .{ 1.57, 35.7, 11.5 }, .speed = .{ 0.2, -0.7 }, .width = 0.2, .spread = 0.45, .drops = 10530, .threads = 3 },
    .{ .at = .{ 2.45, 34.8, 10.9 }, .speed = .{ 0.05, -0.3 }, .width = 0.06, .spread = 0.05, .drops = 810, .threads = 1, .mist = 0 },
    .{ .at = .{ 3.97, 33.3, 11.4 }, .speed = .{ 0.4, -0.7 }, .width = 0.4, .spread = 0.4, .drops = 17010, .threads = 5 },
    .{ .at = .{ 5.87, 31.7, 10.0 }, .speed = .{ 0.6, -0.3 }, .width = 0.15, .spread = 0.3, .drops = 3650, .threads = 2 },
    .{ .at = .{ 8.70, 29.8, 11.4 }, .speed = .{ 1.4, -0.5 }, .width = 0.3, .spread = 0.5, .drops = 10530, .threads = 4 },
    .{ .at = .{ 10.06, 29.0, 10.5 }, .speed = .{ 0.2, -0.3 }, .width = 0.1, .spread = 0.1, .drops = 1010, .threads = 2, .mist = 0 },
    .{ .at = .{ 10.64, 28.6, 7.7 }, .speed = .{ 0.3, -0.4 }, .width = 0.4, .spread = 0.3, .drops = 6080, .threads = 5 },
};

/// What tools/pour.zig traced: the strands' paths against the rock, then the veils and the wet hollow.
const Traced = extern struct {
    paths: [strands.len]bagel.falling.Paths,
    sheets: [(water.len - @sizeOf([strands.len]bagel.falling.Paths)) / @sizeOf(Sheet)]Sheet,
};
const Sheet = extern struct { from: [3]f32, to: [3]f32, outward: [3]f32, width: f32, foam: f32 };
const water = @embedFile("water");
var traced: Traced = undefined;

/// `yaw` is the site's, as its camera's.
pub fn pour(app: *bagel.App, yaw: f32) !void {
    @memcpy(@as([*]u8, @ptrCast(&traced)), water);
    const c = @cos(yaw);
    const s = @sin(yaw);
    var falling: [strands.len]bagel.Strand = undefined;
    for (&falling, strands, &traced.paths) |*to, f, *paths| to.* = .{
        .paths = paths,
        .velocity = .{ f.speed[1] * c - f.speed[0] * s, f.speed[1] * s + f.speed[0] * c },
        .width = f.width,
        .spread = f.spread,
        .drops = f.drops,
        .threads = f.threads,
        .mist = f.mist,
    };
    var running: [traced.sheets.len]bagel.Sheet = undefined;
    for (&running, traced.sheets) |*to, f| to.* = .{ .from = f.from, .to = f.to, .outward = f.outward, .width = f.width, .foam = f.foam };
    try app.drawFalls(&falling, &running);
}
