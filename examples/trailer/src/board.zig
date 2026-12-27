//! The shape of the surfer's board, for tools/board.zig, which makes it, and for the shot, which stands him on it.
const std = @import("std");

/// Metres from its nose to its tail.
pub const long = 1.8;

/// Metres of a short board's half width, `t` metres behind its nose.
pub fn halfWide(t: f32) f32 {
    if (t > 0.95) return 0.235 * (1 - 0.4 * (t - 0.95) * (t - 0.95));
    const r = 1 - @max(t, 0) / 0.95;
    return 0.235 * std.math.pow(f32, 1 - r * r, 0.8);
}
/// How far it rises towards the nose.
pub fn rises(t: f32) f32 {
    const r = @max(1 - t / 0.8, 0);
    return 0.1 * (r * r - 1);
}
/// Metres from its middle plane to its deck and to its belly, `x` from its middle line.
pub fn half(x: f32, t: f32) f32 {
    const wide = halfWide(t);
    const out = std.math.clamp(@abs(x) / @max(wide, 1e-4), 0, 1);
    return 0.03 * @min(1, wide / 0.14) * @sqrt(1 - out * out);
}
pub fn deck(x: f32, t: f32) f32 {
    return rises(t) + half(x, t);
}
