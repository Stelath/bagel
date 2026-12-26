const person = @import("person");

pub const look: person.Look = .{
    .seed = 22,
    .sex = 1,
    .ancestry = .{ .white = 1, .middle_eastern = 0.4 },
    .age = 34,
    .tall = 1.78,
    .heavy = -0.3,
    .skin = .{ .melanin = 0.40, .freckles = 0.2, .blush = 1.1, .uneven = 1.1 },
    .hair = .{ .melanin = 1.5, .length = 0.045, .sides = 0.55, .beard = 0.5 },
    .pose = .{ .drop = 34 },
    .wears = .{ .trousers = .{ .tile = 0.32, .loose = 0.7 }, .shoes = .{ .tile = 0.16 } },
};
