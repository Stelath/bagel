//! The falls' rock: the cliff, in the pieces tools/carve_rocks.py cuts it into, and the wet boulders at its foot.

const Scene = @import("../world.zig").Scene;

/// Each piece's middle, metres right and ahead, as the script prints them.
const cliff = [_]struct { []const u8, f32, f32 }{
    .{ "rock_cliff_0", 26.50, 23.27 },
    .{ "rock_cliff_1", 14.33, 27.81 },
    .{ "rock_cliff_2", 3.49, 34.77 },
    .{ "rock_cliff_3", -4.99, 44.49 },
    .{ "rock_cliff_4", -11.39, 55.81 },
    .{ "rock_cliff_5", -16.84, 67.57 },
    .{ "rock_cliff_6", -16.93, 79.86 },
    .{ "rock_cliff_7", -11.39, 91.49 },
};
/// Metres right and ahead, scale, how deep it sits, and its turn.
const boulders = [_]struct { []const u8, f32, f32, f32, f32, f32 }{
    .{ "rock_wet_a", -18.6, 53, 2.1, 0.5, 0.4 },
    .{ "rock_wet_b", -22.0, 56, 1.8, 0.4, 2.1 },
    .{ "rock_wet_b", -15.6, 50, 1.4, 0.3, 4.0 },
    .{ "rock_wet_a", -20.8, 50, 1.3, 0.3, 1.2 },
    .{ "rock_wet_a", -24.5, 60, 2.3, 0.5, 5.2 },
    .{ "rock_wet_b", -17.4, 47, 0.9, 0.2, 0.9 },
    .{ "rock_wet_b", 4.3, 32.4, 1.3, 0.3, 0.3 }, // where the big fall lands
    .{ "rock_wet_a", 9.8, 27.4, 1.2, 0.3, 2.7 },
    .{ "rock_wet_b", 8.1, 28.1, 0.8, 0.2, 5.0 },
};

pub fn place(s: *Scene) !void {
    for (cliff) |c| try s.add(c[0], c[1], c[2], .{ .level = true });
    for (boulders) |b| try s.add(b[0], b[1], b[2], .{ .scale = b[3], .lift = 0.4 * b[3] - b[4], .turn = b[5] });
}
