//! What the three places share: the frame of a photo's camera, laid on the world, and shapes in that frame.
//! Positions in a frame are metres right of the camera and ahead of it; heights are the world's.

const std = @import("std");
const noise = @import("noise");

pub const Frame = struct {
    x: f32,
    z: f32,
    /// As the camera's: 0 looks east (+x), turning towards south (+z).
    yaw: f32,

    pub fn local(f: Frame, x: f32, z: f32) [2]f32 {
        const c = @cos(f.yaw);
        const s = @sin(f.yaw);
        const dx = x - f.x;
        const dz = z - f.z;
        return .{ dz * c - dx * s, dx * c + dz * s };
    }

    pub fn world(f: Frame, right: f32, ahead: f32) [2]f32 {
        const c = @cos(f.yaw);
        const s = @sin(f.yaw);
        return .{ f.x + ahead * c - right * s, f.z + ahead * s + right * c };
    }
};

/// Metres from `p` to the nearest part of `line`.
pub fn distance(line: []const [2]f32, p: [2]f32) f32 {
    var best = std.math.inf(f32);
    for (line[0 .. line.len - 1], line[1..]) |a, b| {
        const d = [2]f32{ b[0] - a[0], b[1] - a[1] };
        const e = [2]f32{ p[0] - a[0], p[1] - a[1] };
        const t = std.math.clamp((e[0] * d[0] + e[1] * d[1]) / (d[0] * d[0] + d[1] * d[1]), 0, 1);
        best = @min(best, std.math.hypot(e[0] - t * d[0], e[1] - t * d[1]));
    }
    return best;
}

pub fn inside(polygon: []const [2]f32, p: [2]f32) bool {
    var in = false;
    var b = polygon[polygon.len - 1];
    for (polygon) |a| {
        if ((a[1] > p[1]) != (b[1] > p[1]) and p[0] < (b[0] - a[0]) * (p[1] - a[1]) / (b[1] - a[1]) + a[0]) in = !in;
        b = a;
    }
    return in;
}

/// 1 inside the box `lo`..`hi`, falling to 0 over `band` metres around it.
pub fn box(p: [2]f32, lo: [2]f32, hi: [2]f32, band: f32) f32 {
    const dx = @max(lo[0] - p[0], p[0] - hi[0], 0);
    const dz = @max(lo[1] - p[1], p[1] - hi[1], 0);
    return 1 - noise.smoothstep(0, band, std.math.hypot(dx, dz));
}

test "a frame there and back, and which side is right" {
    const f: Frame = .{ .x = 3, .z = -7, .yaw = 0.8 };
    const w = f.world(5, 11);
    const l = f.local(w[0], w[1]);
    try std.testing.expectApproxEqAbs(@as(f32, 5), l[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 11), l[1], 1e-4);
    // Looking east, south is on the right.
    const east: Frame = .{ .x = 0, .z = 0, .yaw = 0 };
    try std.testing.expect(east.world(1, 0)[1] > 0.99);
}

test inside {
    const square = [_][2]f32{ .{ 0, 0 }, .{ 2, 0 }, .{ 2, 2 }, .{ 0, 2 } };
    try std.testing.expect(inside(&square, .{ 1, 1 }) and !inside(&square, .{ 3, 1 }));
}
