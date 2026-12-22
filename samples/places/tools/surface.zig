//! A smooth ground through points measured off a photo: a thin-plate spline, height as a function of the plane.

const std = @import("std");

/// Metres right of the camera, ahead of it, and up.
pub const Point = [3]f32;

pub fn Surface(comptime n: usize) type {
    return struct {
        points: [n]Point,
        weights: [n + 3]f64,

        const Self = @This();

        pub fn init(points: [n]Point) Self {
            const m = n + 3;
            var a: [m][m + 1]f64 = @splat(@splat(0));
            for (points, 0..) |p, i| {
                for (points, 0..) |q, j| a[i][j] = kernel(p[0] - q[0], p[1] - q[1]);
                const row = [3]f64{ 1, p[0], p[1] };
                for (row, 0..) |v, k| {
                    a[i][n + k] = v;
                    a[n + k][i] = v;
                }
                a[i][m] = p[2];
            }
            // Gauss-Jordan with partial pivoting.
            for (0..m) |c| {
                var best = c;
                for (c + 1..m) |r| if (@abs(a[r][c]) > @abs(a[best][c])) {
                    best = r;
                };
                std.mem.swap([m + 1]f64, &a[c], &a[best]);
                std.debug.assert(@abs(a[c][c]) > 1e-9); // two points in one place, or all on a line
                for (0..m) |r| if (r != c) {
                    const f = a[r][c] / a[c][c];
                    for (c..m + 1) |k| a[r][k] -= f * a[c][k];
                };
            }
            var s: Self = .{ .points = points, .weights = undefined };
            for (&s.weights, 0..) |*w, i| w.* = a[i][m] / a[i][i];
            return s;
        }

        pub fn at(s: *const Self, right: f32, ahead: f32) f32 {
            var h = s.weights[n] + s.weights[n + 1] * right + s.weights[n + 2] * ahead;
            for (s.points, s.weights[0..n]) |p, w| h += w * kernel(right - p[0], ahead - p[1]);
            return @floatCast(h);
        }

        fn kernel(x: f32, y: f32) f64 {
            const r2: f64 = x * x + y * y;
            return if (r2 == 0) 0 else r2 * @log(r2);
        }
    };
}

test "the surface goes through its points" {
    const points = [_]Point{ .{ 0, 0, 1 }, .{ 10, 0, 2 }, .{ 0, 12, -3 }, .{ 9, 11, 4 }, .{ 4, 5, 0 } };
    const s: Surface(points.len) = .init(points);
    for (points) |p| try std.testing.expectApproxEqAbs(p[2], s.at(p[0], p[1]), 1e-3);
}
