const person = @import("person");

/// Long hair, fair skin: `-Dlook=second`.
pub const look: person.Look = .{
    .seed = 63,
    .sex = 0,
    .ancestry = .{ .white = 1 },
    .character = 0.9,
    .age = 27,
    .tall = 1.70,
    .heavy = -0.4,
    .skin = .{ .melanin = 0.33, .freckles = 0.45, .blush = 1.0 },
    .eyes = .{ .open = 0.58, .inner = .{ 0.10, 0.13, 0.12 }, .outer = .{ 0.028, 0.042, 0.046 } },
    .hair = .{ .melanin = 0.36, .red = 0.8, .length = 0.46, .tucked = 1, .wave = 0.6, .roots = 1.4, .brows = 0.7 },
    .pose = .{ .drop = 34 },
    .wears = .{ .trousers = .{ .tile = 0.32, .loose = 0.7 }, .shoes = .{ .tile = 0.16 } },
};
