pub const look = @import("person").portrait(307).with(.{
    .shows = .head,
    .age = 38,
    .sex = 1,
    .ancestry = .{ .middle_eastern = 1 },
    .skin = .{ .melanin = 1.1, .freckles = 0.08, .uneven = 0.45, .lips = 0.88, .blush = 0.96, .yellow = 1.08 },
    .eyes = .{ .open = 0.24, .iris = 1, .lined = 0, .inner = .{ 0.13, 0.06, 0.018 }, .outer = .{ 0.046, 0.024, 0.01 } },
    .hair = .{ .length = 0.028, .melanin = 2.0, .red = 0.08, .roots = 0, .beard = 0.55, .brows = 1.5 },
});
