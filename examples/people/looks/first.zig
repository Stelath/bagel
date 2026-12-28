const person = @import("person");

pub const look: person.Look = .{
    .seed = 22,
    .sex = 1,
    .ancestry = .{ .white = 1, .middle_eastern = 0.4 },
    .age = 34,
    .tall = 1.78,
    .heavy = -0.3,
    .skin = .{ .melanin = 0.50, .freckles = 0.2, .blush = 1.0, .uneven = 1.1, .oil = 1 },
    .eyes = .{ .open = 0.42, .inner = .{ 0.10, 0.048, 0.017 }, .outer = .{ 0.045, 0.024, 0.011 } },
    .hair = .{ .melanin = 2.1, .length = 0.045, .sides = 0.42, .beard = 0.8, .brows = 0.8 },
    .pose = .{ .drop = 34 },
    .wears = .{ .trousers = .{ .tile = 0.32, .loose = 0.7 }, .shoes = .{ .tile = 0.16 } },
};
