//! The wind in the trees, bushes and grass: what the wind variants of the shaders read (`shared.Wind`), from the
//! environment's weather and clock. The displacement itself is shaders/shared.slang's `windAt` and `windOffset`.
const std = @import("std");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const Environment = @import("environment.zig").Environment;

/// How much a material moves in the wind, 1 for the sample's trees: its bend with the whole, its branches' bob, its
/// leaves' flutter. All 0, the default, for one that does not move.
pub const Response = struct {
    bend: f32 = 0,
    branch: f32 = 0,
    flutter: f32 = 0,

    pub const still: Response = .{};
    /// Trunks and branches: they bend and bob but do not flutter.
    pub const wood: Response = .{ .bend = 1, .branch = 1 };
    pub const foliage: Response = .{ .bend = 1, .branch = 1, .flutter = 1 };

    pub fn vector(r: Response) [4]f32 {
        return .{ r.bend, r.branch, r.flutter, 0 };
    }
};

/// Metres per second the bend's strength is 1 at.
const unit_speed = 10;
/// The sway's, the branches' and the leaves' cycles a second.
const sway_hz = 0.25;
const branch_hz = 0.9;
const flutter_hz = 3.1;
/// shaders/shared.slang's GUST_CELL times GUST_PERIOD: the gust field's tile, which its scroll wraps by.
const gust_tile = 40 * 64;
/// The share of the fade distance over which the wind dies away.
const fade_band = 0.25;
/// Pixels a unit's focal length spans at 1080 pixels tall and 60 degrees, the fade distance's reference.
const reference_px = 935.3;

/// The wind of `e` for a view from `eye` whose focal length spans `proj_px` pixels, fading to nothing by `fade`
/// metres at 1080 pixels tall (further on taller views, as detail is); all zero, no wind, when it is still.
pub fn of(e: Environment, eye: math.Vec3, proj_px: f32, fade: f32) shared.Wind {
    const w = e.weather;
    if (!(w.wind_speed > 0) or !(fade > 0)) return .{};
    const t = e.seconds;
    const end = fade * proj_px / reference_px;
    const scroll = e.cloudOffset(gust_tile);
    return .{
        .field = .{ @cos(w.wind_direction), w.wind_speed / unit_speed, @sin(w.wind_direction), 1 / (end * fade_band) },
        .wave = cycle(t, sway_hz) ++ cycle(t, branch_hz),
        .flutter = cycle(t, flutter_hz) ++ scroll,
        .eye = .{ eye[0], eye[1], eye[2], end },
    };
}

/// Whether `w` moves anything, and so whether the wind variants draw.
pub fn on(w: shared.Wind) bool {
    return w.field[1] > 0;
}

/// sin and cos of a cycle of `hz` at `t` seconds, its phase wrapped in 64 bits.
fn cycle(t: f64, hz: f64) [2]f32 {
    const phase: f32 = @floatCast(@mod(t * hz, 1) * std.math.tau);
    return .{ @sin(phase), @cos(phase) };
}

/// `shared.BakedMesh.wind` of a mesh whose materials respond as `responses`: the bend's middle and half its range,
/// the most branch and flutter.
pub fn meshWind(responses: []const Response) [4]f32 {
    if (responses.len == 0) return @splat(0);
    var lo: f32 = std.math.inf(f32);
    var hi: f32 = 0;
    var branch: f32 = 0;
    var flutter: f32 = 0;
    for (responses) |r| {
        lo = @min(lo, r.bend);
        hi = @max(hi, r.bend);
        branch = @max(branch, r.branch);
        flutter = @max(flutter, r.flutter);
    }
    return .{ (lo + hi) / 2, (hi - lo) / 2, branch, flutter };
}

test "still air is no wind, and phases stay exact far into a run" {
    try std.testing.expect(!on(of(.{}, @splat(0), reference_px, 100)));
    var e: Environment = .{ .weather = .{ .wind_speed = 10 } };
    e.seconds = 1e9 + 1;
    const w = of(e, @splat(0), reference_px, 100);
    try std.testing.expect(on(w));
    // A billion seconds is a whole number of every cycle, so one second on is one second in.
    try std.testing.expectApproxEqAbs(@sin(@as(f32, std.math.tau * flutter_hz) - 3 * std.math.tau), w.flutter[0], 1e-4);
    try std.testing.expectEqual(@as(f32, 1), w.field[1]);
    try std.testing.expectEqualSlices(f32, &.{ 0.5, 0.5, 1, 0 }, &meshWind(&.{ .wood, .{ .branch = 1 } }));
}
