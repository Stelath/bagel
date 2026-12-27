const person = @import("person");

/// Astride a motorbike that is not there, one hand near whoever looks at him, inked to the wrists: `-Dlook=rider`, view 8.
pub const look: person.Look = .{
    .seed = 29,
    .sex = 0.95,
    .ancestry = .{ .white = 1, .middle_eastern = 0.5 },
    .age = 33,
    .tall = 1.82,
    .heavy = 0.5,
    .skin = .{ .melanin = 0.62, .blush = 1.25, .oil = 0.9, .ink = 0.9 },
    .hair = .{ .melanin = 2.2, .length = 0.05, .sides = 0.9, .beard = 0.25 },
    .pose = .{
        .hips = .{ 0, 1.0, -0.25 },
        .lean = 14,
        .bend = 30,
        .aside = -16,
        .twist = -14,
        .face = .{ -0.527, -0.45, 0.827 },
        .tilt = 5,
        .eyes = .{ -0.200, 1.460, 0.030 },
        .hands = .{
            .{ .at = .{ 0.247, 1.2872, 0.4903 }, .along = .{ 0.8976, 0.2867, 0.3349 }, .radius = 0.0172, .elbow = .{ 0.55, 0.75, -0.3 } },
            .{ .at = .{ -0.3066, 1.0957, 0.1145 }, .along = .{ -0.6515, -0.249, -0.7166 }, .radius = 0.0172, .elbow = .{ -1.1, 1.25, -0.4 } },
        },
        .feet = .{
            .{ .at = .{ 0.21, 0.49, -0.22 }, .knee = .{ 0.28, 0.9, 1 }, .toes = .{ 0.08, -0.5, 1 } },
            .{ .at = .{ -0.21, 0.49, -0.22 }, .knee = .{ -0.28, 0.9, 1 }, .toes = .{ -0.08, -0.5, 1 } },
        },
    },
    .wears = .{ .jacket = .{ .tile = 0.45, .shirt = true }, .gaiter = .{ .tile = 0.1008 }, .trousers = .{ .tile = 0.30, .loose = 0.9 }, .shoes = .{ .tile = 0.16 }, .cap = .{ .tile = 0.086 } },
};
