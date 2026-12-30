//! Vectors, quaternions, 4x4 matrices and frustum planes. Right-handed, Y up, metres.
//!
//! Matrices are column-major: `Mat4[c]` is column c, and a point transforms as `M * p`. Uploaded
//! as 16 floats in that order, Slang's `mul(m, p)` on a `float4x4` computes the same `M * p`
//! (settled by the self-test's image check, which fails if the order is wrong).

const std = @import("std");

pub const Vec3 = @Vector(3, f32);
pub const Vec4 = @Vector(4, f32);
/// xyz, then w. Unit length when used as a rotation.
pub const Quat = @Vector(4, f32);
pub const Mat4 = [4]Vec4;

pub fn dot(a: Vec3, b: Vec3) f32 {
    return @reduce(.Add, a * b);
}

pub fn cross(a: Vec3, b: Vec3) Vec3 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

pub fn length(a: Vec3) f32 {
    return @sqrt(dot(a, a));
}

pub fn normalize(a: Vec3) Vec3 {
    return a / @as(Vec3, @splat(length(a)));
}

pub fn xyz(v: Vec4) Vec3 {
    return .{ v[0], v[1], v[2] };
}

/// The turn that turns by `b` and then by `a`.
pub fn product(a: Quat, b: Quat) Quat {
    const v = xyz(a) * @as(Vec3, @splat(b[3])) + xyz(b) * @as(Vec3, @splat(a[3])) + cross(xyz(a), xyz(b));
    return .{ v[0], v[1], v[2], a[3] * b[3] - dot(xyz(a), xyz(b)) };
}

/// Rotates `v` by the unit quaternion `q`; the same formula as `rotate` in shaders/shared.slang.
pub fn rotate(q: Quat, v: Vec3) Vec3 {
    const u = xyz(q);
    return v + @as(Vec3, @splat(2)) * cross(u, cross(u, v) + @as(Vec3, @splat(q[3])) * v);
}

/// Rotation of `angle` radians about the unit vector `axis`.
pub fn axisAngle(axis: Vec3, angle: f32) Quat {
    const s = @sin(angle / 2);
    return .{ axis[0] * s, axis[1] * s, axis[2] * s, @cos(angle / 2) };
}

pub fn mulVec(m: Mat4, v: Vec4) Vec4 {
    return m[0] * @as(Vec4, @splat(v[0])) + m[1] * @as(Vec4, @splat(v[1])) + m[2] * @as(Vec4, @splat(v[2])) + m[3] * @as(Vec4, @splat(v[3]));
}

pub fn mul(a: Mat4, b: Mat4) Mat4 {
    return .{ mulVec(a, b[0]), mulVec(a, b[1]), mulVec(a, b[2]), mulVec(a, b[3]) };
}

pub fn row(m: Mat4, comptime i: usize) Vec4 {
    return .{ m[0][i], m[1][i], m[2][i], m[3][i] };
}

/// View matrix for a camera at `eye` looking at `target`; the camera looks down its -Z.
pub fn lookAt(eye: Vec3, target: Vec3, up: Vec3) Mat4 {
    const f = normalize(target - eye);
    const s = normalize(cross(f, up));
    const u = cross(s, f);
    return .{
        .{ s[0], u[0], -f[0], 0 },
        .{ s[1], u[1], -f[1], 0 },
        .{ s[2], u[2], -f[2], 0 },
        .{ -dot(s, eye), -dot(u, eye), dot(f, eye), 1 },
    };
}

/// Infinite reversed-Z perspective: depth 1 at `near`, falling to 0 at infinity. `fov_y` in radians.
pub fn perspective(fov_y: f32, aspect: f32, near: f32) Mat4 {
    const f = 1 / @tan(fov_y / 2);
    return .{
        .{ f / aspect, 0, 0, 0 },
        .{ 0, f, 0, 0 },
        .{ 0, 0, 0, -1 },
        .{ 0, 0, near, 0 },
    };
}

/// The six planes of the clip volume -w <= x, y <= w, 0 <= z <= w of `view_proj`, in world space:
/// left, right, bottom, top, near, far. A point p is inside a plane when dot(xyz, p) + w >= 0.
/// Normals are unit length, except the far plane of an infinite projection, which is (0, 0, 0, w > 0) and keeps everything.
pub fn frustumPlanes(view_proj: Mat4) [6]Vec4 {
    const r0 = row(view_proj, 0);
    const r1 = row(view_proj, 1);
    const r2 = row(view_proj, 2);
    const r3 = row(view_proj, 3);
    var planes: [6]Vec4 = .{ r3 + r0, r3 - r0, r3 + r1, r3 - r1, r3 - r2, r2 };
    for (&planes) |*p| {
        const len = length(xyz(p.*));
        if (len > 0) p.* /= @as(Vec4, @splat(len));
    }
    return planes;
}

pub fn hash(x: u32, y: u32, salt: u32) f32 {
    var h = x *% 0x8da6b343 ^ y *% 0xd8163841 ^ salt *% 0xcb1ab31f;
    h ^= h >> 16;
    h *%= 0x7feb352d;
    h ^= h >> 15;
    h *%= 0x846ca68b;
    h ^= h >> 16;
    return @as(f32, @floatFromInt(h >> 8)) / 16777216;
}

const expectApprox = std.testing.expectApproxEqAbs;

test "rotate by a quarter turn about Y" {
    const q = axisAngle(.{ 0, 1, 0 }, std.math.pi / 2.0);
    const v = rotate(q, .{ 1, 0, 0 });
    try expectApprox(@as(f32, 0), v[0], 1e-6);
    try expectApprox(@as(f32, 0), v[1], 1e-6);
    try expectApprox(@as(f32, -1), v[2], 1e-6);
}

test "lookAt puts the target on -Z" {
    const v = lookAt(.{ 3, 4, 5 }, .{ 3, 4, -5 }, .{ 0, 1, 0 });
    const p = mulVec(v, .{ 3, 4, -5, 1 });
    try expectApprox(@as(f32, 0), p[0], 1e-6);
    try expectApprox(@as(f32, 0), p[1], 1e-6);
    try expectApprox(@as(f32, -10), p[2], 1e-5);
}

test "reversed-Z perspective maps near to 1 and far towards 0" {
    const p = perspective(std.math.pi / 3.0, 16.0 / 9.0, 0.1);
    const near = mulVec(p, .{ 0, 0, -0.1, 1 });
    try expectApprox(@as(f32, 1), near[2] / near[3], 1e-6);
    const far = mulVec(p, .{ 0, 0, -1e6, 1 });
    try expectApprox(@as(f32, 0), far[2] / far[3], 1e-6);
    try std.testing.expect(far[2] / far[3] > 0);
}

test "mul composes left to right as M * p" {
    const a = lookAt(.{ 1, 2, 3 }, .{ 0, 0, 0 }, .{ 0, 1, 0 });
    const b = perspective(1, 1, 0.5);
    const p: Vec4 = .{ 0.3, -0.2, 0.7, 1 };
    const one = mulVec(mul(b, a), p);
    const two = mulVec(b, mulVec(a, p));
    inline for (0..4) |i| try expectApprox(two[i], one[i], 1e-5);
}

test "frustum planes" {
    const vp = mul(perspective(std.math.pi / 2.0, 1, 0.1), lookAt(.{ 0, 0, 0 }, .{ 0, 0, -1 }, .{ 0, 1, 0 }));
    const planes = frustumPlanes(vp);
    const inside = [_]Vec3{ .{ 0, 0, -1 }, .{ 0, 0, -1e5 }, .{ 0.9, -0.9, -1 } };
    const outside = [_]Vec3{ .{ 0, 0, 1 }, .{ 0, 0, -0.05 }, .{ 1.1, 0, -1 }, .{ 0, -1.1, -1 } };
    for (inside) |p| for (planes) |pl| try std.testing.expect(dot(xyz(pl), p) + pl[3] >= 0);
    for (outside) |p| {
        var out = false;
        for (planes) |pl| out = out or dot(xyz(pl), p) + pl[3] < 0;
        try std.testing.expect(out);
    }
    // 90 degree field of view: the right plane's distance from (2, 0, -1) is (2 - 1) / sqrt(2).
    try expectApprox(@as(f32, -1.0 / @sqrt(2.0)), dot(xyz(planes[1]), .{ 2, 0, -1 }) + planes[1][3], 1e-6);
}
