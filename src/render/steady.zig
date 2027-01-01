const std = @import("std");

const most_relax = 0.08;
const scales = [_]f32{ 1, 0.85, 0.75, 2.0 / 3.0 };
const full = 0.92;
const slack = 0.85;
const mean_over = 0.25;
const settling = 0.3;
const patience = 0.5;
const least_wait = 2;
const most_wait = 60;

pub const Steady = struct {
    relax: f32 = 0,
    step: usize = 0,
    mean: ?f32 = null,
    settle: f32 = 0,
    called: f32 = 0,
    wait: f32 = least_wait,
    tried: f32 = most_wait,

    pub fn scale(s: Steady) f32 {
        return scales[s.step];
    }

    pub fn frame(s: *Steady, card: f32, dt: f32, goal: f32) void {
        s.tried = @min(s.tried + dt, most_wait);
        s.settle -= dt;
        if (s.settle > 0) return;
        const mean = s.mean orelse card;
        s.mean = mean + (@min(card, 2 * mean) - mean) * @min(1, dt / mean_over);
        const load = s.mean.? / (goal * full);
        if (load > 1) {
            if (s.relax < most_relax) {
                s.relax = @min(most_relax, s.relax + most_relax * dt);
                s.called = 0;
            } else if (s.step + 1 < scales.len) {
                s.called = @max(0, s.called) + dt;
                if (s.called < patience) return;
                if (s.tried < most_wait / 2) s.wait = @min(most_wait, 2 * s.wait);
                s.to(s.step + 1);
            }
        } else if (s.step > 0) {
            const larger = scales[s.step - 1] / scales[s.step];
            s.called = if (load * larger * larger < 1) @min(0, s.called) - dt else 0;
            if (s.called > -s.wait) return;
            s.tried = 0;
            s.to(s.step - 1);
        } else {
            s.called = 0;
            if (load < slack) s.relax = @max(0, s.relax - most_relax * dt / 4);
        }
    }

    fn to(s: *Steady, step: usize) void {
        s.step = step;
        s.mean = null;
        s.settle = settling;
        s.called = 0;
    }
};

test "what is far goes first and comes back last, and nothing swings" {
    const cost = struct {
        fn of(s: Steady, work: f32) f32 {
            return work * (1 - 0.2 * s.relax / most_relax) * (0.5 + 0.5 * s.scale() * s.scale());
        }
    }.of;
    const goal = 1.0 / 60.0;
    for ([_][2]f32{ .{ 12, 0 }, .{ 17, 0 }, .{ 20, 1 }, .{ 24, 2 }, .{ 60, 3 } }) |case| {
        var s: Steady = .{};
        var steps: usize = 0;
        for (0..60 * 120) |i| {
            const before = s;
            const noise: f32 = if (i % 97 == 0) 3 else 1 + 0.04 * @sin(@as(f32, @floatFromInt(i)));
            s.frame(cost(s, case[0] / 1000) * noise, goal, goal);
            if (s.step != before.step) {
                steps += 1;
                try std.testing.expectEqual(@as(f32, most_relax), s.relax);
            }
            try std.testing.expect(@abs(s.relax - before.relax) < 0.002);
        }
        try std.testing.expectEqual(@as(usize, @intFromFloat(case[1])), s.step);
        try std.testing.expect(steps <= s.step + 4);
        for (0..60 * 260) |_| s.frame(cost(s, 0.008), goal, goal);
        try std.testing.expect(s.step == 0 and s.relax == 0);
    }
}
