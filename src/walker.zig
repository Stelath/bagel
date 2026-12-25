//! Someone on foot, by keyboard and mouse: W A S D walk, shift hurries, and the pointer looks about while the right button is
//! held. Where a step may lead and how high the eye is, the game says.

const std = @import("std");
const math = @import("math/math.zig");
const Input = @import("platform/input.zig").Input;
const Key = @import("platform/input.zig").Key;

pub const Walker = struct {
    /// Radians, from +x towards +z, and up from level.
    yaw: f32 = 0,
    pitch: f32 = 0,
    /// Metres a second.
    walks: f32 = 1.3,
    hurries: f32 = 4,

    /// Turns the head as `in` asks, and returns the level step of `dt` seconds.
    pub fn step(self: *Walker, in: *const Input, dt: f32) math.Vec3 {
        if (in.buttonHeld(.right)) {
            self.yaw += in.mouse_delta[0] * 0.003;
            self.pitch = std.math.clamp(self.pitch - in.mouse_delta[1] * 0.003, -1.5, 1.5);
        }
        const ahead: math.Vec3 = .{ @cos(self.yaw), 0, @sin(self.yaw) };
        const right: math.Vec3 = .{ -@sin(self.yaw), 0, @cos(self.yaw) };
        var way: math.Vec3 = @splat(0);
        if (in.held(.w)) way += ahead;
        if (in.held(.s)) way -= ahead;
        if (in.held(.d)) way += right;
        if (in.held(.a)) way -= right;
        // Two keys that cancel leave less than rounding.
        if (math.length(way) < 0.5) return @splat(0);
        return math.normalize(way) * @as(math.Vec3, @splat((if (in.held(.left_shift)) self.hurries else self.walks) * @min(dt, 0.1)));
    }

    /// Which way it looks, 1 long.
    pub fn look(self: Walker) math.Vec3 {
        return .{ @cos(self.pitch) * @cos(self.yaw), @sin(self.pitch), @cos(self.pitch) * @sin(self.yaw) };
    }
};

test "a walker goes where it faces, no faster aslant, and stands still on keys that cancel" {
    var in: Input = .{};
    var w: Walker = .{ .yaw = std.math.pi / 2.0 };
    in.setKey(@backingInt(Key.w), true);
    const ahead = w.step(&in, 0.05);
    try std.testing.expectApproxEqAbs(0, ahead[0], 1e-6);
    try std.testing.expectApproxEqAbs(1.3 * 0.05, ahead[2], 1e-6);
    in.setKey(@backingInt(Key.d), true);
    try std.testing.expectApproxEqAbs(1.3 * 0.05, math.length(w.step(&in, 0.05)), 1e-6);
    in.setKey(@backingInt(Key.s), true);
    in.setKey(@backingInt(Key.a), true);
    try std.testing.expectEqual(math.Vec3{ 0, 0, 0 }, w.step(&in, 0.05));
    in.setButton(.right, true);
    in.moveMouse(0, -10000);
    _ = w.step(&in, 0.05);
    try std.testing.expectEqual(1.5, w.pitch);
    try std.testing.expectApproxEqAbs(1, math.length(w.look()), 1e-6);
}
