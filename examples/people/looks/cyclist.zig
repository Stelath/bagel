const person = @import("person");

/// Astride a bicycle that is not there: `-Dlook=cyclist`, view 8.
pub const look: person.Look = .{
    .seed = 11,
    .sex = 1,
    .ancestry = .{ .white = 1, .middle_eastern = 0.4 },
    .age = 37,
    .tall = 1.78,
    .heavy = -0.5,
    .skin = .{ .melanin = 0.42 },
    .hair = .{ .melanin = 1.2, .length = 0.042, .sides = 0.22, .beard = 0.7 },
    .pose = .{
        .hips = .{ 0, 0.98, 0 },
        .lean = 22,
        .bend = 25,
        .nod = 12,
        .hands = .{
            .{ .at = .{ 0.27, 1.08, 0.60 }, .along = .{ 1, -0.05, -0.15 }, .radius = 0.016, .elbow = .{ 0.60, 1.1, 0.2 } },
            .{ .at = .{ -0.27, 1.08, 0.60 }, .along = .{ -1, -0.05, -0.15 }, .radius = 0.016, .elbow = .{ -0.60, 1.1, 0.2 } },
        },
        .feet = .{
            .{ .at = .{ 0.12, 0.42, 0.22 }, .knee = .{ 0.16, 0.9, 1 } },
            .{ .at = .{ -0.12, 0.20, 0.02 }, .knee = .{ -0.16, 0.7, 1 }, .toes = .{ 0, -0.2, 1 } },
        },
    },
    .wears = .{ .jacket = .{ .tile = 0.24 }, .trousers = .{ .tile = 0.32, .loose = 0.7 }, .gloves = .{ .tile = 0.16 }, .shoes = .{ .tile = 0.16 } },
};
