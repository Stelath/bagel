const person = @import("person");

/// On his seat in a towed tube as his own eyes see him, both hands on the bar of its rope: the trailer's snow tow.
pub const look: person.Look = .{
    .seed = 41,
    .sex = 1,
    .age = 34,
    .heavy = 0.3,
    .shows = .body,
    .pose = .{
        .hips = .{ 0, 0.22, 0 },
        .lean = 2,
        .bend = 14,
        // Along the bar as it hangs in the middle of the shot, 12 degrees down to his left.
        .hands = .{
            .{ .at = .{ 0.195, 0.729, 0.60 }, .along = .{ 0.978, -0.208, 0 }, .radius = 0.016, .elbow = .{ 0.62, 0.30, 0.12 } },
            .{ .at = .{ -0.099, 0.791, 0.60 }, .along = .{ -0.978, 0.208, 0 }, .radius = 0.016, .elbow = .{ -0.62, 0.36, 0.12 } },
        },
        .feet = .{
            .{ .at = .{ 0.10, 0.24, 0.86 }, .knee = .{ 0.4, 1.0, 0.5 } },
            .{ .at = .{ -0.10, 0.24, 0.86 }, .knee = .{ -0.4, 1.0, 0.5 } },
        },
    },
    .wears = .{ .jacket = .{ .tile = 0.24, .loose = 0.9 }, .trousers = .{ .tile = 0.24, .loose = 1.0 }, .gloves = .{ .tile = 0.16 }, .shoes = .{ .tile = 0.16 } },
};
