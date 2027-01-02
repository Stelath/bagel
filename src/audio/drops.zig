const mixer = @import("mixer.zig");

pub const splats = blk: {
    @setEvalBranchQuota(100_000);
    break :blk [_]mixer.Band{ .of(500, 4500, -0.4), .of(900, 7000, -0.3), .of(1500, 9000, -0.2), .of(2200, 13_000, -0.1) };
};

pub fn bubble(hz: f32, gain: f32) mixer.Sound {
    const r = 3.26 / hz;
    const damping = 0.13 / r + 0.0072 / (r * @sqrt(r));
    const length = @min(5 / damping, 0.2);
    return .{
        .length = length,
        .tone = gain,
        .pitch = .{ hz, hz * (1 + 0.1 * damping * length), 0, 0, 0, 0 },
        .pitches = 2,
        .shape = .{ .strike = .{ 0.0006, damping } },
    };
}
