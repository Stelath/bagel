const person = @import("person");

/// On his seat in a towed tube as his own eyes see him, both hands on the bar of its rope: the trailer's snow tow.
pub const look: person.Look = .{
    .seed = 41,
    .sex = 1,
    .age = 34,
    .heavy = 0.3,
    .shows = .body,
    .pose = .{
        // Under a camera on his helmet, sunk back into the tube with his knees up and apart.
        .eyes = .{ 0, 0.95, -0.08 },
        .lean = -47,
        .bend = 6,
        // Along the bar as it hangs in the middle of the shot, 12 degrees down to his right.
        .hands = .{
            .{ .at = .{ 0.1685, 0.826, 0.51 }, .along = .{ 0.978, 0.208, 0 }, .radius = 0.016, .elbow = .{ 0.62, 0.30, 0.12 } },
            .{ .at = .{ -0.0855, 0.772, 0.51 }, .along = .{ -0.978, -0.208, 0 }, .radius = 0.016, .elbow = .{ -0.30, 0.30, 0.10 } },
        },
        .feet = .{
            .{ .at = .{ 0.06, 0.34, 0.80 }, .knee = .{ 0.42, 1.0, 0.45 } },
            .{ .at = .{ -0.06, 0.34, 0.80 }, .knee = .{ -0.42, 1.0, 0.45 } },
        },
    },
    .wears = .{ .jacket = .{ .tile = 0.24, .loose = 1.9 }, .trousers = .{ .tile = 0.24, .loose = 1.7 }, .gloves = .{ .tile = 0.16 }, .shoes = .{ .tile = 0.16 } },
};
