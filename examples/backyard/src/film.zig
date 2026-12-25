//! The film's own camera, frame by frame, as tools/import.py wrote it from the scene's files; none without the assets.
const std = @import("std");

pub const rate = 30;

pub const Moment = extern struct {
    eye: [3]f32,
    /// Units: ahead, and up in the picture.
    ahead: [3]f32,
    up: [3]f32,
    /// Radians, of the picture's height.
    fov: f32,
    /// Metres to what is sharp, and across the pupil.
    focus: f32,
    pupil: f32,
    /// Stops the film opened by.
    stops: f32,
    /// Radians the door has swung in, and its lever is pressed down.
    door: f32,
    lever: f32,
};

const bytes align(4) = @embedFile("film").*;
pub const moments: []const Moment = std.mem.bytesAsSlice(Moment, bytes[0 .. bytes.len / @sizeOf(Moment) * @sizeOf(Moment)]);

pub fn seconds() f32 {
    return @as(f32, @floatFromInt(moments.len)) / rate;
}

/// Between the frames on either side of `time`.
pub fn at(time: f32) Moment {
    if (moments.len == 0) return std.mem.zeroes(Moment);
    const t = std.math.clamp(time * rate, 0, @as(f32, @floatFromInt(moments.len - 1)));
    const i: usize = @intFromFloat(t);
    return blend(moments[i], moments[@min(i + 1, moments.len - 1)], t - @floor(t));
}

fn blend(a: Moment, b: Moment, t: f32) Moment {
    var m: Moment = undefined;
    inline for (@typeInfo(Moment).@"struct".field_names) |name| {
        const v = @field(a, name);
        if (@TypeOf(v) == f32) @field(m, name) = std.math.lerp(v, @field(b, name), t) else for (&@field(m, name), v, @field(b, name)) |*x, p, q| x.* = std.math.lerp(p, q, t);
    }
    return m;
}

test "a moment between two frames is between them" {
    const a = std.mem.zeroes(Moment);
    var b = a;
    b.eye = .{ 1, 2, 3 };
    b.door = 1;
    const m = blend(a, b, 0.25);
    try std.testing.expectEqual([3]f32{ 0.25, 0.5, 0.75 }, m.eye);
    try std.testing.expectEqual(0.25, m.door);
}

test "a game without the film still builds" {
    try std.testing.expectEqual(0, at(1).fov);
}
