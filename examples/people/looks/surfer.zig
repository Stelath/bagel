const person = @import("person");

/// Low on a surfboard that is not there, as he sees himself: his left hand trails in the wave beside him. `-Dlook=surfer`, views 14 to 17.
pub const look: person.Look = .{
    .seed = 41,
    .sex = 1,
    .ancestry = .{ .white = 1, .middle_eastern = 0.6 },
    .age = 31,
    .tall = 1.80,
    .heavy = -0.4,
    .skin = .{ .melanin = 1.25, .blush = 0.8, .uneven = 0.6, .wet = 0.85 },
    .hair = .{ .melanin = 1.9, .arms = 1 },
    .shows = .body,
    .pose = .{
        .lean = 50,
        .bend = 16,
        .twist = -38,
        .face = .{ 0, -0.25, 1 },
        .eyes = .{ 0, 1.20, 0.10 },
        .hands = .{
            .{ .at = .{ 0.10, 0.88, 0.45 }, .along = .{ 0.9, 0.15, 0.35 }, .elbow = .{ 0.9, 1.9, 0.3 }, .open = .{ .ahead = .{ -0.28, -0.42, 0.86 }, .bend = 0.25, .apart = 1 } },
            .{ .at = .{ -0.50, 0.86, 0.10 }, .along = .{ -0.5, 0.7, -0.3 }, .elbow = .{ -0.8, 0.9, -0.5 }, .open = .{ .ahead = .{ -0.2, -0.1, 0.95 } } },
        },
        .feet = .{
            .{ .at = .{ 0.02, 0.09, 0.32 }, .knee = .{ 0.10, 0.6, 1.2 }, .toes = .{ -0.5, 0, 0.87 } },
            .{ .at = .{ -0.10, 0.09, -0.42 }, .knee = .{ -0.5, 0.5, 0.5 }, .toes = .{ -0.6, 0, 0.8 } },
        },
    },
    .wears = .{ .shirt = false, .trousers = .{ .tile = 0.32, .loose = 0.8, .short = true } },
};
