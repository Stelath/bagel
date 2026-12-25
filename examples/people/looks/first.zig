const person = @import("person");

pub const look: person.Look = .{
    .seed = 11,
    .sex = 1,
    .ancestry = .{ .white = 1, .middle_eastern = 0.4 },
    .age = 37,
    .skin = .{ .melanin = 0.42, .freckles = 0.25 },
    .eyes = .{ .apart = 0.0015 },
    .hair = .{ .melanin = 1.2, .red = 0.04, .length = 0.042, .sides = 0.22, .beard = 0.7, .grey = 0.01 },
};
