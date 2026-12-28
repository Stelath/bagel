const person = @import("person");

/// The surfer's left arm, held out: he lies on the air behind it, so that nothing but the arm comes before the lens however it is turned about
/// the shoulder.
pub const look: person.Look = blk: {
    var him = @import("surfer.zig").look;
    him.skin.wet = 0.7;
    him.hair.arms = 1;
    him.pose = .{
        .lean = 88,
        .bend = 4,
        .eyes = .{ 0, 1.20, 0.10 },
        .hands = .{
            .{ .at = .{ 0.24, 1.14, 0.46 }, .along = .{ 0.95, -0.1, 0.1 }, .elbow = .{ 0.8, 0.9, 0.2 }, .open = .{ .ahead = .{ 0, -0.1, 1 }, .bend = 0.3, .apart = 1 } },
            .{ .at = .{ -0.30, 0.95, -0.60 }, .along = .{ 0, -1, 0 }, .elbow = .{ -0.7, 1, -0.4 }, .open = .{ .ahead = .{ 0, 0, -1 } } },
        },
        .feet = .{
            .{ .at = .{ 0.12, 1.15, -1.42 }, .knee = .{ 0.12, 0.2, -1 }, .toes = .{ 0, -1, -0.3 } },
            .{ .at = .{ -0.12, 1.15, -1.42 }, .knee = .{ -0.12, 0.2, -1 }, .toes = .{ 0, -1, -0.3 } },
        },
    };
    break :blk him;
};
