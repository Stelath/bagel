const person = @import("person");

/// Long hair, fair skin: `-Dlook=second`.
pub const look: person.Look = .{
    .seed = 14,
    .sex = 0,
    .ancestry = .{ .white = 1 },
    .character = 0.75,
    .age = 27,
    .tall = 1.70,
    .heavy = -0.4,
    .skin = .{ .melanin = 0.26, .freckles = 0.45, .blush = 1.1 },
    .eyes = .{ .inner = .{ 0.10, 0.13, 0.12 }, .outer = .{ 0.035, 0.055, 0.065 } },
    .hair = .{ .melanin = 0.34, .red = 0.2, .length = 0.42, .wave = 0.6, .roots = 1.4, .brows = 0.7 },
    .pose = .{ .drop = 34 },
    .wears = .{ .trousers = .{ .tile = 0.32, .loose = 0.7 }, .shoes = .{ .tile = 0.16 } },
};
