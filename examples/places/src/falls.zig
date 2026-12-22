//! The water of the falls, after a photo: each strand on the cliff's lip (tools/sites/falls.zig). Places and speeds are in
//! the site's frame, metres right of its camera and ahead, heights over the ground the camera stands on.
const bagel = @import("bagel");

const Strand = struct { at: [3]f32, speed: [2]f32, width: f32, spread: f32, drops: u32, threads: u32, mist: f32 = 0.05 };
pub const strands = [_]Strand{
    .{ .at = .{ -19.3, 70.5, 8 }, .speed = .{ 0.1, -0.1 }, .width = 0.5, .spread = 0.3, .drops = 12400, .threads = 4, .mist = 0 },
    .{ .at = .{ -10.46, 53.9, 13.1 }, .speed = .{ -0.3, -0.25 }, .width = 0.4, .spread = 0.3, .drops = 10900, .threads = 3 },
    .{ .at = .{ -9.3, 51.6, 13.1 }, .speed = .{ -0.1, -0.1 }, .width = 0.05, .spread = 0.05, .drops = 1700, .threads = 1, .mist = 0 },
    .{ .at = .{ -8.68, 50.4, 13.1 }, .speed = .{ -0.1, -0.2 }, .width = 0.4, .spread = 0.08, .drops = 3700, .threads = 3, .mist = 0 },
    .{ .at = .{ -7, 47.7, 13.1 }, .speed = .{ -0.3, -0.35 }, .width = 0.8, .spread = 0.45, .drops = 22600, .threads = 5 },
    .{ .at = .{ -5.81, 45.6, 13.1 }, .speed = .{ -0.5, -0.4 }, .width = 1.1, .spread = 0.75, .drops = 44000, .threads = 9 },
    .{ .at = .{ -4.6, 43.6, 12.4 }, .speed = .{ -0.3, -0.35 }, .width = 0.5, .spread = 0.3, .drops = 23800, .threads = 3 },
    .{ .at = .{ -3.95, 42.4, 13.1 }, .speed = .{ -0.3, -0.3 }, .width = 0.2, .spread = 0.5, .drops = 7100, .threads = 2, .mist = 0 },
    .{ .at = .{ -3.05, 41, 12.8 }, .speed = .{ 0.05, -0.3 }, .width = 0.5, .spread = 0.25, .drops = 30900, .threads = 4 },
    .{ .at = .{ -2.35, 40.1, 13.1 }, .speed = .{ 0.1, -0.15 }, .width = 0.1, .spread = 0.12, .drops = 2400, .threads = 2, .mist = 0 },
    .{ .at = .{ 0.05, 37.8, 13.1 }, .speed = .{ -0.4, -0.35 }, .width = 0.9, .spread = 0.65, .drops = 36900, .threads = 8 },
    .{ .at = .{ 0.4, 37.3, 13.1 }, .speed = .{ 0, -0.2 }, .width = 0.04, .spread = 0.03, .drops = 1700, .threads = 1, .mist = 0 },
    .{ .at = .{ 1.05, 36.7, 13.1 }, .speed = .{ 0, -0.4 }, .width = 0.45, .spread = 0.4, .drops = 33300, .threads = 5 },
    .{ .at = .{ 1.75, 36, 13.1 }, .speed = .{ 0.1, -0.35 }, .width = 0.2, .spread = 0.4, .drops = 16700, .threads = 2 },
    .{ .at = .{ 2.55, 35.2, 13.1 }, .speed = .{ 0.03, -0.2 }, .width = 0.05, .spread = 0.05, .drops = 1400, .threads = 1, .mist = 0 },
    .{ .at = .{ 4, 33.8, 13.1 }, .speed = .{ 0.15, -0.4 }, .width = 0.4, .spread = 0.4, .drops = 30900, .threads = 5 },
    .{ .at = .{ 5.95, 32.2, 13.1 }, .speed = .{ 0.2, -0.2 }, .width = 0.08, .spread = 0.2, .drops = 4200, .threads = 2, .mist = 0 },
    .{ .at = .{ 8.75, 30.4, 13.1 }, .speed = .{ 0.5, -0.3 }, .width = 0.3, .spread = 0.45, .drops = 16700, .threads = 3 },
    .{ .at = .{ 10.06, 29.6, 13.1 }, .speed = .{ 0.1, -0.2 }, .width = 0.06, .spread = 0.08, .drops = 1700, .threads = 1, .mist = 0 },
    .{ .at = .{ 10.64, 29.2, 7.7 }, .speed = .{ 0.2, -0.3 }, .width = 0.5, .spread = 0.3, .drops = 11900, .threads = 5, .mist = 0 },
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
