//! The lie of the hill behind the two trees of gale.zig, for its ground (gale_still.zig) and for the trees on it.

const std = @import("std");

/// Metres off where the meadow ends and the wood begins, and where that ends on the skyline.
pub const wood_from = 1000;
pub const wood_to = 2700;

/// Metres above the lawn, `far` off and to the side by `aside` of that.
pub fn hill(aside: f32, far: f32) f32 {
    const meadow = 0.0976 * wood_from;
    if (far <= wood_from) return meadow * std.math.pow(f32, @max(far - 90, 0) / (wood_from - 90), 1.3);
    // The skyline, by how steeply one looks up to it.
    const top = wood_to * (0.158 + 0.12 * smooth(-0.32, -0.1, aside) - 0.075 * smooth(0.14, 0.36, aside));
    const q = @min((far - wood_from) / (wood_to - wood_from), 1);
    return meadow + (top - meadow) * (1 - std.math.pow(f32, 1 - q, 1.35)) + 33 * @sin(9 * aside + 0.0047 * far) * q * (1 - q);
}

fn smooth(from: f32, to: f32, x: f32) f32 {
    const t = std.math.clamp((x - from) / (to - from), 0, 1);
    return t * t * (3 - 2 * t);
}
