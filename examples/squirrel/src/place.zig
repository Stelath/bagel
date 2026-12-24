//! Turning and placing what stands, lies and is held.

const bagel = @import("bagel");
const layout = @import("layout.zig");
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;

/// Where its file has it.
pub const still: bagel.Instance = .{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } };

/// Its y along `n`, then turned `turn` about it.
pub fn stand(p: V, n: V, turn: f32, scale: f32) bagel.Instance {
    const side = unit(cross(if (@abs(n[1]) < 0.9) V{ 0, 1, 0 } else V{ 1, 0, 0 }, n));
    const front = cross(side, n);
    const x = side * splat(@cos(turn)) + front * splat(@sin(turn));
    return frame(p, x, n, cross(x, n), scale);
}

/// The turn that brings the axes to `x`, `y` and `z`, as Shepperd's quaternion.
pub fn frame(p: V, x: V, y: V, z: V, scale: f32) bagel.Instance {
    const t = x[0] + y[1] + z[2];
    var q: [4]f32 = undefined;
    if (t > 0) {
        q = .{ y[2] - z[1], z[0] - x[2], x[1] - y[0], 1 + t };
    } else if (x[0] > y[1] and x[0] > z[2]) {
        q = .{ 1 + x[0] - y[1] - z[2], x[1] + y[0], z[0] + x[2], y[2] - z[1] };
    } else if (y[1] > z[2]) {
        q = .{ x[1] + y[0], 1 + y[1] - x[0] - z[2], y[2] + z[1], z[0] - x[2] };
    } else {
        q = .{ z[0] + x[2], y[2] + z[1], 1 + z[2] - x[0] - y[1], x[1] - y[0] };
    }
    const size = @sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    for (&q) |*v| v.* /= size;
    return .{ .position = p, .scale = scale, .rotation = q };
}
