const person = @import("person");

/// Drawn from his seed with as much of his own as real faces have: `-Dlook=third`.
pub const look: person.Look = .{
    .seed = 307,
    .sex = 1,
    .ancestry = .{ .middle_eastern = 1 },
    .age = 35,
    .tall = 1.79,
    .heavy = -0.2,
    .skin = .{ .melanin = 0.62, .freckles = 0.15, .blush = 1.0, .uneven = 1.2, .oil = 0.9 },
    .eyes = .{ .open = 0.45, .inner = .{ 0.085, 0.050, 0.020 }, .outer = .{ 0.036, 0.024, 0.012 } },
    .hair = .{ .melanin = 2.5, .length = 0.028, .sides = 0.38, .beard = 0.9, .brows = 1.1 },
    .pose = .{ .drop = 34 },
    .wears = .{ .trousers = .{ .tile = 0.32, .loose = 0.7 }, .shoes = .{ .tile = 0.16 } },
};
