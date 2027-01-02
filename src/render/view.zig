const std = @import("std");
const math = @import("math");
const lod = @import("lod.zig");
const shared = @import("shared.zig");

pub const View = struct {
    view_proj: math.Mat4,
    unjittered: math.Mat4,
    lod: lod.View,
    ray: [3]math.Vec3,

    pub fn init(size: [2]u32, eye: math.Vec3, target: math.Vec3, fov_y: f32, near: f32) View {
        return tilted(size, eye, target, .{ 0, 1, 0 }, fov_y, near);
    }

    pub fn tilted(size: [2]u32, eye: math.Vec3, target: math.Vec3, above: math.Vec3, fov_y: f32, near: f32) View {
        const aspect = @as(f32, @floatFromInt(size[0])) / @as(f32, @floatFromInt(size[1]));
        const view_proj = math.mul(math.perspective(fov_y, aspect, near), math.lookAt(eye, target, above));
        const forward = math.normalize(target - eye);
        const right = math.normalize(math.cross(forward, above));
        const up = math.cross(right, forward);
        const t = @tan(fov_y / 2);
        return .{
            .view_proj = view_proj,
            .unjittered = view_proj,
            .lod = .{
                .planes = math.frustumPlanes(view_proj),
                .eye = eye,
                .proj_px = @as(f32, @floatFromInt(size[1])) / (2 * t),
                .threshold_px = 1,
                .near = near,
            },
            .ray = .{ right * splat(t * aspect), up * splat(t), forward },
        };
    }

    pub const Row = shared.View;

    pub fn row(v: View, out: [2]u32) Row {
        var r = std.mem.zeroes(Row);
        r.view_proj = @bitCast(v.unjittered);
        r.eye = vec4(v.lod.eye);
        r.ray_x = vec4(v.ray[0]);
        r.ray_y = vec4(v.ray[1]);
        r.ray_z = vec4(v.ray[2]);
        r.size = .{ @floatFromInt(out[0]), @floatFromInt(out[1]) };
        r.proj_px = v.lod.proj_px;
        r.near = v.lod.near;
        return r;
    }

    pub fn through(v: View, by: f32) View {
        if (by == 0) return v;
        const t = math.length(v.ray[1]);
        const angle = std.math.atan(t);
        const wider = @sin(angle) / bent(by, angle, @cos(angle)) / t;
        var w = v;
        for ([_]*math.Mat4{ &w.view_proj, &w.unjittered }) |m| {
            for (m) |*column| {
                column[0] /= wider;
                column[1] /= wider;
            }
            m[0][2] = by;
        }
        for (w.ray[0..2]) |*r| r.* *= splat(wider);
        w.lod.proj_px /= wider;
        const edge = @cos(@max(1 - by, 0) * angle);
        w.lod.threshold_px *= edge * edge;
        w.lod.planes = everywhere;
        return w;
    }

    pub fn wide(v: View) f32 {
        return v.unjittered[0][2];
    }
};

pub const everywhere: [6]math.Vec4 = @splat(.{ 0, 0, 0, 1 });

pub fn bent(wide: f32, angle: f32, ahead: f32) f32 {
    if (angle < 1e-3) return ahead;
    const c = 1 - wide;
    const r = if (c > 1e-3) @tan(@min(c * angle, 1.5)) / c else if (c < -1e-3) @sin(@min(-c * angle, std.math.pi / 2.0)) / -c else angle;
    return @sin(angle) / r;
}

test "a wide lens" {
    const flat = View.init(.{ 1920, 1080 }, .{ 3, 2, 1 }, .{ 3, 2, 0 }, 1.9, 0.1);
    try std.testing.expectEqual(flat, flat.through(0));
    for ([_]f32{ 0.5, 1, 1.5 }) |by| {
        const v = flat.through(by);
        const up: math.Vec3 = .{ 0, @sin(0.95), -@cos(0.95) };
        const p = math.mulVec(v.view_proj, math.Vec4{ 3 + 5 * up[0], 2 + 5 * up[1], 1 + 5 * up[2], 1 });
        try std.testing.expectApproxEqAbs(@as(f32, 1), p[1] / (5 * bent(by, 0.95, up[2] * -1)), 1e-4);
        try std.testing.expectEqual(by, v.wide());
        try std.testing.expectEqual(by < 1, v.lod.threshold_px < flat.lod.threshold_px);
        try std.testing.expectApproxEqAbs(@as(f32, 1), bent(by, 0.01, @cos(0.01)), 2e-4);
    }
}

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}
