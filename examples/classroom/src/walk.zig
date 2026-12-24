//! A fixed walk through the room, for tests and to look at: at its start as the path-traced picture sees it, up between
//! the desks, close along things, and out at the door, which opens on the way.
const std = @import("std");

pub const seconds = 40;

const Step = struct { t: f32, eye: [3]f32, yaw: f32, pitch: f32, fov: f32 = 60 };
/// The picture's, whose 60 degrees go across.
const picture: Step = .{ .t = 0, .eye = .{ -1.6905, 1.2716, 5.8865 }, .yaw = -81.293, .pitch = 1.622, .fov = 36 };

const steps = [_]Step{
    picture,
    .{ .t = 1, .eye = picture.eye, .yaw = picture.yaw, .pitch = picture.pitch, .fov = picture.fov },
    // Along the windows to the front, and a look back over the desks.
    .{ .t = 4, .eye = .{ -3.5, 1.5, 4 }, .yaw = -80, .pitch = -4 },
    .{ .t = 9, .eye = .{ -3.5, 1.5, -2.5 }, .yaw = -70, .pitch = -8 },
    .{ .t = 11, .eye = .{ -2, 1.5, -3.9 }, .yaw = 60, .pitch = -14 },
    .{ .t = 14, .eye = .{ 0.5, 1.5, -3.9 }, .yaw = 110, .pitch = -10 },
    // Low past the desks on the other side.
    .{ .t = 17, .eye = .{ 2.9, 1.1, -2.5 }, .yaw = 130, .pitch = -16 },
    .{ .t = 21, .eye = .{ 2.9, 1.1, 2.5 }, .yaw = 160, .pitch = -14 },
    .{ .t = 23, .eye = .{ 2.9, 1.5, 2 }, .yaw = 270, .pitch = 0 },
    // Out at the door and along the hall, and a look back in.
    .{ .t = 28, .eye = .{ 3, 1.5, -4 }, .yaw = 300, .pitch = -4 },
    .{ .t = 30, .eye = .{ 2.6, 1.5, -4.85 }, .yaw = 360, .pitch = -2 },
    .{ .t = 33, .eye = .{ 5.5, 1.5, -4.85 }, .yaw = 390, .pitch = 0 },
    .{ .t = 36, .eye = .{ 5.9, 1.5, -2.5 }, .yaw = 450, .pitch = 0 },
    .{ .t = 39, .eye = .{ 5.6, 1.5, -4.7 }, .yaw = 540, .pitch = -4 },
    .{ .t = 40, .eye = .{ 5.6, 1.5, -4.7 }, .yaw = 540, .pitch = -4 },
};

/// Angles in radians, `yaw` from +x towards +z.
pub fn at(time: f32) Step {
    var i: usize = 0;
    while (i + 2 < steps.len and time > steps[i + 1].t) i += 1;
    const a = steps[i];
    const b = steps[i + 1];
    const x = std.math.clamp((time - a.t) / (b.t - a.t), 0, 1);
    const f = x * x * (3 - 2 * x);
    var s: Step = undefined;
    inline for (@typeInfo(Step).@"struct".field_names) |name| {
        const v = @field(a, name);
        if (@TypeOf(v) == f32) @field(s, name) = std.math.lerp(v, @field(b, name), f) else for (&@field(s, name), v, @field(b, name)) |*to, p, q| to.* = std.math.lerp(p, q, f);
    }
    inline for (.{ "yaw", "pitch", "fov" }) |name| @field(s, name) *= std.math.rad_per_deg;
    return s;
}

/// The share the door is open.
pub fn door(time: f32) f32 {
    return std.math.clamp((time - 28.5) / 1.5, 0, 1);
}

test "the walk starts at the picture and never leaves the hour" {
    try std.testing.expectEqual(picture.eye, at(0).eye);
    try std.testing.expectEqual(steps[steps.len - 1].eye, at(seconds + 5).eye);
}
