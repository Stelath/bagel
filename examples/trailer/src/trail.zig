//! The ground of the trail through the wood, for the game to stand things on and for the build to make meshes of
//! (trail_floor.zig). Metres; the trail goes along -z from the origin.

/// The mesh reaches this far to either side of the trail, and along it from `begin` to `end`.
pub const wide = 38;
pub const begin = 8;
pub const end = -80;
/// Metres along the trail to each of the meshes near it, and how many there are.
pub const stretch = 8;
pub const stretches = (begin - end) / stretch;

/// Where the middle of the trail is.
pub fn aside(z: f32) f32 {
    return 0.16 * @sin(z / 6.5);
}

/// Metres from the middle of the trail.
pub fn off(x: f32, z: f32) f32 {
    return @abs(x - aside(z));
}

pub fn height(x: f32, z: f32) f32 {
    const d = off(x, z);
    const rough = 0.03 * bumps(9 * x, 9 * z) + 0.06 * bumps(2.3 * x, 2.3 * z) + 0.2 * bumps(0.5 * x, 0.5 * z);
    // It climbs a little, along a slope that falls away to the left, into a hollow with another bank behind it.
    return -0.015 * z + 0.11 * smooth(0.8, 1.6, d) + rough * smooth(0.3, 2, d) + 0.01 * bumps(5 * x, 5 * z) + 0.6 * smooth(1.1, 3.8, x) - 0.3 * smooth(1.2, 3, -x) - 4 * smooth(3, 14, -x) + 4.5 * smooth(16, 36, -x);
}

/// The trodden earth: a little above the rest in the middle, under it to the sides, with a frayed edge between.
pub fn trodden(x: f32, z: f32) f32 {
    return height(x, z) + 0.012 - 0.09 * smooth(0.75, 1.35, off(x, z) + 0.2 * bumps(2.6 * x, 2.6 * z) + 0.12 * bumps(7 * x, 7 * z) + 0.06 * bumps(31 * x, 31 * z));
}

/// What lies there lies on this.
pub fn top(x: f32, z: f32) f32 {
    return @max(height(x, z), trodden(x, z));
}

/// Within 1 of 0, a bump about every 6.
fn bumps(x: f32, z: f32) f32 {
    return 0.5 * (@sin(x + 1.3 * @sin(0.7 * z + 1)) + @sin(0.83 * z + 1.1 * @sin(0.9 * x + 2)));
}

pub fn smooth(a: f32, b: f32, x: f32) f32 {
    const t = @min(@max((x - a) / (b - a), 0), 1);
    return t * t * (3 - 2 * t);
}
