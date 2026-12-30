const person = @import("person");

pub const look: person.Look = .{
    .seed = 41,
    .sex = 1,
    .ancestry = .{ .white = 1, .middle_eastern = 0.6 },
    .age = 31,
    .tall = 1.80,
    .heavy = -0.4,
    .skin = .{ .melanin = 1.35, .blush = 0.05, .uneven = 0.6, .wet = 0.6 },
    .hair = .{ .melanin = 1.9 },
    .shows = .body,
    .pose = .{
        .hips = .{ 0.03, 0.42, -0.86 },
        .lean = -10,
        .drop = 75,
        .feet = .{
            .{ .at = .{ 0.03, 0.09, 0 }, .knee = .{ 0.4, 0.9, -0.4 }, .toes = .{ -0.72, 0, 0.70 } },
            .{ .at = .{ -0.17, 0.09, -0.20 }, .knee = .{ -0.3, 0.6, -0.4 }, .toes = .{ 0.75, 0, 0.5 } },
        },
    },
    .wears = .{ .shirt = false, .trousers = .{ .tile = 0.32, .loose = 0.8, .short = true } },
};
