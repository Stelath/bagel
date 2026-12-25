//! `Quality.auto`: holds the game's frame rate by giving up first what shows least. What is far is simplified
//! (`lod.View.relax`), a little each frame so that no change is seen; only when that is not enough is the scene drawn
//! smaller, a step at a time. It comes back in the opposite order, a step only where the time there is allows for it, and
//! one that had to be undone is tried again later each time, so that it does not swing.

const std = @import("std");

/// More than this shows in the shapes of trees 20 m away.
const most_relax = 0.08;
/// Shares of the full width and height.
const scales = [_]f32{ 1, 0.85, 0.75, 2.0 / 3.0 };
/// The share of a frame's time to fill, and the share under which what is far gets its shapes back.
const full = 0.92;
const slack = 0.85;
/// Seconds: the mean's, those after a step whose times say nothing yet, and those that a step down and one up wait.
const mean_over = 0.25;
const settling = 0.3;
const patience = 0.5;
const least_wait = 2;
const most_wait = 60;

pub const Steady = struct {
    relax: f32 = 0,
    /// Into `scales`.
    step: usize = 0,
    /// Seconds a frame takes the graphics card, null after a step.
    mean: ?f32 = null,
    settle: f32 = 0,
    /// Seconds that a step down, or up, has been called for.
    called: f32 = 0,
    wait: f32 = least_wait,
    /// Seconds since the last step up.
    tried: f32 = most_wait,

    pub fn scale(s: Steady) f32 {
        return scales[s.step];
    }

    /// After a frame that took the graphics card `card` seconds and came `dt` after the last, for one every `goal` seconds.
    pub fn frame(s: *Steady, card: f32, dt: f32, goal: f32) void {
        s.tried = @min(s.tried + dt, most_wait);
        s.settle -= dt;
        if (s.settle > 0) return;
        const mean = s.mean orelse card;
        // One long frame is no reason to change anything.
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
            // As if all of its time went by the pixels.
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
    // A frame that takes `work` at full size, a fifth less with what is far simplified, half of it by the pixels.
    const cost = struct {
        fn of(s: Steady, work: f32) f32 {
            return work * (1 - 0.2 * s.relax / most_relax) * (0.5 + 0.5 * s.scale() * s.scale());
        }
    }.of;
    const goal = 1.0 / 60.0;
    // Milliseconds of work, and the size it should come to rest at.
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
        // Back to all there is once there is time for it.
        for (0..60 * 260) |_| s.frame(cost(s, 0.008), goal, goal);
        try std.testing.expect(s.step == 0 and s.relax == 0);
    }
}
