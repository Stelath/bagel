const std = @import("std");
const math = @import("../math/math.zig");
const Instance = @import("shared.zig").Instance;

pub fn visible(planes: [6]math.Vec4, bounds: math.Vec4, instance: Instance) bool {
    const scale: math.Vec3 = @splat(instance.scale);
    const centre = @as(math.Vec3, instance.position) + math.rotate(instance.rotation, math.xyz(bounds)) * scale;
    const radius = bounds[3] * instance.scale;
    for (planes) |p| {
        if (math.dot(math.xyz(p), centre) + p[3] < -radius) return false;
    }
    return true;
}

pub fn countVisible(planes: [6]math.Vec4, bounds: math.Vec4, instances: []const Instance) u32 {
    var n: u32 = 0;
    for (instances) |instance| n += @intFromBool(visible(planes, bounds, instance));
    return n;
}

test "spheres against a frustum" {
    const vp = math.mul(math.perspective(std.math.pi / 2.0, 1, 0.1), math.lookAt(.{ 0, 0, 0 }, .{ 0, 0, -1 }, .{ 0, 1, 0 }));
    const planes = math.frustumPlanes(vp);
    const unit: math.Vec4 = .{ 0, 0, 0, 1 };
    const turn = math.axisAngle(.{ 0, 1, 0 }, std.math.pi);
    const none: [4]f32 = .{ 0, 0, 0, 1 };
    const cases = [_]struct { Instance, bool }{
        .{ .{ .position = .{ 0, 0, -10 }, .scale = 1, .rotation = none }, true },
        .{ .{ .position = .{ 0, 0, 10 }, .scale = 1, .rotation = none }, false },
        .{ .{ .position = .{ 0, 0, 0.5 }, .scale = 1, .rotation = none }, true },
        .{ .{ .position = .{ 11.5, 0, -10 }, .scale = 1, .rotation = none }, false },
        .{ .{ .position = .{ 11.5, 0, -10 }, .scale = 2, .rotation = none }, true },
        .{ .{ .position = .{ 0, -1e5, -1e5 + 1 }, .scale = 1, .rotation = none }, true },
    };
    for (cases) |c| try std.testing.expectEqual(c[1], visible(planes, unit, c[0]));
    const offset: math.Vec4 = .{ 0, 0, 5, 1 };
    try std.testing.expect(!visible(planes, offset, .{ .position = .{ 0, 0, -1 }, .scale = 1, .rotation = none }));
    try std.testing.expect(visible(planes, offset, .{ .position = .{ 0, 0, -1 }, .scale = 1, .rotation = turn }));
    try std.testing.expectEqual(@as(u32, 4), countVisible(planes, unit, &[_]Instance{ cases[0][0], cases[1][0], cases[2][0], cases[3][0], cases[4][0], cases[5][0] }));
}
