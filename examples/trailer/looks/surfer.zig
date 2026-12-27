const person = @import("person");

/// Low on a surfboard, as he sees himself: feet and shins are all the picture has of this one. His arm is `surfer_arm`, which moves by itself.
/// Metres from the board under him, x to his left, z ahead.
pub const look: person.Look = .{
    .seed = 41,
    .sex = 1,
    .ancestry = .{ .white = 1, .middle_eastern = 0.6 },
    .age = 31,
    .tall = 1.80,
    .heavy = -0.4,
    .skin = .{ .melanin = 1.5, .blush = 0.8, .uneven = 0.6, .wet = 0.6 },
    .hair = .{ .melanin = 1.9 },
    .shows = .body,
    .pose = .{
        .lean = 62,
        .bend = 20,
        .eyes = .{ 0, 0.80, -0.12 },
        .hands = .{
            .{ .at = .{ 0.40, 0.45, -0.55 }, .along = .{ 0, -1, 0.2 }, .elbow = .{ 0.7, 0.8, -0.8 }, .open = .{ .ahead = .{ 0.2, -0.3, -1 } } },
            .{ .at = .{ -0.40, 0.45, -0.55 }, .along = .{ 0, -1, 0.2 }, .elbow = .{ -0.7, 0.8, -0.8 }, .open = .{ .ahead = .{ -0.2, -0.3, -1 } } },
        },
        .feet = .{
            .{ .at = .{ 0.03, 0.09, 0 }, .knee = .{ 0.55, 0.5, 0.35 }, .toes = .{ -0.72, 0, 0.70 } },
            .{ .at = .{ 0.06, 0.09, -0.72 }, .knee = .{ 0.1, 0.5, 0.4 }, .toes = .{ -0.9, 0, 0.4 } },
        },
    },
    .wears = .{ .shirt = false, .trousers = .{ .tile = 0.32, .loose = 0.8, .short = true } },
};
